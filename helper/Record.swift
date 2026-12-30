@preconcurrency import AVFoundation

/// Records a meeting into `dir`: raw stereo PCM while it runs (left is the user, right is everyone else), so a
/// crash costs nothing, then a compact `audio.m4a` when it ends. In person the microphone hears everyone, so it is
/// "them" on both sides.
final class Recorder: @unchecked Sendable {
    private let dir: URL
    private let events: Events
    private let pcm: FileHandle
    private var me: ChannelTranscriber?
    private var them: ChannelTranscriber?
    private let mine = Track()
    private let theirs = Track()
    private let queue = DispatchQueue(label: "minutes.recorder", qos: .userInitiated)
    private var written: Int64 = 0
    private var origin = 0.0
    private var pausedAt: Double?
    /// Where on the timeline the last pause was cut out.
    private var resumedFrom = 0.0
    private var levelTick = 0
    private var levels: (Float, Float) = (0, 0)
    private var warnedSilence = false
    private var names = NameTracker()
    private var watchingNames: Task<Void, Never>?
    private var restoreZoom: () -> Void = {}
    private let wantsVideo: Bool
    private let inPerson: Bool
    private var video: Video?

    init(dir: URL, events: Events, video: Bool = false, inPerson: Bool = false) throws {
        wantsVideo = video && !inPerson
        self.inPerson = inPerson
        self.dir = dir
        self.events = events
        let path = dir.appendingPathComponent("audio.pcm")
        FileManager.default.createFile(atPath: path.path, contents: nil, attributes: [.posixPermissions: 0o600])
        pcm = try FileHandle(forWritingTo: path)
    }

    func prepare(locale identifier: String, vocabulary: [String]) async throws {
        let locale = try await ChannelTranscriber.locale(matching: identifier)
        try await ChannelTranscriber.installModel(for: locale) { events.send("state", ["state": "downloading"]) }
        if !inPerson { me = try await ChannelTranscriber(who: "me", locale: locale, vocabulary: vocabulary, events: events) }
        them = try await ChannelTranscriber(who: "them", locale: locale, vocabulary: vocabulary, events: events)
    }

    /// Writes and transcribes one block of both channels. Blocks must arrive in timeline order.
    private func process(_ left: [Float], _ right: [Float]) {
        var bytes = Data(capacity: left.count * 4)
        for index in left.indices {
            for sample in [left[index], right[index]] {
                withUnsafeBytes(of: Int16(max(-1, min(1, sample)) * 32_767).littleEndian) { bytes.append(contentsOf: $0) }
            }
        }
        do { try pcm.write(contentsOf: bytes) } catch {
            events.send("error", ["code": "disk", "text": "Could not save audio: \(error.localizedDescription)"])
        }
        me?.accept(left)
        them?.accept(right)
        written += Int64(left.count)
        levels = (inPerson ? 0 : max(levels.0, loudness(left)), max(levels.1, loudness(right)))
        levelTick += 1
        if levelTick >= 2 {
            events.send("level", [
                "me": Int(levels.0 * 100), "them": Int(levels.1 * 100), "at": milliseconds(Double(written) / sampleRate),
            ])
            levelTick = 0
            levels = (0, 0)
        }
    }

    private func loudness(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let power = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        guard power > 0 else { return 0 }
        return max(0, min(1, (10 * log10(power) + 55) / 45))
    }

    // MARK: Live

