import Foundation
import Security

/// Fetches the user's own Zoom cloud recordings through a private Server-to-Server OAuth app they create.
struct ZoomCloud {
    struct Account: Codable { var account: String; var client: String; var secret: String }

    struct Recording: Codable {
        var id: String
        var topic: String
        var start: Double
        var ms: Int
    }

    private let account: Account
    private let api: String
    private let auth: String

    init(account: Account) {
        self.account = account
        let environment = ProcessInfo.processInfo.environment
        api = environment["MINUTES_ZOOM_API"] ?? "https://api.zoom.us/v2"
        auth = environment["MINUTES_ZOOM_AUTH"] ?? "https://zoom.us/oauth/token"
    }

    // MARK: Keychain

    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Minutes Zoom account", kSecAttrAccount as String: "zoom",
    ]

    static func save(_ account: Account) throws {
        forget()
        var item = item
        item[kSecValueData as String] = try JSONEncoder().encode(account)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw problem("Could not save the Zoom details in your keychain (error \(status)).") }
    }

    static func saved() -> Account? {
        var query = item
        query[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }

    static func forget() { SecItemDelete(item as CFDictionary) }

    // MARK: Requests

    func token() async throws -> String {
        var request = URLRequest(url: URL(string: auth)!)
        request.httpMethod = "POST"
        request.setValue("Basic " + Data("\(account.client):\(account.secret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "grant_type", value: "account_credentials"), URLQueryItem(name: "account_id", value: account.account)]
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let token = (try object(data))["access_token"] as? String else {
            throw problem("Zoom did not accept those details. Check the account ID, client ID and secret, and that the app is activated.")
        }
        return token
    }

    private func object(_ data: Data) throws -> [String: Any] { try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:] }

    private func get(_ path: String, _ query: [URLQueryItem], token: String) async throws -> [String: Any] {
        var url = URLComponents(string: api + path)!
        url.queryItems = query
        var request = URLRequest(url: url.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let detail = (try? object(data))?["message"] as? String ?? "error \(status)"
            throw problem("Zoom would not list your recordings: \(detail)")
        }
        return try object(data)
    }

    /// Downloads each finished recording since `day` that has a transcript and is not in `skip`, one folder each.
    func sync(since day: String, skip: Set<String>, into dir: URL) async throws -> [Recording] {
        let token = try await token()
        var found: [Recording] = []
        for (from, to) in months(since: day) {
            var page = ""
            repeat {
                var query = [URLQueryItem(name: "from", value: from), URLQueryItem(name: "to", value: to), URLQueryItem(name: "page_size", value: "100")]
                if !page.isEmpty { query.append(URLQueryItem(name: "next_page_token", value: page)) }
                let reply = try await get("/users/me/recordings", query, token: token)
                for meeting in reply["meetings"] as? [[String: Any]] ?? [] {
                    guard let id = meeting["uuid"] as? String, !skip.contains(id), !found.contains(where: { $0.id == id }) else { continue }
                    if let recording = try await fetch(meeting, id: id, token: token, into: dir) { found.append(recording) }
                }
                page = reply["next_page_token"] as? String ?? ""
            } while !page.isEmpty
        }
        return found
    }

    private func fetch(_ meeting: [String: Any], id: String, token: String, into dir: URL) async throws -> Recording? {
        let files = (meeting["recording_files"] as? [[String: Any]] ?? []).filter { ($0["status"] as? String ?? "completed") == "completed" }
        // Zoom finishes the transcript some time after the recording. Until then there is nothing to add.
        guard let transcript = files.first(where: { $0["file_type"] as? String == "TRANSCRIPT" }) else { return nil }
        let stamp = transcript["recording_start"] as? String ?? meeting["start_time"] as? String ?? ""
        guard let start = ISO8601DateFormatter().date(from: stamp) else { return nil }
        let folder = dir.appendingPathComponent(Data(id.utf8).map { String(format: "%02x", $0) }.joined())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await download(transcript, token: token, to: folder.appendingPathComponent("transcript.vtt"))
        if let audio = files.first(where: { $0["file_type"] as? String == "M4A" }) {
            try await download(audio, token: token, to: folder.appendingPathComponent("audio.m4a"))
        }
        let end = (transcript["recording_end"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        let ms = end.map { milliseconds($0.timeIntervalSince(start)) } ?? (meeting["duration"] as? Int ?? 0) * 60_000
        let recording = Recording(id: id, topic: meeting["topic"] as? String ?? "Zoom meeting", start: start.timeIntervalSince1970 * 1_000, ms: ms)
        try JSONEncoder().encode(recording).write(to: folder.appendingPathComponent("recording.json"))
        return recording
    }

    private func download(_ file: [String: Any], token: String, to target: URL) async throws {
        guard let address = file["download_url"] as? String, let url = URL(string: address), url.scheme == "https" || api.hasPrefix("http://127.0.0.1") else {
            throw problem("Zoom gave no address for a recording.")
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (temporary, response) = try await URLSession.shared.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType != "text/html" else { throw problem("Zoom would not send a recording file.") }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temporary, to: target)
    }

    /// Zoom lists at most a month at a time.
    private func months(since day: String) -> [(String, String)] {
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd"
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        let last = Date().addingTimeInterval(86_400)
        var from = format.date(from: day) ?? Date()
        var spans: [(String, String)] = []
        while from < last {
            let to = min(from.addingTimeInterval(28 * 86_400), last)
            spans.append((format.string(from: from), format.string(from: to)))
            from = to
        }
        return spans
    }
}
