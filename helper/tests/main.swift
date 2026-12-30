// Checks the audio timeline without any devices or permissions. Run by scripts/test.sh.
import AVFoundation

let options = Options([])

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

// MARK: The window to film

do { // Titles that show a call, and ones that may show anything else.
    func shows(_ app: String, _ title: String) -> Bool { CallWindow(id: 1, app: app, title: title, size: .zero).showsCall }
    for title in [
        "Meet - abc-defg-hij", "Meet \u{2013} Weekly sync", "Meet - abc-defg-hij - Camera and microphone recording - Google Chrome",
        "Work \u{2014} Meet - abc-defg-hij", "Google Meet - Meet - abc-defg-hij", "Zoom Meeting", "Zoom Webinar - Google Chrome",
        "Weekly sync | Microsoft Teams", "(2) Weekly sync | Microsoft Teams - Google Chrome",
    ] { expect(shows("Chrome", title), "\(title) shows a call") }
    for title in [
        "", "Inbox", "Google Meet", "Meet the team - Acme", "How to record a Zoom Meeting", "Chat | Ana Ruiz | Microsoft Teams",
        "(2) Chat | Ana Ruiz | Microsoft Teams", "Calendar | Microsoft Teams", "Microsoft Teams", "Prices | Acme",
    ] { expect(!shows("Chrome", title), "\(title) does not show a call") }
    expect(shows("Zoom", "Zoom Meeting") && shows("Zoom", "Zoom Share Window"), "Zoom's call windows")
    for title in ["", "Zoom", "Zoom Workplace", "Settings", "zoom share toolbar window", "zoom share statusbar window", "Select a window or an application that you want to share"] {
        expect(!shows("Zoom", title), "\(title) is not Zoom's call window")
    }
    expect(shows("Slack", "Huddle: #general") && !shows("Slack", "general (Channel) - Acme - Slack"), "Slack shows calls in huddles")
    expect(shows("FaceTime", "FaceTime") && shows(CallWindow.guest, "about:blank"), "these only show calls")
}
do { // Which window is filmed.
    func window(_ id: CGWindowID, _ title: String, _ width: Double, _ height: Double, app: String = "Zoom", layer: Int = 0, onScreen: Bool = true) -> CallWindow {
        CallWindow(id: id, app: app, title: title, size: CGSize(width: width, height: height), layer: layer, onScreen: onScreen)
    }
    func chosen(_ windows: [CallWindow], app: String = "Zoom", current: CGWindowID? = nil) -> CGWindowID? {
        CallWindow.choose(windows, app: app, current: current)?.id
    }
    let home = window(1, "Zoom Workplace", 1_400, 900), call = window(2, "Zoom Meeting", 900, 600)
    let share = window(3, "Zoom Share Window", 1_200, 800), away = window(2, "Zoom Meeting", 900, 600, onScreen: false)
    expectEqual(chosen([home, call]), 2)
    expectEqual(chosen([home, call, share], current: 2), 3)
    expectEqual(chosen([home, call], current: 3), 2)
    expectEqual(chosen([home]), nil)
    expectEqual(chosen([]), nil)
    // The call in another Space is still the call, but not one that was never on screen.
    expectEqual(chosen([home, away], current: 2), 2)
    expectEqual(chosen([home, away]), nil)
    expectEqual(chosen([away, share], current: 2), 3)
    // Neither floating panels, slivers, nor other apps.
    expectEqual(chosen([window(4, "Zoom Meeting", 900, 600, layer: 3), window(5, "Zoom Meeting", 200, 120)]), nil)
    expectEqual(chosen([window(6, "Zoom Meeting", 900, 600, app: "Chrome")]), nil)
    // Two windows of one size do not take turns.
    let twin = window(7, "Zoom Meeting", 900, 600)
    expectEqual(chosen([call, twin], current: 2), 2)
    expectEqual(chosen([call, twin], current: 7), 7)
    // A browser in which the user went to another tab.
    expectEqual(chosen([window(8, "Inbox", 1_400, 900, app: "Chrome")], app: "Chrome", current: 8), nil)
}
print("helper: call window checks passed")

// MARK: Voices

