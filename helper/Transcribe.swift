@preconcurrency import AVFoundation
import Speech

/// Streams one speaker channel through Apple's on-device speech model.
final class ChannelTranscriber: @unchecked Sendable {
    private let who: String
    private let events: Events
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private let results: Task<Void, Never>

    static func locale(matching identifier: String) async throws -> Locale {
        guard SpeechTranscriber.isAvailable else { throw problem("On-device transcription is not available on this Mac.") }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)) else {
            throw problem("On-device transcription does not support \(identifier).")
        }
        return locale
    }

    /// Downloads the speech model for `locale` the first time it is needed.
    static func installModel(for locale: Locale, onDownload: () -> Void) async throws {
        let probe = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
            onDownload()
            try await request.downloadAndInstall()
        }
    }

    init(who: String, locale: Locale, vocabulary: [String], events: Events) async throws {
        self.who = who
        self.events = events
        let transcriber = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange]
        )
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw problem("The speech model has no usable audio format.")
        }
        self.transcriber = transcriber
        self.format = format
        analyzer = SpeechAnalyzer(modules: [transcriber])
        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings = [.general: vocabulary]
            try? await analyzer.setContext(context)
        }
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
        self.feed = feed
        results = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let start = result.range.start.seconds
                    let end = result.range.end.seconds
                    guard start.isFinite, end.isFinite, !(text.isEmpty && result.isFinal) else { continue }
                    events.send(result.isFinal ? "final" : "partial", [
                        "who": who, "a": milliseconds(start), "b": milliseconds(end), "text": text,
                    ])
                }
            } catch {
                events.send("warn", ["code": "transcriber", "text": error.localizedDescription])
            }
        }
        try await analyzer.prepareToAnalyze(in: format)
        try await analyzer.start(inputSequence: stream)
    }

    func accept(_ samples: [Float]) {
        let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        guard let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        if format == source { feed.yield(AnalyzerInput(buffer: input)); return }
        guard format.sampleRate == sampleRate,
              let converter = AVAudioConverter(from: source, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: input.frameLength),
              (try? converter.convert(to: output, from: input)) != nil else { return }
        feed.yield(AnalyzerInput(buffer: output))
    }

    func finish() async {
        feed.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await results.value
    }
}

func milliseconds(_ seconds: Double) -> Int { max(0, Int((seconds * 1_000).rounded())) }

func problem(_ text: String) -> NSError {
    NSError(domain: "Minutes", code: 10, userInfo: [NSLocalizedDescriptionKey: text])
}
