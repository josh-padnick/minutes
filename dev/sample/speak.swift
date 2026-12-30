// Speaks conversation.txt and writes the meeting's audio.m4a, its meeting.json without notes, and timeline.json for
// video.swift. Nothing is played out loud.
//
//     swift speak.swift conversation.txt OUT_DIR TIMELINE
//
// Run it with `swift`, not compiled: macOS offers its best voices only to Apple's own programs.
import AVFoundation

struct Voice { let name, fullName: String, speed: Float, pitch: Double, voice: AVSpeechSynthesisVoice }
struct Spoken: Codable { let who: String, start, end: Int, text: String }
struct Shared: Codable { let at: Int, by, picture: String }
struct Timeline: Codable { var title = "", duration = 0, people: [String: String] = [:], lines: [Spoken] = [], shared: [Shared] = [] }

let rate = 16_000.0  // what Minutes records at
let arguments = CommandLine.arguments
guard arguments.count == 4 else { fatalError("usage: swift speak.swift conversation.txt OUT_DIR TIMELINE") }

/// Speaks one line and returns it at the recording's rate, without the silence around it.
func speak(_ text: String, _ v: Voice) -> [Float] {
    final class Finish: NSObject, AVSpeechSynthesizerDelegate {
        var done = false
        func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) { done = true }
    }
    let synthesizer = AVSpeechSynthesizer(), finish = Finish()
    synthesizer.delegate = finish
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = v.voice
    utterance.rate = v.speed
    var raw: [Float] = [], from = rate
    synthesizer.write(utterance) { buffer in
        guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return }
        from = pcm.format.sampleRate
        if let floats = pcm.floatChannelData?[0] {
            raw += UnsafeBufferPointer(start: floats, count: Int(pcm.frameLength))
        } else if let ints = pcm.int16ChannelData?[0] {
            raw += UnsafeBufferPointer(start: ints, count: Int(pcm.frameLength)).map { Float($0) / 32_768 }
        }
    }
    let limit = Date().addingTimeInterval(60)
    while !finish.done, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }

    // Claiming another rate for the samples makes the voice deeper or lighter, like a tape at another speed.
    let source = AVAudioFormat(standardFormatWithSampleRate: (from * v.pitch).rounded(), channels: 1)!
    let target = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(max(raw.count, 1)))!
    input.frameLength = AVAudioFrameCount(raw.count)
    raw.withUnsafeBufferPointer { if let samples = $0.baseAddress { input.floatChannelData![0].update(from: samples, count: raw.count) } }
    let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(raw.count) * rate / source.sampleRate) + 1_024)!
    var given = false
    AVAudioConverter(from: source, to: target)!.convert(to: output, error: nil) { _, status in
        status.pointee = given ? .endOfStream : .haveData
        given = true
        return input
    }
    let samples = Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    guard let first = samples.firstIndex(where: { abs($0) > 0.01 }), let last = samples.lastIndex(where: { abs($0) > 0.01 }) else {
        fatalError("\(v.name) said nothing for: \(text)")
    }
    let clip = samples[max(0, first - 160)...min(samples.count - 1, last + 480)]
    // Everyone is about as loud as everyone else, and nobody clips.
    let loud = clip.filter { abs($0) > 0.01 }
    let level = (loud.reduce(0) { $0 + $1 * $1 } / Float(loud.count)).squareRoot()
    let gain = min(0.13 / level, 0.9 / clip.map(abs).max()!)
    return clip.map { $0 * gain }
}

// MARK: Read the conversation and lay it out in time

let installed = AVSpeechSynthesisVoice.speechVoices()
var voices: [String: Voice] = [:], people: [String] = [], timeline = Timeline()
var started = 0, marks: [[String: Any]] = []
var sides: [String: [Float]] = ["You": [], "Them": []]
var end = 0, speaker = ""
let milliseconds = { (samples: Int) in samples * 1_000 / Int(rate) }

/// A natural pause that is different each time but the same on every run.
func pause(after same: Bool) -> Double {
    let wobble = Double((timeline.lines.count * 7_919) % 101) / 100
    return same ? 0.22 + 0.25 * wobble : 0.2 + 0.45 * wobble
}

