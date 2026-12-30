@preconcurrency import AVFoundation

/// Plays a recording, taking `pause`, `resume`, `seek MS`, `rate X` and `stop` from the control file.
func play(file: URL, control: Control, events: Events, from start: Int, rate: Float) async throws {
    let player = try AVAudioPlayer(contentsOf: file)
    player.enableRate = true
    player.rate = rate
    player.currentTime = Double(start) / 1_000
    player.prepareToPlay()
    player.play()
    let queue = DispatchQueue(label: "minutes.player")
    let report = { @Sendable in events.send("play", ["at": milliseconds(player.currentTime), "on": player.isPlaying]) }

    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        let once = Once { done.resume() }
        nonisolated(unsafe) var paused = false
        control.start { words in
            queue.async {
                switch words[0] {
                case "pause": paused = true; player.pause()
                case "resume": paused = false; player.play()
                case "seek": if words.count > 1, let ms = Double(words[1]) { player.currentTime = min(ms / 1_000, player.duration) }
                case "rate": if words.count > 1, let value = Float(words[1]) { player.rate = value }
                case "stop": once.run()
                default: break
                }
                report()
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100))
        timer.setEventHandler {
            if !player.isPlaying && !paused { once.run(); return }
            if player.isPlaying { report() }
        }
        timer.resume()
        Lifetime.keep([timer, whenParentExits { once.run() }])
    }
    player.stop()
    events.send("end")
}

func exportClip(file: URL, from: Int, to: Int, out: URL) async throws {
    let asset = AVURLAsset(url: file)
    guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
        throw problem("This recording cannot be clipped.")
    }
    session.timeRange = CMTimeRange(
        start: CMTime(value: CMTimeValue(from), timescale: 1_000), end: CMTime(value: CMTimeValue(to), timescale: 1_000)
    )
    try? FileManager.default.removeItem(at: out)
    try await session.export(to: out, as: .m4a)
}
