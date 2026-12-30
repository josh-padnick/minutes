@preconcurrency import AVFoundation
import CoreAudio

let sampleRate = 16_000.0

/// Turns whatever a device produces into 16 kHz mono floats.
final class Resampler {
    private let mono: AVAudioFormat
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    private let converter: AVAudioConverter

    init?(sourceRate: Double) {
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: target) else { return nil }
        self.mono = mono
        self.converter = converter
    }

    func convert(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty,
              let input = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(samples.count)) else { return [] }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let capacity = AVAudioFrameCount(Double(samples.count) * sampleRate / mono.sampleRate) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true
            status.pointee = .haveData
            return input
        }
        if error != nil { return [] }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }
}

/// Averages every channel of every buffer in a Core Audio float buffer list.
func downmix(_ list: UnsafePointer<AudioBufferList>) -> [Float] {
    let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
    var mixed: [Float] = []
    var channelsSeen = 0
    for buffer in buffers {
        let channels = Int(buffer.mNumberChannels)
        guard channels > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
        let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
        if mixed.isEmpty { mixed = [Float](repeating: 0, count: frames) }
        for frame in 0..<min(frames, mixed.count) {
            for channel in 0..<channels { mixed[frame] += data[frame * channels + channel] }
        }
        channelsSeen += channels
    }
    if channelsSeen > 1 {
        let scale = 1 / Float(channelsSeen)
        for index in mixed.indices { mixed[index] *= scale }
    }
    return mixed
}

/// One speaker channel laid out on the meeting's shared timeline. The microphone and the system tap run on
/// different clocks, so each block is placed by its host time: a gap becomes silence, an overlap is dropped.
final class Track: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var base: Int64 = 0
    private(set) var heardSignal = false
    private static let slack: Int64 = 1_600

    func append(_ block: [Float], at position: Int64) {
        lock.lock()
        defer { lock.unlock() }
        if !heardSignal, block.contains(where: { abs($0) > 0.000_01 }) { heardSignal = true }
        var block = block[...]
        let next = base + Int64(samples.count)
        let drift = position - next
        if drift > Track.slack {
            samples.append(contentsOf: repeatElement(0, count: Int(min(drift, 60 * 16_000))))
        } else if drift < -Track.slack {
            block = block.dropFirst(Int(min(-drift, Int64(block.count))))
        }
        samples.append(contentsOf: block)
    }

    /// Removes `count` samples starting at timeline position `start`, filling anything missing with silence.
    func take(from start: Int64, count: Int) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        if base < start {
            let stale = Int(min(start - base, Int64(samples.count)))
            samples.removeFirst(stale)
            base = start
        }
        let available = min(count, samples.count)
        var out = Array(samples[0..<available])
        samples.removeFirst(available)
        if available < count { out.append(contentsOf: repeatElement(0, count: count - available)) }
        base = start + Int64(count)
        return out
    }
}

/// The default microphone, following the user when they switch devices mid-call.
final class Microphone: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?
    private let deliver: @Sendable ([Float], Double) -> Void

    init(deliver: @escaping @Sendable ([Float], Double) -> Void) { self.deliver = deliver }

    func start() throws {
        try install()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { try? self?.install() }
        }
    }

    private func install() throws {
        engine.stop()
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, let resampler = Resampler(sourceRate: format.sampleRate) else {
            throw NSError(domain: "Minutes", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone is available."])
        }
        let deliver = self.deliver
        input.installTap(onBus: 0, bufferSize: 2_048, format: format) { buffer, time in
            let seconds = AVAudioTime.seconds(forHostTime: time.hostTime)
            deliver(resampler.convert(downmix(buffer.audioBufferList)), seconds)
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// Everything the Mac is playing: the other people on the call. Uses a Core Audio process tap, so no bot
/// joins the meeting and no virtual audio device is needed.
final class SystemAudio: @unchecked Sendable {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "minutes.system-audio", qos: .userInitiated)
    private let deliver: @Sendable ([Float], Double) -> Void

    init(deliver: @escaping @Sendable ([Float], Double) -> Void) { self.deliver = deliver }

    /// Listens to everything, or only to `processes`, whose sound then stays out of the speakers.
    func start(only processes: [AudioObjectID]? = nil) throws {
        let description: CATapDescription
        if let processes {
            description = CATapDescription(monoMixdownOfProcesses: processes)
        } else {
            description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        }
        description.name = "Minutes"
        description.isPrivate = true
        description.muteBehavior = processes == nil ? .unmuted : .muted
        try check(AudioHardwareCreateProcessTap(description, &tap), "create the system audio tap")

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Minutes",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "open the system audio device")

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = propertyAddress(kAudioTapPropertyFormat)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format), "read the system audio format")
        guard let resampler = Resampler(sourceRate: format.mSampleRate) else {
            throw NSError(domain: "Minutes", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unsupported system audio format."])
        }
        let deliver = self.deliver
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, inputTime, _, _ in
            let seconds = AVAudioTime.seconds(forHostTime: inputTime.pointee.mHostTime)
            deliver(resampler.convert(downmix(input)), seconds)
        }, "listen to system audio")
        try check(AudioDeviceStart(device, proc), "start system audio")
    }

    func stop() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        proc = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    private func check(_ status: OSStatus, _ action: String) throws {
        guard status != noErr else { return }
        stop()
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                      userInfo: [NSLocalizedDescriptionKey: "Could not \(action) (error \(status))."])
    }
}

func propertyAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}
