import Foundation

/// Chrome starts this program itself when the Minutes extension connects, and talks to it over stdin with
/// length-prefixed JSON. The manifest allows only our extension, and all it can do is report names.
func serveExtension() -> Never {
    try? FileManager.default.createDirectory(at: home(), withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: PageFile.url.path, contents: nil, attributes: [.posixPermissions: 0o600])
    guard let out = try? FileHandle(forWritingTo: PageFile.url) else { exit(1) }
    let input = FileHandle.standardInput
    while let head = try? input.read(upToCount: 4), head.count == 4 {
        let length = head.enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard length > 0, length < 1 << 20, let body = try? input.read(upToCount: length), body.count == length else { break }
        guard var report = try? JSONDecoder().decode(PageReport.self, from: body) else { continue }
        report.at = Date().timeIntervalSince1970 * 1_000
        guard var line = try? JSONEncoder().encode(report) else { continue }
        line.append(0x0A)
        // A long call would otherwise grow the file for hours; only the newest report matters.
        if (try? out.offset()) ?? 0 > 4 << 20 { try? out.truncate(atOffset: 0) }
        try? out.write(contentsOf: line)
    }
    exit(0)
}

let extensionID = "hepcmooglpikbfinajandgomfeocinma"

/// Puts the extension where Chrome can load it and tells Chrome which program it may talk to.
func installExtension(from source: URL) throws -> URL {
    let files = FileManager.default
    let target = home().appendingPathComponent("Chrome extension")
    try files.createDirectory(at: home(), withIntermediateDirectories: true)
    if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
    try files.copyItem(at: source, to: target)
    try allowExtension()
    return target
}

private let hostManifest = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Google/Chrome/NativeMessagingHosts/com.joshpadnick.minutes.json")

private func allowExtension() throws {
    try FileManager.default.createDirectory(at: hostManifest.deletingLastPathComponent(), withIntermediateDirectories: true)
    let manifest: [String: Any] = [
        "name": "com.joshpadnick.minutes", "description": "Speaker names for Minutes", "type": "stdio",
        "path": programPath(), "allowed_origins": ["chrome-extension://\(extensionID)/"],
    ]
    try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .withoutEscapingSlashes]).write(to: hostManifest)
}

/// Chrome finds this program by its full path, which changes when the app is moved.
func refreshExtension() {
    guard let data = try? Data(contentsOf: hostManifest), let old = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          old["path"] as? String != programPath() else { return }
    try? allowExtension()
}

private func programPath() -> String { Bundle.main.executableURL!.resolvingSymlinksInPath().path }
