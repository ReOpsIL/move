import XCTest
import ChessCore
@testable import ChessMove

final class LearningTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func day(_ n: Int, hour: Int = 15) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: n, hour: hour))!
    }

    private func record(_ h: inout History, _ id: String, _ outcome: Outcome, on date: Date,
                        rating: Int = 1500, themes: [String] = ["fork"]) -> RatingChange? {
        h.record(id: id, puzzleRating: rating, themes: themes, outcome: outcome, seedRating: 1500, now: date, calendar: calendar)
    }

    private func puzzle(_ id: String, rating: Int = 1500, themes: [String] = []) -> Puzzle {
        Puzzle(id: id, fen: Position.startFEN, moves: [Move(uci: "e2e4")!, Move(uci: "e7e5")!], rating: rating, themes: themes)
    }

    // MARK: Spaced review

    func testCleanFirstSolveIsNotScheduled() {
        var h = History()
        _ = record(&h, "a", .clean, on: day(1))
        XCTAssertNil(h.records["a"]?.due)
        XCTAssertTrue(h.dueReviews(now: day(30)).isEmpty)
    }

    func testMissComesBackTheNextDayThenSpacesOut() {
        var h = History()
        _ = record(&h, "a", .failed, on: day(1))
        XCTAssertTrue(h.dueReviews(now: day(1, hour: 23)).isEmpty, "not due the same day")
        XCTAssertEqual(h.dueReviews(now: day(2, hour: 0)), ["a"], "due from the start of the next day")

        _ = record(&h, "a", .clean, on: day(2))   // next interval: 3 days
        XCTAssertTrue(h.dueReviews(now: day(4)).isEmpty)
        XCTAssertEqual(h.dueReviews(now: day(5)), ["a"])

        _ = record(&h, "a", .clean, on: day(5))   // 7 days
        XCTAssertEqual(h.dueReviews(now: day(12)), ["a"])
        _ = record(&h, "a", .clean, on: day(12))  // 21 days
        XCTAssertNotNil(h.records["a"]?.due)
        _ = record(&h, "a", .clean, on: day(12))  // graduated
        XCTAssertNil(h.records["a"]?.due)
    }

    func testMissingAReviewStartsOver() {
        var h = History()
        _ = record(&h, "a", .failed, on: day(1))
        _ = record(&h, "a", .clean, on: day(2))
        _ = record(&h, "a", .helped, on: day(5))
        XCTAssertEqual(h.records["a"]?.stage, 0)
        XCTAssertEqual(h.dueReviews(now: day(6)), ["a"])
    }

    func testDueReviewsAreOldestFirst() {
        var h = History()
        _ = record(&h, "late", .failed, on: day(3))
        _ = record(&h, "early", .failed, on: day(1))
        XCTAssertEqual(h.dueReviews(now: day(10)), ["early", "late"])
    }

    // MARK: Grading and rating

    func testCountersAndStreakByOutcome() {
        var h = History()
        _ = record(&h, "a", .clean, on: day(1))
        _ = record(&h, "b", .clean, on: day(1))
        _ = record(&h, "c", .helped, on: day(1))
        XCTAssertEqual([h.solved, h.helped, h.failed, h.streak], [2, 1, 0, 2], "a hint neither extends nor breaks the run")
        _ = record(&h, "d", .failed, on: day(1))
        XCTAssertEqual([h.failed, h.streak, h.bestStreak], [1, 0, 2])
    }

    func testRatingMovesWithResultsOnFirstAttemptOnly() {
        var h = History()
        let up = record(&h, "a", .clean, on: day(1), rating: 1500)
        XCTAssertEqual(up, RatingChange(delta: 20, rating: 1520))
        let down = record(&h, "b", .failed, on: day(1), rating: 1520)
        XCTAssertEqual(down, RatingChange(delta: -20, rating: 1500))
        let level = record(&h, "c", .helped, on: day(1), rating: 1500)
        XCTAssertEqual(level?.delta, 0, "a hinted solve of an equal puzzle is a draw")
        XCTAssertNil(record(&h, "b", .clean, on: day(2)), "reviews are not rated")
        XCTAssertEqual(h.rated, 3)
    }

    func testBeatingAHarderPuzzleIsWorthMore() {
        var a = History(), b = History()
        let hard = record(&a, "x", .clean, on: day(1), rating: 1900)!
        let easy = record(&b, "x", .clean, on: day(1), rating: 1100)!
        XCTAssertGreaterThan(hard.delta, easy.delta)
    }

    // MARK: Themes and days

    func testWeakestThemes() {
        var h = History()
        for i in 0..<4 { _ = record(&h, "p\(i)", i == 0 ? .clean : .failed, on: day(1), themes: ["pin"]) }
        for i in 0..<4 { _ = record(&h, "f\(i)", .clean, on: day(1), themes: ["fork"]) }
        _ = record(&h, "s", .failed, on: day(1), themes: ["skewer"])
        XCTAssertEqual(h.weakestThemes().map(\.theme), ["pin"], "mastered themes and ones barely seen are left out")
        XCTAssertGreaterThan(h.themes["pin"]!.missRate, h.themes["fork"]!.missRate)
    }

    func testDayStreak() {
        var h = History()
        XCTAssertEqual(h.dayStreak(now: day(5), calendar: calendar), 0)
        for d in [1, 2, 3] { _ = record(&h, "d\(d)", .clean, on: day(d)) }
        XCTAssertEqual(h.dayStreak(now: day(3), calendar: calendar), 3)
        XCTAssertEqual(h.dayStreak(now: day(4), calendar: calendar), 3, "today not done yet keeps the streak alive")
        XCTAssertEqual(h.dayStreak(now: day(5), calendar: calendar), 0, "a whole day missed ends it")
        XCTAssertEqual(h.completedToday(now: day(3), calendar: calendar), 1)
    }

    func testHistoryRoundTripsAndReadsOlderFiles() throws {
        var h = History()
        _ = record(&h, "a", .failed, on: day(1))
        h.seen = ["a", "b"]
        let data = try JSONEncoder().encode(h)
        XCTAssertEqual(try JSONDecoder().decode(History.self, from: data), h)
        let old = try JSONDecoder().decode(History.self, from: Data(#"{"solved": 3}"#.utf8))
        XCTAssertEqual(old.solved, 3)
        XCTAssertNil(old.rating)
    }

    // MARK: Selection

    func testDueReviewIsServedFirstAndCanBeTurnedOff() {
        let store = PuzzleStore(puzzles: [puzzle("missed", rating: 2500), puzzle("fresh", rating: 1500)])
        var h = History()
        _ = record(&h, "missed", .failed, on: day(1), rating: 2500)
        h.seen = ["missed"]

        let pick = store.next(history: h, levelRange: 1400...1699, rating: nil, reviews: true, weakThemes: false, now: day(2))
        XCTAssertEqual(pick?.puzzle.id, "missed")
        XCTAssertEqual(pick?.isReview, true)

        let off = store.next(history: h, levelRange: 1400...1699, rating: nil, reviews: false, weakThemes: false, now: day(2))
        XCTAssertEqual(off?.puzzle.id, "fresh")
        XCTAssertEqual(off?.isReview, false)

        let notYet = store.next(history: h, levelRange: 1400...1699, rating: nil, reviews: true, weakThemes: false, now: day(1))
        XCTAssertEqual(notYet?.puzzle.id, "fresh")

        let current = store.next(history: h, levelRange: 1400...1699, rating: nil, reviews: true, weakThemes: false,
                                 excluding: "missed", now: day(2))
        XCTAssertEqual(current?.puzzle.id, "fresh", "the puzzle on screen isn't served again straight away")
    }

    func testAdaptivePicksNearTheRatingAndWidensWhenNeeded() {
        let store = PuzzleStore(puzzles: [puzzle("low", rating: 900), puzzle("near", rating: 1560), puzzle("high", rating: 2400)])
        let h = History()
        for _ in 0..<20 {
            XCTAssertEqual(store.next(history: h, levelRange: 600...1099, rating: 1500, reviews: true, weakThemes: true)?.puzzle.id, "near")
        }
        XCTAssertEqual(store.next(history: h, levelRange: 600...1099, rating: 2050, reviews: true, weakThemes: true)?.puzzle.id, "high")
        XCTAssertEqual(store.next(history: h, levelRange: 600...1099, rating: nil, reviews: true, weakThemes: true)?.puzzle.id, "low")
    }

    func testSeenPuzzlesAreAvoidedUntilNoneAreLeft() {
        let store = PuzzleStore(puzzles: [puzzle("a"), puzzle("b")])
        var h = History()
        h.seen = ["a"]
        for _ in 0..<20 {
            XCTAssertEqual(store.next(history: h, levelRange: 1400...1699, rating: nil, reviews: false, weakThemes: false)?.puzzle.id, "b")
        }
        h.seen = ["a", "b"]
        XCTAssertNotNil(store.next(history: h, levelRange: 1400...1699, rating: nil, reviews: false, weakThemes: false))
    }

    func testWeakThemesAreFavoured() {
        var h = History()
        for i in 0..<10 { _ = record(&h, "p\(i)", .failed, on: day(1), themes: ["pin"]) }
        for i in 0..<10 { _ = record(&h, "f\(i)", .clean, on: day(1), themes: ["fork"]) }
        let pin = puzzle("pin", themes: ["pin", "short", "middlegame"])
        let fork = puzzle("fork", themes: ["fork", "short", "middlegame"])
        XCTAssertGreaterThan(PuzzleStore.weight(pin, history: h), 3 * PuzzleStore.weight(fork, history: h))

        let store = PuzzleStore(puzzles: [pin, fork])
        var pins = 0
        for _ in 0..<400 where store.next(history: h, levelRange: 1400...1699, rating: nil, reviews: false, weakThemes: true)?.puzzle.id == "pin" {
            pins += 1
        }
        XCTAssertGreaterThan(pins, 260, "expected roughly 85% pins, got \(pins)/400")
    }

    func testSkillThemesAndLabels() {
        let p = puzzle("x", themes: ["mate", "mateIn2", "short", "middlegame", "backRankMate", "master"])
        XCTAssertEqual(p.skillThemes, ["mateIn2", "backRankMate"])
        XCTAssertEqual(p.patternLabels, ["Mate in 2", "Back rank mate"])
    }
}
