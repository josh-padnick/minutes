// Checks the audio timeline without any devices or permissions. Run by scripts/test.sh.
import AVFoundation

func expect(_ condition: Bool, _ what: String, line: Int = #line) {
    if !condition { print("FAILED line \(line): \(what)"); exit(1) }
}
func ones(_ count: Int, _ value: Float = 1) -> [Float] { [Float](repeating: value, count: count) }

do { // Steady blocks join up even when their times wobble.
    let track = Track()
    track.append(ones(1_600, 1), at: 0)
    track.append(ones(1_600, 2), at: 1_900)
    track.append(ones(1_600, 3), at: 3_000)
    let out = track.take(from: 0, count: 4_800)
    expect(out == ones(1_600, 1) + ones(1_600, 2) + ones(1_600, 3), "small jitter is ignored")
}
do { // A dropout becomes silence, so later words keep their place.
    let track = Track()
    track.append(ones(1_600), at: 0)
    track.append(ones(1_600, 2), at: 16_000)
    let out = track.take(from: 0, count: 17_600)
    expect(out[1_600] == 0 && out[15_999] == 0 && out[16_000] == 2, "a gap is filled with silence")
}
do { // A clock that runs fast loses the overlap instead of drifting later and later.
    let track = Track()
    track.append(ones(16_000), at: 0)
    track.append(ones(4_000, 2), at: 14_000)
    let out = track.take(from: 0, count: 18_000)
    expect(out[15_999] == 1 && out[16_000] == 2 && out.filter { $0 == 2 }.count == 2_000, "an overlap is dropped")
}
do { // Reading ahead of a late device returns silence and does not shift what arrives next.
    let track = Track()
    expect(track.take(from: 0, count: 8_000) == ones(8_000, 0), "nothing yet is silence")
    expect(!track.heardSignal, "silence is not a signal")
    track.append(ones(1_600), at: 8_000)
    expect(track.take(from: 8_000, count: 1_600) == ones(1_600), "late audio lands in place")
    expect(track.heardSignal, "sound is a signal")
}
do { // One second at 48 kHz stays one second at 16 kHz across many small blocks, and keeps its pitch.
    let resampler = Resampler(sourceRate: 48_000)!
    let tone = (0..<48_000).map { Float(sin(2 * .pi * 440 * Double($0) / 48_000)) }
    var out: [Float] = []
    for start in stride(from: 0, to: tone.count, by: 480) { out += resampler.convert(Array(tone[start..<start + 480])) }
    expect(abs(out.count - 16_000) < 200, "duration is kept, got \(out.count)")
    let crossings = zip(out, out.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
    expect(abs(crossings - 440) < 6, "pitch is kept, got \(crossings)")
}
print("helper: timeline checks passed")

// MARK: Speaker names

func expectEqual<T: Equatable>(_ got: T, _ want: T, line: Int = #line) { expect(got == want, "got \(got), want \(want)", line: line) }

do { // Zoom's descriptions, as Zoom 7.2.5 writes them.
    expectEqual(ZoomLabels.tile("Ana Ruiz, Computer audio unmuted, Video off, Active speaker"), .init(name: "Ana Ruiz", talking: true))
    expectEqual(ZoomLabels.tile("Lee, Sam (Host, me), Computer audio muted, Video on"), .init(name: "Lee, Sam", isMe: true, muted: true))
    expectEqual(ZoomLabels.tile("Kim (Acme), No audio connected"), .init(name: "Kim (Acme)", muted: true))
    expectEqual(ZoomLabels.tile("View options, Speaker"), nil)
    expectEqual(ZoomLabels.talking("Talking: Ana Ruiz (Host)"), "Ana Ruiz")
    expectEqual(ZoomLabels.talking("Talking: "), nil)
}
do { // Who is talking, from the strongest sign to the weakest.
    func tile(_ name: String, muted: Bool = false, talking: Bool = false, area: Double = 100) -> (tile: ZoomLabels.Tile, area: Double) {
        (.init(name: name, muted: muted, talking: talking), area)
    }
    func talking(_ tiles: [(tile: ZoomLabels.Tile, area: Double)], labels: [String] = [], speakerView: Bool = false) -> [String] {
        ZoomLabels.sighting(tiles: tiles, labels: labels, speakerView: speakerView, myName: "me").talking
    }
    expectEqual(talking([tile("Me"), tile("Ana", talking: true), tile("Ben")]), ["Ana"])
    expectEqual(talking([tile("Me"), tile("Ana"), tile("Ben")]), [])
    expectEqual(talking([tile("Me"), tile("Ana"), tile("Ben")], labels: ["Ben"]), ["Ben"])
    expectEqual(talking([tile("Me"), tile("Ana", area: 900), tile("Ben")], speakerView: true), ["Ana"])
    expectEqual(talking([tile("Me"), tile("Ana", area: 900), tile("Ben")]), [])
    expectEqual(talking([tile("Me"), tile("Ana", muted: true), tile("Ben")]), ["Ben"])
    expectEqual(talking([tile("Me", talking: true), tile("Ana"), tile("Ben")]), [])
}
do { // Turns are reported in pieces, survive short gaps, and never include the user.
    var tracker = NameTracker(), log: [String] = []
    let emit = { (type: String, fields: [String: Any]) in
        log.append(type == "people" ? "people \((fields["names"] as! [String]).joined(separator: "+"))" : "\(fields["name"]!) \(fields["a"]!)-\(fields["b"]!)")
    }
    let everyone = ["Me", "Ana", "Ben"]
    for now in stride(from: 0, through: 1_200, by: 300) { tracker.take(Sighting(people: everyone, talking: ["Ana"], me: "Me"), at: now, emit: emit) }
    tracker.take(Sighting(people: everyone, talking: [], me: "Me"), at: 1_500, emit: emit)
    tracker.take(Sighting(people: everyone, talking: ["Ana", "Me"], me: "Me"), at: 1_800, emit: emit)
    for now in stride(from: 2_100, through: 3_000, by: 300) { tracker.take(Sighting(people: everyone, talking: ["Ben"], me: "Me"), at: now, emit: emit) }
    tracker.finish(emit: emit)
    expectEqual(log, ["people Ana+Ben", "Ana 0-1200", "Ana 1200-1800", "Ben 2100-3000"])
}
print("helper: speaker name checks passed")
