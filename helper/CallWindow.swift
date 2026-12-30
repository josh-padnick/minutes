import CoreGraphics
import Foundation

/// A window that may be showing the call. Choosing one is kept free of system calls so it can be tested.
struct CallWindow: Equatable {
    var id: CGWindowID
    /// A name from `callApps`, or `guest`.
    var app: String
    var title: String
    var size: CGSize
    var layer = 0
    var onScreen = true

    /// The guest's Chrome shows nothing but its meeting, so any title will do.
    static let guest = "Guest"

    /// The largest window showing the call. The one being filmed stays when nothing better is on screen, because
    /// people take notes in another Space.
    static func choose(_ windows: [CallWindow], app: String, current: CGWindowID?) -> CallWindow? {
        let calls = windows.filter {
            $0.app == app && $0.layer == 0 && $0.size.width >= 300 && $0.size.height >= 200 && $0.showsCall
        }
        let rank = { (window: CallWindow) in (window.size.width * window.size.height, window.id == current ? 1 : 0) }
        return calls.filter(\.onScreen).max { rank($0) < rank($1) } ?? calls.first { $0.id == current }
    }

    /// Whether the title says the call is what the window shows. When unsure the answer is no: a gap in the video
    /// is better than a private chat or another browser tab in it.
    var showsCall: Bool {
        let words = title.lowercased()
        switch app {
        case CallWindow.guest, "FaceTime": return true
        case "Zoom":
            // Sharing also adds bars and a frame around what is shared, which show nothing of the call, and a picker
            // with a picture of every window the user has open.
            let trim = ["toolbar", "statusbar", "frame", "select", "want to share"].contains { words.contains($0) }
            return words.contains("zoom meeting") || words.contains("zoom webinar") || words.contains("share") && !trim
        case "Slack": return words.contains("huddle")
        case "Teams": return isTeamsCall
        default:
            // The page's title comes first, or after the name of a profile or of an installed web app.
            return title.contains(#/(^|\s[-\u{2013}\u{2014}]\s)(Meet [-\u{2013}] \S|Zoom (Meeting|Webinar))/#) || isTeamsCall
        }
    }

    /// `Weekly sync | Microsoft Teams`, unlike `(2) Chat | Ana Ruiz | Microsoft Teams`.
    private var isTeamsCall: Bool {
        let parts = title.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count > 1, parts.dropFirst().contains(where: { $0.hasPrefix("Microsoft Teams") }) else { return false }
        let section = parts[0].replacing(#/^\(\d+\+?\) /#, with: "").lowercased()
        return !["activity", "apps", "assignments", "calendar", "calls", "chat", "copilot", "files", "onedrive", "people", "settings", "teams"]
            .contains(section)
    }
}