for (number, raw) in try String(contentsOfFile: arguments[1], encoding: .utf8).components(separatedBy: "\n").enumerated() {
    let line = raw.trimmingCharacters(in: .whitespaces)
    if line.isEmpty || line.hasPrefix("#") { continue }
    func bad() -> Never { fatalError("conversation line \(number + 1) makes no sense: \(line)") }
    if line.hasPrefix("@") {
        let words = line.split(separator: " ", maxSplits: 2).map(String.init)
        switch words[0] {
        case "@screen" where words.count == 3: timeline.shared.append(Shared(at: milliseconds(end) + 350, by: words[1], picture: words[2]))
        case "@screen": timeline.shared.append(Shared(at: milliseconds(end) + 350, by: "", picture: ""))
        case "@highlight": marks.append(["at": milliseconds(end), "text": ""])
        case "@note": marks.append(["at": milliseconds(end), "text": String(line.dropFirst(6))])
        default: bad()
        }
        continue
    }
    guard let colon = line.range(of: ": ") else { bad() }
    let head = line[..<colon.lowerBound].split(separator: " "), text = String(line[colon.upperBound...])
    switch head[0] {
    case "title": timeline.title = text
    case "started": started = Int(try Date(text, strategy: .iso8601).timeIntervalSince1970) * 1_000
    case "voice":
        let parts = text.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let wanted = parts[4].components(separatedBy: ", ")
        guard let found = wanted.lazy.compactMap({ id in installed.first { $0.identifier == id } }).first else {
            fatalError("None of \(parts[0])'s voices are on this Mac: \(parts[4])")
        }
        print("\(parts[0]): \(found.identifier)")
        voices[parts[0]] = Voice(name: parts[0], fullName: parts[1], speed: Float(parts[2])!, pitch: Double(parts[3])!, voice: found)
        timeline.people[parts[0]] = parts[1].isEmpty ? parts[0] : parts[1]
        if parts[0] != "You" { people.append(parts[0]) }
    default:
        guard let voice = voices[String(head[0])] else { bad() }
        var gap = pause(after: voice.name == speaker)
        if head.count > 1 {
            guard let given = Double(head[1].trimmingCharacters(in: ["(", ")"])) else { bad() }
            gap = given
        }
        let clip = speak(text, voice)
        let start = max(0, end + Int(gap * rate)), side = voice.name == "You" ? "You" : "Them"
        if sides[side]!.count < start + clip.count { sides[side]! += [Float](repeating: 0, count: start + clip.count - sides[side]!.count) }
        for (i, sample) in clip.enumerated() { sides[side]![start + i] += sample }
        timeline.lines.append(Spoken(who: voice.name, start: milliseconds(start), end: milliseconds(start + clip.count), text: text))
        end = max(end, start + clip.count)
        speaker = voice.name
    }
}
// End on a whole tenth of a second, which is one frame of the video.
let total = (Int((Double(end) / rate + 1.5) * 10)) * Int(rate) / 10
timeline.duration = milliseconds(total)

// MARK: Save

let folder = URL(fileURLWithPath: arguments[2]).appendingPathComponent("meetings/\(started)")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
do {
    // The same file the helper writes: you on the left, everyone else on the right.
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total))!
    buffer.frameLength = AVAudioFrameCount(total)
    for (channel, side) in ["You", "Them"].enumerated() {
        for i in 0..<total { buffer.floatChannelData![channel][i] = i < sides[side]!.count ? max(-1, min(1, sides[side]![i])) : 0 }
    }
    let file = try AVAudioFile(forWriting: folder.appendingPathComponent("audio.m4a"), settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 64_000,
    ], commonFormat: .pcmFormatFloat32, interleaved: false)
    try file.write(from: buffer)
}
let lines = timeline.lines.sorted { $0.start < $1.start }.map { line -> [String: Any] in
    var out: [String: Any] = ["who": line.who == "You" ? "Me" : "Them", "start": line.start, "end": line.end, "text": line.text, "echo": false]
    if let person = people.firstIndex(of: line.who) { out["person"] = person }
    return out
}
let meeting: [String: Any] = [
    "id": "\(started)", "title": timeline.title, "started": started, "duration": timeline.duration, "app": "Zoom", "them": "Them",
    "people": people.map { timeline.people[$0]! }, "attended": true, "titled": true, "template": "general", "lines": lines, "marks": marks,
]
try JSONSerialization.data(withJSONObject: meeting, options: [.sortedKeys, .withoutEscapingSlashes]).write(to: folder.appendingPathComponent("meeting.json"))
try JSONEncoder().encode(timeline).write(to: URL(fileURLWithPath: arguments[3]))
print("\(lines.count) lines, \(timeline.duration / 1_000) s")
