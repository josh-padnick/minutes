import CoreAudio
import Foundation

/// A separate Chrome window that attends a meeting as a named guest. It has its own profile, so it is signed in
/// to nothing, and its microphone and camera are refused. The person at the keyboard presses Join; this fills in
/// the name, watches who is talking, and leaves when asked.
final class Guest: @unchecked Sendable {
    private let process = Process()
    private let profile: URL
    private let lock = NSLock()
    private var latest = PageReport()
    private var page: DevTools?
    private var browser: DevTools?

    static var chrome: URL? {
        ["/Applications/Google Chrome.app", NSHomeDirectory() + "/Applications/Google Chrome.app"]
            .map { URL(fileURLWithPath: $0).appendingPathComponent("Contents/MacOS/Google Chrome") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    init(profile: URL) { self.profile = profile }

    var report: PageReport { lock.withLock { latest } }
    var isOpen: Bool { process.isRunning }
    var pid: pid_t { process.processIdentifier }

    func open(_ url: URL, name: String, script: URL) async throws {
        guard let chrome = Guest.chrome else { throw problem("Joining as a guest needs Google Chrome in your Applications folder.") }
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let portFile = profile.appendingPathComponent("DevToolsActivePort")
        try? FileManager.default.removeItem(at: portFile)
        process.executableURL = chrome
        process.arguments = [
            "--user-data-dir=\(profile.path)", "--remote-debugging-port=0", "--no-first-run", "--no-default-browser-check",
            // The window is usually behind others, and a call page that thinks it is hidden stops updating.
            "--disable-backgrounding-occluded-windows", "--disable-renderer-backgrounding", "--disable-background-timer-throttling",
            "--window-size=1100,760", "about:blank",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()

        var port: String?, browserPath: String?
        for _ in 0..<100 where port == nil {
            try await Task.sleep(for: .milliseconds(100))
            let lines = (try? String(contentsOf: portFile, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
            if lines.count >= 2 { (port, browserPath) = (lines[0], lines[1]) }
        }
        guard let port, let browserPath else { throw problem("The guest's Chrome window did not start.") }
        let browser = DevTools(URL(string: "ws://127.0.0.1:\(port)\(browserPath)")!)
        self.browser = browser
        for device in ["microphone", "camera"] {
            try await browser.call("Browser.setPermission", ["permission": ["name": device], "setting": "denied"])
        }
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/json")!)
        let targets = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        guard let target = targets.first(where: { $0["type"] as? String == "page" })?["webSocketDebuggerUrl"] as? String,
              let address = URL(string: target) else { throw problem("The guest's Chrome window did not open a page.") }
        let page = DevTools(address) { [weak self] method, params in
            guard method == "Runtime.bindingCalled", let text = params["payload"] as? String,
                  let report = try? JSONDecoder().decode(PageReport.self, from: Data(text.utf8)), let self else { return }
            self.lock.withLock { self.latest = report }
        }
        self.page = page
        let quoted = String(decoding: try JSONEncoder().encode(name), as: UTF8.self)
        let source = "window.__minutesGuest = \(quoted);\n" + (try String(contentsOf: script, encoding: .utf8))
        try await page.call("Runtime.enable")
        try await page.call("Page.enable")
        try await page.call("Runtime.addBinding", ["name": "__minutesReport"])
        try await page.call("Page.addScriptToEvaluateOnNewDocument", ["source": source])
        try await page.call("Page.navigate", ["url": url.absoluteString])
    }

    func leave() async {
        guard process.isRunning else { return }
        try? await browser?.call("Browser.close")
        for _ in 0..<30 where process.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
        if process.isRunning { process.terminate() }
    }

    /// The Core Audio objects for the guest's Chrome, which plays sound from a child process.
    func audioObjects() -> [AudioObjectID] {
        let family = descendants(of: process.processIdentifier)
        return processObjects().filter { family.contains(processID($0)) }
    }
}

private func descendants(of root: pid_t) -> Set<pid_t> {
    var found: Set<pid_t> = [root]
    var queue = [root]
    while let parent = queue.popLast() {
        var children = [pid_t](repeating: 0, count: 256)
        let count = proc_listchildpids(parent, &children, Int32(children.count * MemoryLayout<pid_t>.size))
        for child in children.prefix(Int(max(0, count))) where child > 0 && found.insert(child).inserted { queue.append(child) }
    }
    return found
}

/// The few parts of Chrome's DevTools protocol the guest needs.
final class DevTools: @unchecked Sendable {
    private let socket: URLSessionWebSocketTask
    private let lock = NSLock()
    private var next = 0
    private var waiting: [Int: CheckedContinuation<Void, Error>] = [:]
    private let onEvent: @Sendable (String, [String: Any]) -> Void

    init(_ url: URL, onEvent: @escaping @Sendable (String, [String: Any]) -> Void = { _, _ in }) {
        self.onEvent = onEvent
        socket = URLSession.shared.webSocketTask(with: url)
        socket.maximumMessageSize = 16 << 20
        socket.resume()
        listen()
    }

    private func listen() {
        socket.receive { [weak self] result in
            guard let self else { return }
            guard case .success(let message) = result else {
                let stranded = self.lock.withLock { defer { self.waiting = [:] }; return self.waiting }
                for reply in stranded.values { reply.resume(throwing: problem("The guest's window closed.")) }
                return
            }
            let data = switch message { case .string(let text): Data(text.utf8); case .data(let data): data; @unknown default: Data() }
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let id = object["id"] as? Int {
                    let reply = self.lock.withLock { self.waiting.removeValue(forKey: id) }
                    if let error = object["error"] as? [String: Any] {
                        reply?.resume(throwing: problem(error["message"] as? String ?? "Chrome refused a request."))
                    } else { reply?.resume() }
                } else if let method = object["method"] as? String {
                    self.onEvent(method, object["params"] as? [String: Any] ?? [:])
                }
            }
            self.listen()
        }
    }

    func call(_ method: String, _ params: [String: Any] = [:]) async throws {
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            let id = lock.withLock { next += 1; waiting[next] = reply; return next }
            let data = try! JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
            socket.send(.string(String(decoding: data, as: UTF8.self))) { [weak self] error in
                guard let error, let self else { return }
                self.lock.withLock { self.waiting.removeValue(forKey: id) }?.resume(throwing: error)
            }
        }
    }
}
