// Keeps the sample meeting's finished notes in the repo, so making the sample again needs no model.
//
//     swift notes.swift save meeting.json notes.json
//     swift notes.swift put notes.json meeting.json
//
// Voices differ a little between Macs, and with them every time in the notes. notes.json therefore also holds when each
// line began, and `put` moves each time along with the line it belongs to.
import Foundation

typealias Object = [String: Any]
func read(_ path: String) throws -> Object { try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! Object }
func write(_ object: Object, _ path: String, _ options: JSONSerialization.WritingOptions = []) throws {
    try JSONSerialization.data(withJSONObject: object, options: options.union([.sortedKeys, .withoutEscapingSlashes])).write(to: URL(fileURLWithPath: path))
}
func starts(_ meeting: Object) -> [Int] { (meeting["lines"] as! [Object]).map { $0["start"] as! Int } }

let arguments = CommandLine.arguments
guard arguments.count == 4 else { fatalError("usage: swift notes.swift save|put FROM TO") }
if arguments[1] == "save" {
    let meeting = try read(arguments[2])
    guard let notes = meeting["notes"], let by = meeting["written_by"] as? String, !by.isEmpty else { fatalError("This meeting has no notes yet.") }
    try write(["notes": notes, "written_by": by, "line_starts": starts(meeting).map(String.init).joined(separator: " ")], arguments[3], .prettyPrinted)
} else {
    let saved = try read(arguments[2])
    var meeting = try read(arguments[3])
    let old = (saved["line_starts"] as! String).split(separator: " ").map { Int($0)! }, new = starts(meeting)
    guard old.count == new.count else {
        print("The conversation changed since its notes were written. Run make.sh again with --write-notes.")
        exit(1)
    }
    /// Notes give times in whole seconds, so a line's own time can fall just before it begins.
    func moved(_ value: Any) -> Any {
        if let list = value as? [Any] { return list.map(moved) }
        guard var object = value as? Object else { return value }
        for (key, inner) in object { object[key] = moved(inner) }
        if let at = object["at"] as? Int, let line = old.lastIndex(where: { $0 < at + 1_000 }) {
            object["at"] = max(0, at / 1_000 + new[line] / 1_000 - old[line] / 1_000) * 1_000
        }
        return object
    }
    meeting["notes"] = moved(saved["notes"]!)
    meeting["written_by"] = saved["written_by"]
    try write(meeting, arguments[3])
}