do { // Known voices: only a close match, only a clear one, and nobody twice.
    func known(_ id: String, _ print: [Float]) -> Known { Known(id: id, print: print) }
    func unit(_ degrees: Float) -> [Float] { [cos(degrees * .pi / 180), sin(degrees * .pi / 180)] }
    expectEqual(Voice.normalized([3, 4]), [0.6, 0.8])
    expectEqual(Voice.normalized([0, 0]), [])
    expectEqual(Voice.match([unit(0), unit(90)], with: []), ["", ""])
    expectEqual(Voice.match([unit(5), unit(85)], with: [known("ana", unit(0)), known("ben", [0, 7])]), ["ana", "ben"])
    expectEqual(Voice.match([unit(75)], with: [known("ana", unit(0))]), [""])
    expectEqual(Voice.match([unit(20), unit(5)], with: [known("ana", unit(0))]), ["", "ana"])
    expectEqual(Voice.match([unit(10)], with: [known("ana", unit(0)), known("ben", unit(20))]), [""])
    // Two prints of one person do not compete with each other.
    expectEqual(Voice.match([unit(10)], with: [known("ana", unit(0)), known("ana", unit(20))]), ["ana"])
    // Prints from another model, or none at all, match nobody.
    expectEqual(Voice.match([unit(0), []], with: [known("ana", [1, 0, 0]), known("ben", [])]), ["", ""])
}
do { // Turns come out in order, joined across short pauses, and numbered as they first appear.
    let (turns, order) = Voice.tidy([Turn(a: 5_000, b: 6_000, v: 0), Turn(a: 0, b: 1_000, v: 2), Turn(a: 1_200, b: 2_000, v: 2), Turn(a: 900, b: 1_100, v: 0), Turn(a: 3_000, b: 3_000, v: 1)])
    expectEqual(turns, [Turn(a: 0, b: 2_000, v: 0), Turn(a: 900, b: 1_100, v: 1), Turn(a: 5_000, b: 6_000, v: 1)])
    expectEqual(order, [2, 0])
    expectEqual(Voice.tidy([]).turns, [])
}
do { // A quick reply inside someone's turn becomes its own turn; one odd look does not.
    let mine: [Float] = [0.8, 0.2], theirs: [Float] = [0.2, 0.8]
    expectEqual(Voice.path([mine, mine, theirs, theirs, mine], was: 0), [0, 0, 1, 1, 0])
    expectEqual(Voice.path([mine, mine, [0.4, 0.6], mine], was: 0), [0, 0, 0, 0])
    expectEqual(Voice.path([theirs], was: 0), [1])
    expectEqual(Voice.path([[0.5, 0.55]], was: 0), [0])
    let turn = Turn(a: 100, b: 2_300, v: 0), looks = Voice.looks(at: turn)
    expectEqual(looks.count, 4)
    expect(looks.allSatisfy { $0.lowerBound >= 100 && $0.upperBound <= 2_300 && !$0.isEmpty }, "looks stay inside their turn")
    expectEqual(Voice.cut(turn, along: [0, 0, 1, 0]), [Turn(a: 100, b: 1_100, v: 0), Turn(a: 1_100, b: 1_600, v: 1), Turn(a: 1_600, b: 2_300, v: 0)])
    expectEqual(Voice.looks(at: Turn(a: 0, b: 900, v: 0)), [0..<900])
}
do { // Turns someone else speaks over are left alone, and the user's voice is looked for where nobody else speaks.
    expectEqual(Voice.clear([Turn(a: 0, b: 1_000, v: 0), Turn(a: 900, b: 1_400, v: 1), Turn(a: 2_000, b: 3_000, v: 0)]), [0, 1, 2])
    expectEqual(Voice.clear([Turn(a: 0, b: 1_000, v: 0), Turn(a: 500, b: 3_000, v: 1)]), [1])
    expectEqual(Voice.quiet(between: [Turn(a: 2_000, b: 3_000, v: 0), Turn(a: 3_500, b: 4_000, v: 1)], until: 10_000, margin: 300, shortest: 1_000), [0..<1_700, 4_300..<10_000])
    expectEqual(Voice.quiet(between: [], until: 5_000, margin: 300, shortest: 1_000), [0..<5_000])
}
print("helper: voice checks passed")
