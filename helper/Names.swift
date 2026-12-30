import AppKit
import ApplicationServices

/// What a call shows about its people at one moment. `talking` never includes the user.
struct Sighting: Equatable {
    var people: [String] = []
    var talking: [String] = []
    var me: String?
}

/// Turns sightings into events: who is on the call, and who talked from when to when.
struct NameTracker {
    private var people: [String] = []
    private var open: [String: (from: Int, seen: Int)] = [:]
    /// Long turns are reported in pieces, so the live transcript can be named as it goes.
    private static let piece = 1_000
    /// Call apps drop the marker for a moment between words.
    private static let patience = 700

    mutating func take(_ sighting: Sighting, at now: Int, emit: (String, [String: Any]) -> Void) {
        let others = sighting.people.filter { $0 != sighting.me }
        let fresh = others.filter { !people.contains($0) }
        if !fresh.isEmpty {
            people += fresh
            emit("people", ["names": people])
        }
        for name in sighting.talking where name != sighting.me {
            open[name] = (open[name]?.from ?? now, now)
        }
        for (name, turn) in open.sorted(by: { $0.key < $1.key }) {
            let ended = now - turn.seen > NameTracker.patience
            guard ended || turn.seen - turn.from >= NameTracker.piece else { continue }
            if turn.seen > turn.from { emit("talk", ["name": name, "a": turn.from, "b": turn.seen]) }
            open[name] = ended ? nil : (turn.seen, turn.seen)
        }
    }

    mutating func finish(emit: (String, [String: Any]) -> Void) {
        for (name, turn) in open.sorted(by: { $0.key < $1.key }) where turn.seen > turn.from {
            emit("talk", ["name": name, "a": turn.from, "b": turn.seen])
        }
        open = [:]
    }
}

/// How Zoom describes people to screen readers, in English.
enum ZoomLabels {
    private static let audio: Set<String> = [
        "computer audio unmuted", "computer audio muted", "telephone unmuted", "telephone muted",
        "phone audio unmuted", "phone audio muted", "audio unmuted", "audio muted", "no audio connected",
    ]
    private static let tags: Set<String> = ["host", "co-host", "cohost", "me", "guest", "external", "participant"]

    struct Tile: Equatable {
        var name: String
        var isMe = false
        var muted = false
        var talking = false
    }

    /// `Ana Ruiz (Host), Computer audio unmuted, Video off, Active speaker`
    static func tile(_ text: String) -> Tile? {
        let fields = text.components(separatedBy: ", ")
        guard let state = fields.firstIndex(where: { audio.contains($0.lowercased()) }), state > 0 else { return nil }
        let (name, found) = untag(fields[..<state].joined(separator: ", "))
        guard !name.isEmpty else { return nil }
        let sound = fields[state].lowercased()
        return Tile(
            name: name, isMe: found.contains("me"), muted: !sound.hasSuffix("unmuted"),
            talking: fields[state...].contains { $0.lowercased() == "active speaker" }
        )
    }

    /// `Talking: Ana Ruiz`, shown while someone shares their screen.
    static func talking(_ text: String) -> String? {
        guard text.hasPrefix("Talking:") else { return nil }
        let name = untag(String(text.dropFirst("Talking:".count))).name
        return name.isEmpty || name.count > 80 ? nil : name
    }

    /// Splits Zoom's own trailing tags off a name. Brackets people put in their names stay.
    static func untag(_ raw: String) -> (name: String, tags: [String]) {
        var name = raw.trimmingCharacters(in: .whitespaces)
        var found: [String] = []
        while name.hasSuffix(")"), let bracket = name.lastIndex(of: "(") {
            let words = name[name.index(after: bracket)..<name.index(before: name.endIndex)]
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard !words.isEmpty, words.allSatisfy(tags.contains) else { break }
            found += words
            name = name[..<bracket].trimmingCharacters(in: .whitespaces)
        }
        return (name, found)
    }

    /// Who is talking, from the strongest sign to the weakest: Zoom says so; one tile fills the window in
    /// Speaker view; only one other person is unmuted.
    static func sighting(tiles: [(tile: Tile, area: Double)], labels: [String], speakerView: Bool, myName: String) -> Sighting {
        var people: [String] = []
        for entry in tiles where !people.contains(entry.tile.name) { people.append(entry.tile.name) }
        for name in labels where !people.contains(name) { people.append(name) }
        let me = tiles.first { $0.tile.isMe }?.tile.name ?? people.first { $0.caseInsensitiveCompare(myName) == .orderedSame }
        var talking = tiles.filter(\.tile.talking).map(\.tile.name) + labels
        if talking.isEmpty, speakerView, let big = tiles.max(by: { $0.area < $1.area }), !big.tile.muted,
           tiles.allSatisfy({ $0.tile.name == big.tile.name || $0.area * 4 <= big.area }) {
            talking = [big.tile.name]
        }
        if talking.isEmpty {
            let unmuted = Set(tiles.filter { !$0.tile.muted && $0.tile.name != me }.map(\.tile.name))
            if unmuted.count == 1 { talking = Array(unmuted) }
        }
        var unique: [String] = []
        for name in talking where name != me && !unique.contains(name) { unique.append(name) }
        return Sighting(people: people, talking: unique, me: me)
    }
}

