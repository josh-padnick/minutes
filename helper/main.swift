import ApplicationServices
import AVFoundation
import Foundation
import FoundationModels
import Speech

/// Native services for Minutes that Apple only offers to Swift: capture, on-device speech and the on-device
/// language model. All product logic lives in the Blood app; see `src/`.
let options = Options(CommandLine.arguments)

func model() -> SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }

/// A file from the app's resources, or from the source folder when run outside the app.
func resource(_ name: String) -> URL {
    let program = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent()
    let bundled = program.deletingLastPathComponent().appendingPathComponent("Resources/\(name)")
    if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
    return program.deletingLastPathComponent().appendingPathComponent("resources/\(name)")
}

if options.command.hasPrefix("chrome-extension://") { serveExtension() }

do {
    switch options.command {
    case "probe":
        let ready: Bool = if case .available = model().availability { true } else { false }
        json([
            "speech": SpeechTranscriber.isAvailable,
            "model": ready,
            "context": ready ? model().contextSize : 0,
            "locale": Locale.current.identifier(.bcp47),
        ])

    case "record":
        let dir = URL(fileURLWithPath: options.require("dir"))
        let events = try Events(path: dir.appendingPathComponent("events.jsonl").path)
        do {
            let recorder = try Recorder(dir: dir, events: events, video: options["video"] == "1", inPerson: options["in-person"] == "1")
            let vocabulary = (options["vocabulary"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            try await recorder.prepare(locale: options["locale"] ?? "en-US", vocabulary: vocabulary.filter { !$0.isEmpty })
            if options["me"] != nil || options["them"] != nil {
                try await recorder.recordFiles(
                    me: options["me"].map { URL(fileURLWithPath: $0) }, them: options["them"].map { URL(fileURLWithPath: $0) },
                    speed: Double(options["speed"] ?? "") ?? 1
                )
            } else {
                let control = Control(path: dir.appendingPathComponent("control").path)
                if let guest = options["guest"], let url = URL(string: guest) {
                    try await recorder.recordGuest(
                        control: control, url: url, name: options["guest-name"] ?? "Notetaker", script: resource("extension/names.js")
                    )
                } else {
                    await recorder.recordLive(control: control)
                }
            }
            await recorder.finish()
        } catch {
            events.send("error", ["code": "record", "text": error.localizedDescription])
            events.send("end")
            exit(1)
        }

    case "names":
        // Whether each way of learning names is ready. Zoom's window is a permission; see below.
        refreshExtension()
        let seen = try? FileManager.default.attributesOfItem(atPath: PageFile.url.path)[.modificationDate] as? Date
        json(["extension": seen != nil, "chrome": Guest.chrome != nil, "cloud": ZoomCloud.saved() != nil, "me": NSFullUserName()])

    case "permissions":
        // What macOS allows, after showing its question for the one named by `--ask`.
        if let wanted = options["ask"].flatMap(Permission.init) { await wanted.ask() }
        var states: [String: String] = [:]
        for permission in Permission.allCases { states[permission.rawValue] = await permission.state().rawValue }
        json(states)

    case "about":
        json(Updates.about)

    case "updates":
        json(try await Updates.check(Updates.about["commit"] as? String ?? ""))

    case "relaunch":
        // Opens the app again once the copy that asked is gone.
        let waiting = whenParentExits {
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = ["-n", Bundle.main.bundlePath]
            try? open.run()
            exit(0)
        }
        Lifetime.keep([waiting])
        try await Task.sleep(for: .seconds(60))

    case "calendar":
        json(Agenda.upcoming(days: Int(options.require("days")) ?? 7))

    case "install-extension":
        print(try installExtension(from: resource("extension")).path)

    case "zoom-connect":
        let account = try JSONDecoder().decode(ZoomCloud.Account.self, from: FileHandle.standardInput.readDataToEndOfFile())
        _ = try await ZoomCloud(account: account).token()
        try ZoomCloud.save(account)

    case "zoom-disconnect":
        ZoomCloud.forget()

    case "zoom-sync":
        guard let account = ZoomCloud.saved() else { die("Zoom is not connected.") }
        let skip = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
        _ = try await ZoomCloud(account: account).sync(
            since: options.require("since"), skip: Set(skip), into: URL(fileURLWithPath: options.require("into"))
        )

    case "finalize":
        json(["ms": milliseconds(try encode(dir: URL(fileURLWithPath: options.require("dir"))))])

    case "voices", "voices-ready", "voices-get":
        // A program of its own does this: linking the code for its models here would slow every start of the helper.
        let program = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("minutes-voices").path
        var arguments: [UnsafeMutablePointer<CChar>?] = ([program] + CommandLine.arguments.dropFirst()).map { strdup($0) }
        arguments.append(nil)
        execv(program, arguments)
        die("The part of Minutes that tells voices apart is missing. Build Minutes again.")

    case "watch":
        watchCalls(events: try Events(path: options.require("events")))

    case "play":
        try await play(
            file: URL(fileURLWithPath: options.require("file")), control: Control(path: options.require("control")),
            events: try Events(path: options.require("events")), from: Int(options["at"] ?? "") ?? 0, rate: Float(options["rate"] ?? "") ?? 1,
            volume: Float(options["volume"] ?? "") ?? 1
        )

    case "clip":
        try await exportClip(
            file: URL(fileURLWithPath: options.require("file")), from: Int(options.require("from")) ?? 0,
            to: Int(options.require("to")) ?? 0, out: URL(fileURLWithPath: options.require("out"))
        )

    case "generate":
        let prompt = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        let system = try String(contentsOfFile: options.require("system"), encoding: .utf8)
        let session = LanguageModelSession(model: model(), instructions: system)
        let answer = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.3))
        print(answer.content)

    default:
        die("usage: minutes-helper probe|record|finalize|voices|watch|play|clip|generate [--option value]...", code: 64)
    }
} catch {
    die(error.localizedDescription)
}
