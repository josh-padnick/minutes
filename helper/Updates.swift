import Foundation

/// Which Minutes this is. The build writes down the commit it was made from and where the source is.
enum Updates {
    static var about: [String: Any] {
        let info = { Bundle.main.object(forInfoDictionaryKey: $0) as? String ?? "" }
        return ["version": info("CFBundleShortVersionString"), "commit": info("MinutesCommit"), "source": info("MinutesSource")]
    }

    private struct Comparison: Decodable {
        struct Entry: Decodable { struct Commit: Decodable { let message: String }; let commit: Commit }
        let status: String
        let commits: [Entry]
    }

    /// Compares this build with the newest on GitHub, which learns nothing but the commit being asked about.
    static func check(_ commit: String) async throws -> [String: Any] {
        guard commit.count == 40, commit.allSatisfy(\.isHexDigit) else { return ["status": "apart", "changes": [String]()] }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/josh-padnick/minutes/compare/\(commit)...main")!, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Minutes", forHTTPHeaderField: "User-Agent")
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession(configuration: .ephemeral).data(for: request) } catch {
            throw problem("Could not reach GitHub. Check your connection.")
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 404: return ["status": "apart", "changes": [String]()]
        case 403, 429: throw problem("GitHub is not taking more questions right now. Try again in an hour.")
        default: throw problem("GitHub did not answer properly. Try again later.")
        }
        let found = try JSONDecoder().decode(Comparison.self, from: data)
        // From this build's side: main being "ahead" means there is something newer.
        let status = ["ahead": "behind", "identical": "current", "behind": "apart", "diverged": "apart"][found.status] ?? "apart"
        return ["status": status, "changes": found.commits.reversed().map { String($0.commit.message.prefix { $0 != "\n" }) }]
    }
}
