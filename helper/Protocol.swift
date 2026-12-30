import Foundation

/// The app and this helper talk through two append-only files: the helper writes one JSON object per
/// line to the events file and reads one command per line from the control file. Files rather than
/// pipes, so a crash on either side never loses what was already said.
final class Events: @unchecked Sendable {
    private let handle: FileHandle
    private let lock = NSLock()

    init(path: String) throws {
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        try handle.seekToEnd()
    }

    func send(_ type: String, _ fields: [String: Any] = [:]) {
        var object = fields
        object["t"] = type
        guard var line = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return }
        line.append(0x0A)
        lock.lock()
        defer { lock.unlock() }
        try? handle.write(contentsOf: line)
    }
}

/// Polls the control file and hands each complete new line to `onCommand` as whitespace-split words.
final class Control: @unchecked Sendable {
    private let path: String
    private var offset: UInt64 = 0
    private var partial = Data()
    private let queue = DispatchQueue(label: "minutes.control")
    private var timer: DispatchSourceTimer?

    init(path: String) { self.path = path }

    func start(onCommand: @escaping @Sendable ([String]) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(50))
        timer.setEventHandler { [self] in
            guard let file = FileHandle(forReadingAtPath: path) else { return }
            defer { try? file.close() }
            try? file.seek(toOffset: offset)
            guard let data = try? file.readToEnd(), !data.isEmpty else { return }
            offset += UInt64(data.count)
            partial.append(data)
            while let newline = partial.firstIndex(of: 0x0A) {
                let line = String(decoding: partial[partial.startIndex..<newline], as: UTF8.self)
                partial = Data(partial[partial.index(after: newline)...])
                let words = line.split(separator: " ").map(String.init)
                if !words.isEmpty { onCommand(words) }
            }
        }
        timer.resume()
        self.timer = timer
    }
}

/// `--name value` options, with the subcommand first.
struct Options {
    let command: String
    private var values: [String: String] = [:]

    init(_ arguments: [String]) {
        command = arguments.count > 1 ? arguments[1] : ""
        var index = 2
        while index < arguments.count {
            let name = arguments[index]
            if name.hasPrefix("--"), index + 1 < arguments.count {
                values[String(name.dropFirst(2))] = arguments[index + 1]
                index += 2
            } else {
                index += 1
            }
        }
    }

    subscript(name: String) -> String? { values[name] }

    func require(_ name: String) -> String {
        guard let value = values[name] else { die("missing --\(name)") }
        return value
    }
}

func die(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

/// Runs `action` once the app that started this helper is gone, so nothing records unattended.
func whenParentExits(_ action: @escaping @Sendable () -> Void) -> DispatchSourceTimer {
    let parent = options["parent"].flatMap { pid_t($0) }
    let timer = DispatchSource.makeTimerSource(queue: .global())
    timer.schedule(deadline: .now() + 1, repeating: 1)
    timer.setEventHandler {
        guard let parent, kill(parent, 0) != 0, errno == ESRCH else { return }
        timer.cancel()
        action()
    }
    timer.resume()
    return timer
}

func json(_ object: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    print(String(decoding: data, as: UTF8.self))
}

/// Where Minutes keeps its files; the same place `home()` in `src/store.blood` returns.
func home() -> URL {
    if let dir = ProcessInfo.processInfo.environment["MINUTES_HOME"] { return URL(fileURLWithPath: dir) }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Minutes")
}

func milliseconds(_ seconds: Double) -> Int { max(0, Int((seconds * 1_000).rounded())) }

func problem(_ text: String) -> NSError {
    NSError(domain: "Minutes", code: 10, userInfo: [NSLocalizedDescriptionKey: text])
}

/// Keeps dispatch sources alive for the rest of the process.
enum Lifetime {
    nonisolated(unsafe) private static var kept: [Any] = []
    static func keep(_ items: [Any]) { kept.append(contentsOf: items) }
}