    func recordLive(control: Control, guest: Guest? = nil) async {
        let now = { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
        let place: @Sendable (Track) -> @Sendable ([Float], Double) -> Void = { track in
            { [self] block, seconds in
                queue.async { [self] in
                    guard pausedAt == nil, origin > 0 else { return }
                    track.append(block, at: Int64((seconds - origin) * sampleRate))
                }
            }
        }
        let microphone = Microphone(deliver: place(inPerson ? theirs : mine))
        let system = SystemAudio(deliver: place(theirs))
        queue.sync { origin = now() }

        var sources = 0
        if guest == nil {
            if await AVCaptureDevice.requestAccess(for: .audio) {
                do { try microphone.start(); sources += 1 } catch {
                    events.send("warn", ["code": "microphone", "text": error.localizedDescription])
                }
            } else {
                events.send("warn", ["code": "microphone_denied", "text": "Minutes cannot hear you because the microphone is turned off for it."])
            }
        }
        var heard = guest?.audioObjects() ?? []
        if !inPerson {
            do { try system.start(only: guest == nil ? nil : heard); sources += 1 } catch {
                events.send("warn", ["code": "system_audio", "text": error.localizedDescription])
            }
        }
        guard sources > 0 else {
            events.send("error", [
                "code": "no_audio",
                "text": inPerson ? "The microphone could not be recorded." : "Neither the microphone nor system audio could be recorded.",
            ])
            return
        }
        let look: (@Sendable () -> Sighting?)?
        if inPerson {
            look = nil
        } else if let guest {
            look = { guest.report.sighting }
        } else {
            let zoom = ZoomWindow(), page = PageFile()
            look = { zoom.look() ?? page.look() }
            Lifetime.keep([zoom])
            restoreZoom = { zoom.restore() }
            events.send("access", ["on": ZoomWindow.allowed])
        }
        // Permission prompts can take a while, so the clock starts once audio is flowing.
        queue.sync { origin = now() }
        events.send("state", ["state": "recording"])
        if wantsVideo {
            video = Video(dir: dir, events: events, guest: guest?.pid) { [self] seconds in queue.sync { position(of: seconds) } }
            video?.start()
        }

        let mixer = DispatchSource.makeTimerSource(queue: queue)
        mixer.schedule(deadline: .now() + 0.1, repeating: .milliseconds(100))
        mixer.setEventHandler { [self] in
            guard pausedAt == nil else { return }
            // Stay slightly behind real time so late device callbacks still land in place.
            advance(to: Int64((now() - origin - 0.3) * sampleRate))
            if !warnedSilence, !inPerson, guest == nil, written > Int64(20 * sampleRate), !theirs.heardSignal, isAnythingPlaying() {
                warnedSilence = true
                events.send("warn", [
                    "code": "system_silent",
                    "text": "No sound from the call yet. Minutes may not be allowed to record system audio.",
                ])
            }
        }
        mixer.resume()
        if let look {
            watchingNames = Task.detached(priority: .utility) { [self] in
                while !Task.isCancelled {
                    if let sighting = look() {
                        queue.sync {
                            guard pausedAt == nil else { return }
                            names.take(sighting, at: milliseconds(now() - origin)) { events.send($0, $1) }
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        }

        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let once = Once { done.resume() }
            control.start { [self] words in
                switch words[0] {
                case "pause": queue.async { [self] in
                    guard pausedAt == nil else { return }
                    advance(to: Int64((now() - origin) * sampleRate))
                    pausedAt = now()
                    events.send("state", ["state": "paused"])
                }
                case "resume": queue.async { [self] in
                    guard let since = pausedAt else { return }
                    resumedFrom = since - origin
                    origin += now() - since
                    pausedAt = nil
                    events.send("state", ["state": "recording"])
                }
                case "stop": once.run()
                default: break
                }
            }
            let parent = whenParentExits { once.run() }
            signal(SIGTERM, SIG_IGN)
            let term = DispatchSource.makeSignalSource(signal: SIGTERM)
            term.setEventHandler { once.run() }
            term.resume()
            Lifetime.keep([parent, term])
            if let guest {
                let door = DispatchSource.makeTimerSource(queue: .global())
                door.schedule(deadline: .now() + 1, repeating: 1)
                door.setEventHandler {
                    if !guest.isOpen || ["out", "refused"].contains(guest.report.stage) { once.run(); return }
                    // Chrome replaces its sound process now and then, and a listener follows only the one it began with.
                    let objects = guest.audioObjects()
                    if objects != heard, !objects.isEmpty {
                        heard = objects
                        system.stop()
                        try? system.start(only: objects)
                    }
                }
                door.resume()
                Lifetime.keep([door])
            }
        }

        microphone.stop()
        system.stop()
        mixer.cancel()
        watchingNames?.cancel()
        await watchingNames?.value
        restoreZoom()
        queue.sync {
            names.finish { events.send($0, $1) }
            if pausedAt == nil { advance(to: Int64((now() - origin) * sampleRate)) }
        }
        video?.stop(at: Double(queue.sync { written }) / sampleRate)
    }

    /// Where a moment in host time falls in the audio, or nil while paused. What was seen during a pause and is
    /// placed after it belongs where the recording goes on.
    private func position(of seconds: Double) -> Double? {
        seconds < pausedAt ?? .infinity ? max(seconds - origin, resumedFrom) : nil
    }

    private func advance(to end: Int64) {
        while written < end {
            let count = Int(min(end - written, 1_600))
            if count < 160 { return }
            let right = theirs.take(from: written, count: count)
            process(inPerson ? right : mine.take(from: written, count: count), right)
        }
    }

    /// Opens the guest's window and waits until it is in the meeting, then records what it hears.
    func recordGuest(control: Control, url: URL, name: String, script: URL) async throws {
        let guest = Guest(profile: home().appendingPathComponent("Guest profile"))
        let stopped = Flag()
        control.start { words in if words[0] == "stop" { stopped.raise() } }
        Lifetime.keep([whenParentExits { stopped.raise() }])
        events.send("state", ["state": "joining"])
        do {
            try await guest.open(url, name: name, script: script)
            var stage = ""
            while !stopped.isUp {
                guard guest.isOpen else { throw problem("The guest's window was closed before it joined.") }
                let report = guest.report
                if report.stage != stage {
                    stage = report.stage
                    if stage == "waiting" { events.send("state", ["state": "waiting"]) }
                    if stage == "in" { break }
                    if stage == "refused" || stage == "out" { throw problem("The meeting did not let the guest in.") }
                }
                try await Task.sleep(for: .milliseconds(200))
            }
            if !stopped.isUp {
                // The call's sound starts a moment after the page appears.
                for _ in 0..<50 where guest.audioObjects().isEmpty { try await Task.sleep(for: .milliseconds(200)) }
                await recordLive(control: control, guest: guest)
            }
        } catch {
            await guest.leave()
            throw error
        }
        await guest.leave()
    }

    // MARK: From files

    /// Runs the same pipeline over two existing recordings, one per side of the call. In person there is only `them`.
    func recordFiles(me: URL?, them: URL?, speed: Double) async throws {
        let right = try them.map(readSamples) ?? []
        let left = try inPerson ? right : me.map(readSamples) ?? []
        events.send("state", ["state": "recording"])
        let total = max(left.count, right.count)
        var index = 0
        while index < total {
            let end = min(index + 1_600, total)
            let slice = { (all: [Float]) in (index..<end).map { $0 < all.count ? all[$0] : 0 } }
            let (l, r) = (slice(left), slice(right))
            queue.sync { process(l, r) }
            index = end
            try await Task.sleep(for: .seconds(0.1 / speed))
        }
    }

    // MARK: Finish

    func finish() async {
        events.send("state", ["state": "finishing"])
        await me?.finish()
        await them?.finish()
        try? pcm.close()
        do {
            let duration = try encode(dir: dir)
            events.send("saved", ["file": "audio.m4a", "ms": milliseconds(duration)])
        } catch {
            events.send("warn", ["code": "encode", "text": "Audio was kept uncompressed: \(error.localizedDescription)"])
        }
        await video?.finish()
        events.send("end")
    }
}

/// Raised once, from any thread.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false
    var isUp: Bool { lock.withLock { up } }
    func raise() { lock.withLock { up = true } }
}

final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (() -> Void)?
    init(_ action: @escaping () -> Void) { self.action = action }
    func run() {
        lock.lock()
        let pending = action
        action = nil
        lock.unlock()
        pending?()
    }
}

func readSamples(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    guard let resampler = Resampler(sourceRate: file.processingFormat.sampleRate) else { throw problem("Unsupported audio file.") }
    var samples: [Float] = []
    while file.framePosition < file.length {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 32_768) else { break }
        try file.read(into: buffer)
        if buffer.frameLength == 0 { break }
        samples.append(contentsOf: resampler.convert(downmix(buffer.audioBufferList)))
    }
    return samples
}

/// Compresses `audio.pcm` to `audio.m4a` and removes the original. Returns the duration in seconds.
func encode(dir: URL) throws -> Double {
    let source = dir.appendingPathComponent("audio.pcm")
    let target = dir.appendingPathComponent("audio.m4a")
    let partial = dir.appendingPathComponent("audio.partial.m4a")
    try? FileManager.default.removeItem(at: partial)
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
    var frames = 0
    do {
        let output = try AVAudioFile(forWriting: partial, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 64_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        while let data = try input.read(upToCount: 4 * 65_536), data.count >= 4 {
            let count = data.count / 4
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            data.withUnsafeBytes { raw in
                for frame in 0..<count {
                    for channel in 0..<2 {
                        let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: frame * 4 + channel * 2, as: Int16.self))
                        buffer.floatChannelData![channel][frame] = Float(sample) / 32_768
                    }
                }
            }
            try output.write(from: buffer)
            frames += count
        }
    }
    guard frames > 0 else { throw problem("Nothing was recorded.") }
    _ = try FileManager.default.replaceItemAt(target, withItemAt: partial)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    try FileManager.default.removeItem(at: source)
    return Double(frames) / sampleRate
}
