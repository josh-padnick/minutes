import AppKit
@preconcurrency import AVFoundation
@preconcurrency import ScreenCaptureKit

/// Films the call's window, without sound, into `video.mp4`, on the same timeline as the audio. The recording
/// never waits for this and never hears of its failures: at worst the meeting has no video.
final class Video: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let file: URL
    private let events: Events
    private let guest: pid_t?
    private let position: @Sendable (Double) -> Double?
    private let queue = DispatchQueue(label: "minutes.video", qos: .utility)
    private var closing: Task<Void, Never>?

    // Used by the loop in `start` only.
    private var app = ""
    private var canvas: CGSize?

    // Used on `queue` only.
    private var stream: SCStream?
    private var filmed: CallWindow?
    private var waiting: [(picture: CVPixelBuffer, taken: Double)] = []
    private var last: (picture: CVPixelBuffer, at: Int64)?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var stopped = false

    private static let largest = CGSize(width: 1_600, height: 1_000)
    private static let framesPerSecond = 10
    /// A browser can draw another tab a moment before its title changes, so a picture is kept only when the title
    /// still names the call this many seconds later.
    private static let doubt = 0.3
    /// Nothing arrives while the window is still, so its picture is repeated. A crash then loses seconds, not minutes.
    private static let still: Int64 = 2_000

    /// `position` turns host time into seconds of audio, or nil while paused. `guest` is the only process to film,
    /// instead of the app that is in a call.
    init(dir: URL, events: Events, guest: pid_t?, position: @escaping @Sendable (Double) -> Double?) {
        file = dir.appendingPathComponent("video.mp4")
        self.events = events
        self.guest = guest
        self.position = position
    }

    func start() {
        guard CGPreflightScreenCaptureAccess() else { events.send("video", ["on": false]); return }
        // Outside an app, ScreenCaptureKit aborts the process unless something has connected to the window server.
        _ = CGMainDisplayID()
        Task.detached(priority: .utility) { [self] in
            while !queue.sync(execute: { stopped }) {
                await aim()
                for _ in 0..<10 {
                    queue.sync { keep() }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }

    /// Ends the video at `seconds` of audio. Returns at once; `finish` waits for the file.
    func stop(at seconds: Double) {
        closing = Task.detached { [self] in
            let ending = queue.sync {
                keep(until: seconds)
                stopped = true
                return (stream: letGo(), writer: close(at: seconds))
            }
            await ending.writer?.finishWriting()
            protect()
            try? await ending.stream?.stopCapture()
        }
    }

    /// Waits for the file to be complete, but not forever: a broken video must not hold up the meeting.
    func finish() async {
        guard let closing else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let once = Once { done.resume() }
            Task.detached { await closing.value; once.run() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { once.run() }
        }
    }

    // MARK: Choosing the window

    private func aim() async {
        if guest != nil {
            app = CallWindow.guest
        } else {
            // Apps can let go of the microphone while muted, so the last one known stays.
            let calls = activeCalls()
            if !calls.contains(app), let call = calls.first { app = call }
        }
        guard !app.isEmpty else { return }
        let current = queue.sync { filmed }
        let next = CallWindow.choose(windows([.optionAll, .excludeDesktopElements]), app: app, current: current?.id)
        if let next, next.id == current?.id {
            guard next.size != current?.size else { return }
            let resized = queue.sync { filmed?.size = next.size; return stream }
            try? await resized?.updateConfiguration(setup(for: next.size))
            return
        }
        guard next != nil || current != nil else { return }
        try? await queue.sync { letGo() }?.stopCapture()
        guard let next else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            guard let window = content.windows.first(where: { $0.windowID == next.id }) else { return }
            let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: setup(for: next.size), delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            let late = queue.sync {
                if !stopped { (self.stream, filmed) = (stream, next) }
                return stopped
            }
            if !late { try await stream.startCapture() }
        } catch {
            queue.sync { ended(error) }
        }
    }

    /// Windows of the app being filmed. The titles of others are not even read.
    private func windows(_ which: CGWindowListOption, of id: CGWindowID = kCGNullWindowID) -> [CallWindow] {
        let list = CGWindowListCopyWindowInfo(which, id) as? [[CFString: Any]] ?? []
        return list.compactMap { info in
            guard let layer = info[kCGWindowLayer] as? Int, layer == 0, let pid = info[kCGWindowOwnerPID] as? pid_t,
                  let id = info[kCGWindowNumber] as? CGWindowID, let bounds = info[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            let owner = guest == nil
                ? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier.flatMap(callApp) : pid == guest ? CallWindow.guest : nil
            guard owner == app else { return nil }
            return CallWindow(
                id: id, app: app, title: info[kCGWindowName] as? String ?? "", size: frame.size, layer: layer,
                onScreen: info[kCGWindowIsOnscreen] as? Bool ?? false
            )
        }
    }

    private func setup(for size: CGSize) -> SCStreamConfiguration {
        // The first window sets the shape of the whole video. Later ones are fitted into it.
        let canvas = self.canvas ?? {
            let shape = min(max(size.width / size.height, 4 / 3), 16 / 9)
            let width = min(Video.largest.width, Video.largest.height * shape)
            let even = { (length: Double) in (length / 2).rounded() * 2 }
            return CGSize(width: even(width), height: even(width / shape))
        }()
        self.canvas = canvas
        let setup = SCStreamConfiguration()
        (setup.width, setup.height) = (Int(canvas.width), Int(canvas.height))
        setup.scalesToFit = true
        setup.preservesAspectRatio = true
        // Without this a window of another shape sits in the top left corner.
        let scale = min(canvas.width / size.width, canvas.height / size.height)
        let (width, height) = (size.width * scale, size.height * scale)
        setup.destinationRect = CGRect(x: (canvas.width - width) / 2, y: (canvas.height - height) / 2, width: width, height: height).integral
        setup.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(Video.framesPerSecond))
        setup.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        setup.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        setup.queueDepth = 8
        setup.showsCursor = false
        setup.ignoreShadowsSingleWindow = true
        setup.includeChildWindows = false
        return setup
    }

    // MARK: Pictures, all on `queue`

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        let details = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        guard stream === self.stream, details?.first?[.status] as? Int == SCFrameStatus.complete.rawValue,
              let picture = sample.imageBuffer else { return }
        waiting.append((picture, sample.presentationTimeStamp.seconds))
        // ScreenCaptureKit has only a few buffers to fill, so it must get them back even when nothing can be written.
        if waiting.count > 5 { waiting.removeFirst() }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [self] in if stream === self.stream { ended(error) } }
    }

    private func ended(_ error: Error) {
        _ = letGo()
        // Anything else, such as a closed window, is tried again with the next look.
        if let code = (error as? SCStreamError)?.code, [.userDeclined, .userStopped].contains(code) { giveUp() }
    }

    private func letGo() -> SCStream? {
        defer { (stream, filmed, waiting) = (nil, nil, []) }
        return stream
    }

    private func giveUp() {
        guard !stopped else { return }
        stopped = true
        events.send("video", ["on": false])
        if let stream = letGo() { Task.detached { try? await stream.stopCapture() } }
    }

    /// Writes the pictures that have waited long enough, up to `end` seconds of audio.
    private func keep(until end: Double? = nil) {
        guard !stopped else { return }
        if let filmed, !waiting.isEmpty {
            let now = windows(.optionIncludingWindow, of: filmed.id).first
            if now?.showsCall != true, let stream = letGo() { Task.detached { try? await stream.stopCapture() } }
        }
        let settled = AVAudioTime.seconds(forHostTime: mach_absolute_time()) - (end == nil ? Video.doubt : 0)
        while let next = waiting.first, next.taken <= settled, let at = position(next.taken), at < end ?? .infinity {
            guard write(next.picture, at: at) else { break }
            waiting.removeFirst()
        }
        guard let at = position(settled) else {
            // Paused. What the window shows by the end of the pause is what the video goes on with.
            waiting = waiting.suffix(1)
            return
        }
        if let last, end == nil, Int64(at * 1_000) - last.at >= Video.still { _ = write(last.picture, at: at) }
    }

    /// False when the picture has to be offered again.
    private func write(_ picture: CVPixelBuffer, at seconds: Double) -> Bool {
        if writer == nil {
            do { try open(CVPixelBufferGetWidth(picture), CVPixelBufferGetHeight(picture)) } catch { giveUp(); return false }
        }
        // Appending to a writer that failed would raise an exception and take the audio down with it.
        guard let writer, let input, let adaptor, writer.status == .writing else { giveUp(); return false }
        guard input.isReadyForMoreMediaData else { return false }
        // Filming starts a moment after the audio, and playback must not open on black.
        let at = if let last { max(Int64(seconds * 1_000), last.at + 1) } else { seconds < 5 ? 0 : Int64(seconds * 1_000) }
        guard adaptor.append(picture, withPresentationTime: CMTime(value: at, timescale: 1_000)) else { giveUp(); return false }
        if last == nil { events.send("video", ["on": true]) }
        last = (picture, at)
        return true
    }

    // MARK: The file

    private func open(_ width: Int, _ height: Int) throws {
        try? FileManager.default.removeItem(at: file)
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        // Fragments keep the file playable when the helper is killed.
        writer.movieFragmentInterval = CMTime(value: 5, timescale: 1)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 500_000, AVVideoExpectedSourceFrameRateKey: Video.framesPerSecond,
                AVVideoMaxKeyFrameIntervalDurationKey: 5, AVVideoAllowFrameReorderingKey: false,
            ],
        ])
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw problem("This Mac cannot write the video.") }
        writer.add(input)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        guard writer.startWriting() else { throw writer.error ?? problem("Could not save the video.") }
        protect()
        writer.startSession(atSourceTime: .zero)
        (self.writer, self.input, self.adaptor) = (writer, input, adaptor)
    }

    /// The last picture stays until the audio ends.
    private func close(at seconds: Double) -> AVAssetWriter? {
        guard let writer, let input, let last, writer.status == .writing else { return nil }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: max(Int64(seconds * 1_000), last.at + 1), timescale: 1_000))
        return writer
    }

    private func protect() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
