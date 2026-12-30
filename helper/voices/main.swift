import FluidAudio
import Foundation

/// Tells the voices in a finished recording apart. A program of its own because its models' code would slow every
/// start of the helper, which hands over to it; see `helper/main.swift`.
let options = Options(CommandLine.arguments)
AppLogger.mirrorsToConsole = false

/// The exact error, for whoever looks into it. What the user reads is the last line, from `die`.
func note(_ error: Error) { FileHandle.standardError.write(Data("\(error)\n".utf8)) }

/// Who speaks when on one side of the recording. Voice `v` of the turns has the print `prints[v]`.
func listen(to sound: any AudioSampleSource, with models: OfflineDiarizerModels, speakers: Int? = nil) async throws -> (turns: [Turn], prints: [[Float]]) {
    var config = OfflineDiarizerConfig()
    // Windows closer together than the default: more accurate, for twice the time.
    config.segmentation.stepRatio = 0.1
    config.embedding.minSegmentDurationSeconds = 0
    config.segmentation.batchSize = 8
    config.zeroVoteReembed.enabled = true
    let diarizer = OfflineDiarizerManager(config: speakers.map { config.withSpeakers(max: $0) } ?? config)
    diarizer.initialize(models: models)
    let result: DiarizationResult
    do { result = try await diarizer.process(audioSource: sound, audioLoadingSeconds: 0) } catch OfflineDiarizationError.noSpeechDetected {
        return ([], [])
    }
    let names = Array(Set(result.segments.map(\.speakerId))), end = sound.sampleCount * 1_000 / Int(sampleRate)
    let turns = result.segments.map {
        Turn(a: milliseconds(Double($0.startTimeSeconds)), b: min(end, milliseconds(Double($0.endTimeSeconds))), v: names.firstIndex(of: $0.speakerId)!)
    }.filter { $0.b - $0.a >= 100 }
    let prints = names.map { Voice.normalized(result.speakerDatabase?[$0] ?? []) }
    let again = try await listenAgain(to: sound, turns: turns, prints: prints, with: diarizer)
    let (tidied, order) = Voice.tidy(again.turns)
    return (tidied, order.map { again.prints[$0] })
}

/// The first pass hears ten seconds at a time, and gives a quick reply to whoever spoke around it. This compares
/// every second and a half with each voice, which moves those replies to whoever made them.
func listenAgain(
    to sound: any AudioSampleSource, turns: [Turn], prints: [[Float]], with diarizer: OfflineDiarizerManager
) async throws -> (turns: [Turn], prints: [[Float]]) {
    guard prints.count > 1 else { return (turns, prints) }
    let clear = Voice.clear(turns), looks = clear.map { Voice.looks(at: turns[$0]) }
    let heard = try await diarizer.embedSpans(audioSource: sound, spans: looks.joined().map { Double($0.lowerBound) / 1_000..<Double($0.upperBound) / 1_000 })
        .map(Voice.normalized)
    var prints = prints, paths: [[Int]] = []
    // Once more with the prints that the first round makes purer.
    for _ in 0..<2 {
        var at = 0
        paths = zip(clear, looks).map { index, looks in
            defer { at += looks.count }
            return Voice.path(heard[at..<at + looks.count].map { look in prints.map { Voice.likeness(look, $0) } }, was: turns[index].v)
        }
        let whose = Array(paths.joined())
        for voice in prints.indices {
            let own = whose.indices.filter { whose[$0] == voice }
            // Under five seconds say less about a voice than the first pass did.
            if own.count >= 10 { prints[voice] = Voice.normalized(own.reduce(into: [Float](repeating: 0, count: 256)) { sum, look in
                for index in sum.indices { sum[index] += heard[look][index] }
            }) }
        }
    }
    var result = turns.indices.filter { !clear.contains($0) }.map { turns[$0] }
    for (index, path) in zip(clear, paths) { result += Voice.cut(turns[index], along: path) }
    return (result, prints)
}

func total(_ turns: [Turn], of voice: Int) -> Int { turns.reduce(0) { $0 + ($1.v == voice ? $1.b - $1.a : 0) } }

/// The user's own voice: the one the microphone hears while nobody else speaks. Empty when that is too little,
/// or is not clearly one person.
func own(_ left: Sound, others: (turns: [Turn], prints: [[Float]]), with models: OfflineDiarizerModels) async throws -> [Float] {
    let perMillisecond = Int(sampleRate) / 1_000
    var alone: [Float] = []
    // Without headphones the microphone hears the others too, a little late.
    for part in Voice.quiet(between: others.turns, until: left.sampleCount / perMillisecond, margin: 300, shortest: 1_000) {
        let samples = left.samples(part.lowerBound * perMillisecond..<part.upperBound * perMillisecond)
        // Long silences are left out, and a quarter of an hour is plenty.
        if samples.contains(where: { abs($0) > 0.01 }) { alone += samples }
        if alone.count > 15 * 60 * Int(sampleRate) { break }
    }
    let heard = try await listen(to: ArrayAudioSampleSource(samples: alone), with: models)
    let times = heard.prints.indices.map { total(heard.turns, of: $0) }
    guard let most = times.indices.max(by: { times[$0] < times[$1] }), times[most] >= 20_000,
          times[most] * 10 >= times.reduce(0, +) * 7,
          !others.prints.contains(where: { Voice.likeness($0, heard.prints[most]) >= Voice.close }) else { return [] }
    return heard.prints[most]
}

do {
    switch options.command {
    case "voices-ready": json(["ready": Models.ready, "mb": Models.megabytes])

    case "voices-get": try await Models.get()

    case "voices":
        Lifetime.keep([whenParentExits { exit(1) }])
        let recording = URL(fileURLWithPath: options.require("dir")).appendingPathComponent("audio.m4a")
        guard FileManager.default.fileExists(atPath: recording.path) else { throw problem("This meeting has no recording to listen to.") }
        let known = try options["known"].map { try JSONDecoder().decode([Known].self, from: Data(contentsOf: URL(fileURLWithPath: $0))) } ?? []
        let models = try await Models.load()
        let (left, right) = try Sound.sides(of: recording)
        let heard = try await listen(to: right, with: models, speakers: options["speakers"].flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil })
        let names = Voice.match(heard.prints, with: known)
        let me = if let left { try await own(left, others: heard, with: models) } else { [Float]() }
        json([
            "voices": heard.prints.indices.map { voice in
                ["id": voice, "ms": total(heard.turns, of: voice), "print": heard.prints[voice].map(Double.init), "known": names[voice]] as [String: Any]
            },
            "segments": heard.turns.map { ["a": $0.a, "b": $0.b, "v": $0.v] },
            "me": me.map(Double.init),
        ])

    default: die("usage: minutes-voices voices|voices-ready|voices-get [--option value]...", code: 64)
    }
} catch {
    if (error as NSError).domain == "Minutes" { die(error.localizedDescription) }
    note(error)
    die("The voices in this recording could not be told apart.")
}
