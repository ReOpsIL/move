import Foundation

/// How a puzzle attempt ended.
enum Outcome: String, Codable, Sendable {
    case clean   // solved with no wrong move and no hint
    case helped  // solved with a hint, but no wrong move
    case failed  // a wrong move was played, or the answer was shown
}

/// What we remember about one puzzle the user has attempted.
struct PuzzleRecord: Codable, Equatable {
    var attempts: Int
    var last: Outcome
    var date: Date
    /// When the puzzle should come back for review; nil when it isn't in the review queue.
    var due: Date?
    /// Index into `History.reviewDays` of the interval that produced `due`.
    var stage: Int
}

struct ThemeStat: Codable, Equatable {
    var clean = 0
    var total = 0

    /// Miss rate smoothed towards 50% so a theme seen once or twice doesn't dominate.
    var missRate: Double { Double(total - clean + 1) / Double(total + 2) }
    var accuracy: Double { total == 0 ? 0 : Double(clean) / Double(total) }
}

struct RatingChange: Equatable {
    let delta: Int
    let rating: Int
}

/// Everything the app remembers about the user's results. Pure value type so the rules are testable.
struct History: Codable, Equatable {
    var solved = 0
    var helped = 0
    var failed = 0
    var skipped = 0
    var streak = 0
    var bestStreak = 0
    /// The user's puzzle rating; nil until the first rated puzzle.
    var rating: Double?
    var rated = 0
    var seen: Set<String> = []
    var records: [String: PuzzleRecord] = [:]
    var themes: [String: ThemeStat] = [:]
    /// Puzzles completed per local day ("yyyy-MM-dd").
    var days: [String: Int] = [:]

