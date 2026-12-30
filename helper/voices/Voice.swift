import Foundation

/// A stretch in which one voice is heard, in milliseconds of the recording.
struct Turn: Equatable {
    var a: Int
    var b: Int
    var v: Int
}

/// Someone a print was kept for in an earlier meeting. One person may have several prints.
struct Known: Decodable {
    let id: String
    let print: [Float]
}

/// What is decided about voices once the models have run.
enum Voice {
    /// How alike two prints must be. In 32 recordings of 16 people in the AMI corpus, one person in two meetings
    /// got 0.74 and up, and two people 0.60 at most (99% of them under 0.44). Those meetings shared a room, so
    /// this leaves some way down for another microphone, and stops where a wrong name would begin.
    static let close: Float = 0.6
    /// How much closer than the next person a match has to be, for two people who sound alike.
    static let clear: Float = 0.1

    static func normalized(_ print: [Float]) -> [Float] {
        let length = print.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? print.map { $0 / length } : []
    }

    /// The cosine of two prints that are both of length 1, or -1 when they cannot be compared.
    static func likeness(_ one: [Float], _ other: [Float]) -> Float {
        guard one.count == other.count, !one.isEmpty else { return -1 }
        return zip(one, other).reduce(Float(0)) { $0 + $1.0 * $1.1 }
    }

    /// The known person each print belongs to, or "". The closest pair is matched first, and nobody twice.
    static func match(_ prints: [[Float]], with known: [Known]) -> [String] {
        let people = known.map { (id: $0.id, print: normalized($0.print)) }
        var pairs: [(voice: Int, id: String, likeness: Float)] = []
        for (voice, print) in prints.enumerated() {
            var best: [String: Float] = [:]
            for person in people { best[person.id] = max(best[person.id] ?? -1, likeness(print, person.print)) }
            let ranked = best.sorted { $0.value > $1.value }
            guard let first = ranked.first, first.value >= close else { continue }
            if ranked.count > 1, first.value - ranked[1].value < clear { continue }
            pairs.append((voice, first.key, first.value))
        }
        var names = [String](repeating: "", count: prints.count)
        for pair in pairs.sorted(by: { $0.likeness > $1.likeness }) where !names.contains(pair.id) { names[pair.voice] = pair.id }
        return names
    }

    /// Turns in order, each voice's own joined across pauses shorter than `gap`, with the voices numbered as they
    /// first appear. `order` says which old number each new one had.
    static func tidy(_ turns: [Turn], gap: Int = 300) -> (turns: [Turn], order: [Int]) {
        let inOrder = { (one: Turn, other: Turn) in (one.a, one.b, one.v) < (other.a, other.b, other.v) }
        var order: [Int] = [], joined: [Turn] = [], last: [Int: Int] = [:]
        for var turn in turns.sorted(by: inOrder) where turn.b > turn.a {
            if let v = order.firstIndex(of: turn.v) { turn.v = v } else { order.append(turn.v); turn.v = order.count - 1 }
            if let index = last[turn.v], turn.a - joined[index].b < gap {
                joined[index].b = max(joined[index].b, turn.b)
            } else {
                last[turn.v] = joined.count
                joined.append(turn)
            }
        }
        return (joined.sorted(by: inOrder), order)
    }

    /// Turns in which hardly anybody else speaks, so that what is heard there is one voice.
    static func clear(_ turns: [Turn]) -> [Int] {
        turns.indices.filter { index in
            let turn = turns[index]
            let others = tidy(turns.compactMap { other in
                guard other.v != turn.v, other.a < turn.b, other.b > turn.a else { return nil }
                return Turn(a: max(other.a, turn.a), b: min(other.b, turn.b), v: 0)
            }, gap: 0).turns
            return others.reduce(0) { $0 + $1.b - $1.a } * 5 <= turn.b - turn.a
        }
    }

    /// Where to listen again within a turn: a second and a half around every half second, or all of a short turn.
    static func looks(at turn: Turn) -> [Range<Int>] {
        if turn.b - turn.a < 1_000 { return [turn.a..<turn.b] }
        return stride(from: turn.a + step / 2, to: turn.b, by: step).map { max(turn.a, $0 - 750)..<min(turn.b, $0 + 750) }
    }
    private static let step = 500

    /// Who speaks at each look, given how alike each is to every voice. Changing voice has a price, so one odd
    /// syllable does not split a turn, and so has leaving the voice the turn was given, which knew more context.
    static func path(_ looks: [[Float]], was: Int) -> [Int] {
        let change: Float = 0.3, leave: Float = 0.1
        guard var best = looks.first else { return [] }
        best[was] += leave
        var back: [[Int]] = []
        for look in looks.dropFirst() {
            let top = best.indices.max { best[$0] < best[$1] }!
            back.append(best.indices.map { best[$0] >= best[top] - change ? $0 : top })
            best = best.indices.map { max(best[$0], best[top] - change) + look[$0] + ($0 == was ? leave : 0) }
        }
        var path = [best.indices.max { best[$0] < best[$1] }!]
        for step in back.reversed() { path.append(step[path.last!]) }
        return path.reversed()
    }

    /// A turn cut where its path changes voice.
    static func cut(_ turn: Turn, along path: [Int]) -> [Turn] {
        var pieces: [Turn] = []
        for (index, voice) in path.enumerated() {
            let a = turn.a + index * step, b = index == path.count - 1 ? turn.b : a + step
            if pieces.last?.v == voice { pieces[pieces.count - 1].b = b } else { pieces.append(Turn(a: a, b: b, v: voice)) }
        }
        return pieces
    }

    /// The parts of `0..<end` that lie at least `margin` away from every turn, when they last at least `shortest`.
    static func quiet(between turns: [Turn], until end: Int, margin: Int, shortest: Int) -> [Range<Int>] {
        var free: [Range<Int>] = [], from = 0
        for turn in turns.sorted(by: { $0.a < $1.a }) + [Turn(a: end + margin, b: end + margin, v: 0)] {
            if turn.a - margin - from >= shortest { free.append(from..<turn.a - margin) }
            from = max(from, turn.b + margin)
        }
        return free
    }
}
