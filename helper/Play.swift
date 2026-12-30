@preconcurrency import AVFoundation

/// Plays a recording, taking `pause`, `resume`, `seek MS`, `rate X`, `volume X` and `stop` from the control file.
func play(file: URL, control: Control, events: Events, from start: Int, rate: Float, volume: Float) async throws {
    let item = AVPlayerItem(url: file)
    // Keeps voices at their own pitch, and clear, at every speed.
    item.audioTimePitchAlgorithm = .timeDomain
    let length = try await item.asset.load(.duration).seconds
    let player = AVPlayer(playerItem: item)
    player.automaticallyWaitsToMinimizeStalling = false
    player.actionAtItemEnd = .pause
    player.volume = volume
    player.defaultRate = rate
    let place = { @Sendable (seconds: Double) in
        _ = await player.seek(to: CMTime(seconds: min(max(seconds, 0), length), preferredTimescale: 1_000), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    await place(Double(start) / 1_000)
    player.play()
    let queue = DispatchQueue(label: "minutes.player")
    nonisolated(unsafe) var paused = false
    let report = { @Sendable in events.send("play", ["at": milliseconds(player.currentTime().seconds), "on": !paused]) }

    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        let once = Once { done.resume() }
        control.start { words in
            queue.async {
                let value = words.count > 1 ? Double(words[1]) : nil
                switch words[0] {
                case "pause": paused = true; player.pause()
                case "resume": paused = false; player.play()
                case "seek": if let value { Task { await place(value / 1_000); queue.async { report() } } }
                case "rate":
                    guard let value else { break }
                    player.defaultRate = Float(value)
                    // Setting the rate of a paused player would start it.
                    if !paused { player.rate = Float(value) }
                case "volume": if let value { player.volume = Float(value) }
                case "stop": once.run()
                default: break
                }
                report()
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100))
        timer.setEventHandler {
            if paused { return }
            if player.currentTime().seconds >= length - 0.05 || item.status == .failed { once.run(); return }
            report()
        }
        timer.resume()
        Lifetime.keep([timer, whenParentExits { once.run() }])
    }
    player.pause()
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