    /// Days until a missed puzzle returns; each clean review moves it one step along.
    static let reviewDays = [1, 3, 7, 21]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        solved = try c.decodeIfPresent(Int.self, forKey: .solved) ?? 0
        helped = try c.decodeIfPresent(Int.self, forKey: .helped) ?? 0
        failed = try c.decodeIfPresent(Int.self, forKey: .failed) ?? 0
        skipped = try c.decodeIfPresent(Int.self, forKey: .skipped) ?? 0
        streak = try c.decodeIfPresent(Int.self, forKey: .streak) ?? 0
        bestStreak = try c.decodeIfPresent(Int.self, forKey: .bestStreak) ?? 0
        rating = try c.decodeIfPresent(Double.self, forKey: .rating)
        rated = try c.decodeIfPresent(Int.self, forKey: .rated) ?? 0
        seen = try c.decodeIfPresent(Set<String>.self, forKey: .seen) ?? []
        records = try c.decodeIfPresent([String: PuzzleRecord].self, forKey: .records) ?? [:]
        themes = try c.decodeIfPresent([String: ThemeStat].self, forKey: .themes) ?? [:]
        days = try c.decodeIfPresent([String: Int].self, forKey: .days) ?? [:]
    }

    // MARK: Recording

    /// Records a finished attempt: counters, theme accuracy, the review schedule, the day's tally and,
    /// on the first attempt at a puzzle only, the user's rating.
    @discardableResult
    mutating func record(id: String, puzzleRating: Int, themes puzzleThemes: [String], outcome: Outcome,
                         seedRating: Double, now: Date = Date(), calendar: Calendar = .current) -> RatingChange? {
        switch outcome {
        case .clean:
            solved += 1
            streak += 1
            bestStreak = max(bestStreak, streak)
        case .helped:
            helped += 1
        case .failed:
            failed += 1
            streak = 0
        }
        for t in puzzleThemes {
            var s = themes[t] ?? ThemeStat()
            s.total += 1
            if outcome == .clean { s.clean += 1 }
            themes[t] = s
        }
        days[Self.dayKey(now, calendar: calendar), default: 0] += 1

        let firstAttempt = records[id] == nil
        var rec = records[id] ?? PuzzleRecord(attempts: 0, last: outcome, date: now, due: nil, stage: 0)
        rec.attempts += 1
        rec.last = outcome
        rec.date = now
        let today = calendar.startOfDay(for: now)
        if outcome == .clean {
            if rec.due != nil {
                rec.stage += 1
                rec.due = rec.stage < Self.reviewDays.count
                    ? calendar.date(byAdding: .day, value: Self.reviewDays[rec.stage], to: today)
                    : nil
            }
        } else {
            rec.stage = 0
            rec.due = calendar.date(byAdding: .day, value: Self.reviewDays[0], to: today)
        }
        records[id] = rec

        guard firstAttempt else { return nil }
        let old = rating ?? seedRating
        let expected = 1 / (1 + pow(10, (Double(puzzleRating) - old) / 400))
        let score: Double = outcome == .clean ? 1 : outcome == .helped ? 0.5 : 0
        let k: Double = rated < 15 ? 40 : 20
        let new = min(max(old + k * (score - expected), 400), 3200)
        rating = new
        rated += 1
        return RatingChange(delta: Int(new.rounded()) - Int(old.rounded()), rating: Int(new.rounded()))
    }

    // MARK: Queries

    /// Ids of puzzles whose review is due, oldest first.
    func dueReviews(now: Date = Date()) -> [String] {
        records
            .compactMap { id, r -> (String, Date)? in
                guard let due = r.due, due <= now else { return nil }
                return (id, due)
            }
            .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }
            .map(\.0)
    }

    func completedToday(now: Date = Date(), calendar: Calendar = .current) -> Int {
        days[Self.dayKey(now, calendar: calendar)] ?? 0
    }

    /// Consecutive days with at least one completed puzzle. Today not being done yet doesn't break it.
    func dayStreak(now: Date = Date(), calendar: Calendar = .current) -> Int {
        var day = calendar.startOfDay(for: now)
        if days[Self.dayKey(day, calendar: calendar)] ?? 0 == 0 {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var n = 0
        while days[Self.dayKey(day, calendar: calendar)] ?? 0 > 0 {
            n += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return n
    }

    /// Themes the user misses most, among those attempted at least `minAttempts` times.
    func weakestThemes(minAttempts: Int = 4, limit: Int = 3) -> [(theme: String, stat: ThemeStat)] {
        themes
            .filter { $0.value.total >= minAttempts && $0.value.clean < $0.value.total }
            .sorted { a, b in
                a.value.accuracy != b.value.accuracy ? a.value.accuracy < b.value.accuracy : a.key < b.key
            }
            .prefix(limit)
            .map { (theme: $0.key, stat: $0.value) }
    }

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// The user's history, kept in a JSON file in Application Support.
@MainActor
final class Stats: ObservableObject {
    static let shared = Stats()

    @Published private(set) var history: History
    private let url: URL

    var solved: Int { history.solved }
    var helped: Int { history.helped }
    var failed: Int { history.failed }
    var skipped: Int { history.skipped }
    var streak: Int { history.streak }
    var bestStreak: Int { history.bestStreak }
    var seen: Set<String> { history.seen }
    var rating: Double? { history.rating }
    var dayStreak: Int { history.dayStreak() }
    var completedToday: Int { history.completedToday() }
    var reviewsDue: Int { history.dueReviews().count }

    private init() {
        url = Self.fileURL()
        if let data = try? Data(contentsOf: url) {
            do {
                history = try Self.decoder.decode(History.self, from: data)
            } catch {
                // Keep the unreadable file rather than overwrite it with an empty history.
                let aside = url.deletingPathExtension().appendingPathExtension("unreadable.json")
                try? FileManager.default.removeItem(at: aside)
                try? FileManager.default.moveItem(at: url, to: aside)
                NSLog("ChessMove: history unreadable (\(error)); moved to \(aside.lastPathComponent)")
                history = History()
            }
        } else {
            history = Self.migratedFromDefaults()
            if save() { UserDefaults.standard.removeObject(forKey: "stats.seen") }
        }
    }

    /// `CHESSMOVE_HISTORY` overrides the location (used for snapshots and manual testing).
    private static func fileURL() -> URL {
        if let custom = ProcessInfo.processInfo.environment["CHESSMOVE_HISTORY"], !custom.isEmpty {
            return URL(fileURLWithPath: custom)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "ChessMove-dev")
            .appendingPathComponent("history.json")
    }

    /// Earlier versions kept counters and seen ids in UserDefaults.
    private static func migratedFromDefaults() -> History {
        let d = UserDefaults.standard
        var h = History()
        h.solved = d.integer(forKey: "stats.solved")
        h.failed = d.integer(forKey: "stats.failed")
        h.skipped = d.integer(forKey: "stats.skipped")
        h.streak = d.integer(forKey: "stats.streak")
        h.bestStreak = d.integer(forKey: "stats.bestStreak")
        h.seen = Set(d.stringArray(forKey: "stats.seen") ?? [])
        return h
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    @discardableResult
    private func save() -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(history).write(to: url, options: .atomic)
            return true
        } catch {
            NSLog("ChessMove: could not save history: \(error)")
            return false
        }
    }

    @discardableResult
    func record(_ puzzle: Puzzle, outcome: Outcome, seedRating: Double) -> RatingChange? {
        let change = history.record(id: puzzle.id, puzzleRating: puzzle.rating, themes: puzzle.skillThemes,
                                    outcome: outcome, seedRating: seedRating)
        save()
        return change
    }

    func recordSkipped() { history.skipped += 1; save() }
    func markSeen(_ id: String) {
        guard history.seen.insert(id).inserted else { return }
        save()
    }
    func forgetSeen() { history.seen.removeAll(); save() }
    func reset() { history = History(); save() }
}
