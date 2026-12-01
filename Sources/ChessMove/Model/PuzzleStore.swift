import Foundation
import ChessCore

struct Puzzle: Identifiable, Hashable {
    let id: String
    let fen: String
    let moves: [Move] // moves[0] is the opponent's set-up move, then alternating solver/opponent
    let rating: Int
    let themes: [String]

    var lichessURL: URL { URL(string: "https://lichess.org/training/\(id)")! }

    /// Tags that describe the puzzle's length or source rather than an idea.
    private static let metaThemes: Set = ["short", "long", "veryLong", "oneMove", "master", "masterVsMaster", "superGM",
                                          "advantage", "crushing", "equality"]
    private static let phaseThemes: Set = ["opening", "middlegame", "endgame"]

    /// The tactical or endgame ideas in the puzzle (e.g. "fork", "mateIn2"); used for weakness tracking.
    var skillThemes: [String] {
        themes.filter { !Self.metaThemes.contains($0) && !Self.phaseThemes.contains($0) && $0 != "mate" }
    }

    /// Readable theme names (e.g. "mateIn2" -> "Mate in 2").
    var themeLabels: [String] { themes.filter { !Self.metaThemes.contains($0) }.map(Self.label) }

    /// Readable names of the ideas in the puzzle.
    var patternLabels: [String] { skillThemes.map(Self.label) }

    static func label(_ t: String) -> String {
        if t.hasPrefix("mateIn"), let n = Int(t.dropFirst(6)) { return "Mate in \(n)" }
        var out = ""
        for ch in t {
            if ch.isUppercase { out += " " + ch.lowercased() } else { out.append(ch) }
        }
        return out.prefix(1).uppercased() + out.dropFirst()
    }
}

/// Bundled puzzles (subset of the CC0 Lichess puzzle database), grouped by rating.
final class PuzzleStore {
    private(set) var puzzles: [Puzzle] = []
    private var byID: [String: Puzzle] = [:]

    init(puzzles: [Puzzle]) {
        self.puzzles = puzzles
        byID = Dictionary(puzzles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    init() {
        guard let url = Self.dataURL(), let text = try? String(contentsOf: url, encoding: .utf8) else {
            NSLog("ChessMove: puzzles.csv not found")
            return
        }
        puzzles = text.split(separator: "\n").compactMap { line in
            let c = line.split(separator: ",", omittingEmptySubsequences: false)
            guard c.count >= 4, let rating = Int(c[3]) else { return nil }
            let moves = c[2].split(separator: " ").compactMap { Move(uci: String($0)) }
            guard moves.count >= 2 else { return nil }
            return Puzzle(id: String(c[0]), fen: String(c[1]), moves: moves, rating: rating,
                          themes: c.count > 4 ? c[4].split(separator: " ").map(String.init) : [])
        }
        byID = Dictionary(puzzles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private static func dataURL() -> URL? {
        if let u = Bundle.main.url(forResource: "puzzles", withExtension: "csv") { return u }
        // Development fallback (swift run): <repo>/Resources/puzzles.csv
        let dev = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/puzzles.csv")
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }

    func count(in range: ClosedRange<Int>) -> Int { puzzles.lazy.filter { range.contains($0.rating) }.count }

    func puzzle(id: String) -> Puzzle? { byID[id] }

    /// The next puzzle to serve.
    ///
    /// 1. A missed puzzle whose review is due (when `reviews` is on), oldest first.
    /// 2. Otherwise an unseen puzzle near `rating` (adaptive) or inside `levelRange`,
    ///    leaning towards the themes the user misses most when `weakThemes` is on.
    func next(history: History, levelRange: ClosedRange<Int>, rating: Int?, reviews: Bool, weakThemes: Bool,
              excluding current: String? = nil, now: Date = Date()) -> (puzzle: Puzzle, isReview: Bool)? {
        if reviews {
            for id in history.dueReviews(now: now) where id != current {
                if let p = byID[id] { return (p, true) }
            }
        }

        var pool: [Puzzle] = []
        if let rating {
            var spread = 100
            while pool.isEmpty && spread <= 800 {
                let near = (rating - spread)...(rating + spread)
                pool = puzzles.filter { near.contains($0.rating) && !history.seen.contains($0.id) }
                spread *= 2
            }
            if pool.isEmpty { pool = puzzles.filter { abs($0.rating - rating) <= 200 && $0.id != current } }
        } else {
            let inLevel = puzzles.filter { levelRange.contains($0.rating) && $0.id != current }
            pool = inLevel.filter { !history.seen.contains($0.id) }
            if pool.isEmpty { pool = inLevel }
        }
        if pool.isEmpty { pool = puzzles.filter { $0.id != current } }
        guard !pool.isEmpty else { return puzzles.first.map { ($0, false) } }

        guard weakThemes, !history.themes.isEmpty else { return (pool.randomElement()!, false) }
        // Weighted draw from a random sample: a puzzle counts for more the worse the user does on its themes.
        let sample = (0..<min(24, pool.count)).map { _ in pool.randomElement()! }
        let weights = sample.map { Self.weight($0, history: history) }
        var roll = Double.random(in: 0..<weights.reduce(0, +))
        for (p, w) in zip(sample, weights) {
            roll -= w
            if roll < 0 { return (p, false) }
        }
        return (sample[sample.count - 1], false)
    }

    /// 1.0 for themes with no history, up to ~3 for themes that are nearly always missed, down to ~0.3 for mastered ones.
    static func weight(_ p: Puzzle, history: History) -> Double {
        let miss = p.skillThemes.map { history.themes[$0]?.missRate ?? 0.5 }.max() ?? 0.5
        return 0.25 + 3 * miss * miss
    }
}