/// Reads the Zoom app's meeting window through macOS Accessibility: names, mute state and the active speaker.
/// Nothing is captured from the screen, and chat and text fields are never read.
final class ZoomWindow {
    private var detailed: [AXUIElement] = []
    private static let keys = [
        kAXRoleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXChildrenAttribute, kAXSizeAttribute,
    ] as CFArray

    /// Zoom is all Minutes needs, and from macOS 27.3 the user can allow just that.
    static var allowed: Bool {
        if #available(macOS 27.3, *) {
            return AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionTargetBundleIdentifier as String: "us.zoom.xos"] as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    func look() -> Sighting? {
        let windows = meetingWindows()
        guard !windows.isEmpty else { return nil }
        var tiles: [(tile: ZoomLabels.Tile, area: Double)] = []
        var labels: [String] = []
        var speakerView = false
        var budget = 2_500
        let deadline = Date().addingTimeInterval(1)

        func visit(_ element: AXUIElement, _ depth: Int) {
            budget -= 1
            guard budget > 0, depth < 14, Date() < deadline else { return }
            var raw: CFArray?
            AXUIElementCopyMultipleAttributeValues(element, ZoomWindow.keys, AXCopyMultipleAttributeOptions(rawValue: 0), &raw)
            guard let values = raw as? [AnyObject], values.count == 6 else { return }
            let role = values[0] as? String ?? ""
            if role == kAXTextFieldRole || role == kAXTextAreaRole { return }
            let description = values[1] as? String ?? ""
            if role == kAXTabGroupRole, let tile = ZoomLabels.tile(description) {
                var size = CGSize.zero
                if CFGetTypeID(values[5]) == AXValueGetTypeID() { AXValueGetValue(values[5] as! AXValue, .cgSize, &size) }
                tiles.append((tile, size.width * size.height))
                return
            }
            if role == kAXButtonRole, description.hasPrefix("View options, Speaker") { speakerView = true }
            for text in [description, values[2] as? String, values[3] as? String] {
                if let text, let name = ZoomLabels.talking(text), !labels.contains(name) { labels.append(name) }
            }
            for child in values[4] as? [AXUIElement] ?? [] { visit(child, depth + 1) }
        }
        for window in windows {
            askForDetail(window)
            visit(window, 0)
        }
        return ZoomLabels.sighting(tiles: tiles, labels: labels, speakerView: speakerView, myName: NSFullUserName())
    }

    /// Zoom only names the active speaker on a window a screen reader has asked for detail.
    private func askForDetail(_ window: AXUIElement) {
        guard !detailed.contains(where: { CFEqual($0, window) }) else { return }
        AXUIElementSetAttributeValue(window, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        detailed.append(window)
    }

    /// Puts Zoom back as it was.
    func restore() {
        for window in detailed { AXUIElementSetAttributeValue(window, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        detailed = []
    }

    private func meetingWindows() -> [AXUIElement] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "us.zoom.xos").first else { return [] }
        let zoom = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(zoom, 0.5)
        let windows = attribute(zoom, kAXWindowsAttribute) as? [AXUIElement] ?? []
        return windows.filter {
            let title = attribute($0, kAXTitleAttribute) as? String ?? ""
            let id = attribute($0, kAXIdentifierAttribute) as? String ?? ""
            return id.hasPrefix("zm.meeting") || title.hasPrefix("Zoom Meeting") || title.hasPrefix("Zoom Webinar") || title == "zoom floating video window"
        }
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}

/// What a call page in Chrome reports, from the extension or from the guest's own window.
struct PageReport: Codable {
    var stage = ""
    var people: [String] = []
    var talking: [String] = []
    var me: String?
    var reason: String?
    /// Wall clock in milliseconds, added by whoever received it.
    var at: Double?

    var sighting: Sighting {
        let me = me ?? people.first { $0.caseInsensitiveCompare(NSFullUserName()) == .orderedSame }
        return Sighting(people: people, talking: talking.filter { $0 != me }, me: me)
    }
}

/// Follows the file the Chrome extension's reports are written to.
final class PageFile {
    static var url: URL { home().appendingPathComponent("names.jsonl") }
    private var offset: UInt64 = 0
    private var latest: PageReport?

    func look() -> Sighting? {
        if let file = try? FileHandle(forReadingFrom: PageFile.url) {
            defer { try? file.close() }
            let size = (try? file.seekToEnd()) ?? 0
            if size < offset { offset = 0 }
            try? file.seek(toOffset: offset)
            if let data = try? file.readToEnd(), let end = data.lastIndex(of: 0x0A) {
                offset += UInt64(data.distance(from: data.startIndex, to: end) + 1)
                if let line = data[..<end].split(separator: 0x0A).last { latest = try? JSONDecoder().decode(PageReport.self, from: Data(line)) }
            }
        }
        guard let latest, latest.stage == "in", let at = latest.at, Date().timeIntervalSince1970 * 1_000 - at < 3_000 else { return nil }
        return latest.sighting
    }
}

/// Where Minutes keeps its files; the same place `home()` in `src/store.blood` returns.
func home() -> URL {
    if let dir = ProcessInfo.processInfo.environment["MINUTES_HOME"] { return URL(fileURLWithPath: dir) }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Minutes")
}
