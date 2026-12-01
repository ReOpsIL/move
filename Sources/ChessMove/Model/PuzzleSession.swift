import Foundation
import SwiftUI
import AppKit
import ChessCore

struct BoardPiece: Identifiable, Equatable {
    let id: Int
    var piece: Piece
    var square: Int
}

struct SquareFlash: Equatable {
    let square: Int
    let good: Bool
}

enum Feedback: Equatable {
    case none
    case info(String)
    case thinking(String)
    case ok(String)
    case notOK(String)
    case solved(String)
    case failed(String)
}

/// Drives a single puzzle: set-up move, judging the user's moves (book + engine), hints, answer, skip.
@MainActor
final class PuzzleSession: ObservableObject {
    enum State: Equatable { case idle, opponentMoving, awaitingUser, checking, finished(success: Bool) }

    @Published private(set) var puzzle: Puzzle?
    @Published private(set) var position = Position.start
    @Published private(set) var pieces: [BoardPiece] = []
    @Published private(set) var orientation: PieceColor = .white
    @Published private(set) var lastMove: Move?
    @Published var selected: Int?
    @Published private(set) var hintSquare: Int?
    @Published private(set) var arrow: Move?
    @Published private(set) var flash: SquareFlash?
    @Published private(set) var feedback: Feedback = .none
    @Published private(set) var state: State = .idle
    @Published private(set) var solutionLine: String?
    /// The puzzle's own line, shown next to the user's when they solved it another way.
    @Published private(set) var bookLine: String?
    @Published var pendingPromotion: Move?
    /// The arrow shows the opponent's punishing reply rather than a hint.
    @Published private(set) var arrowIsThreat = false
    /// A missed puzzle that came back for review.
    @Published private(set) var isReview = false
    /// The same puzzle again after finishing it; results aren't recorded.
    @Published private(set) var isRetry = false
    @Published private(set) var outcome: Outcome?
    @Published private(set) var revealed = false
    @Published private(set) var ratingChange: RatingChange?
    @Published private(set) var mistakes = 0
    /// Number of plies shown while stepping through a finished puzzle.
    @Published private(set) var reviewPly = 0

    let settings: AppSettings
    let engine: EngineService
    let store: PuzzleStore
    let stats: Stats

    private var setupPosition: Position?
    private var played: [Move] = []
    /// Board after each ply (`frames[0]` is the starting position), so moves can be taken back and replayed.
    private var frames: [(pieces: [BoardPiece], position: Position)] = []
    private var index = 0          // next book move index in puzzle.moves
    private var offBook = false    // user found an engine-approved alternative; engine now plays the opponent
    private var userMovesLeft = 0
    private var hadMistake = false
    private var usedHelp = false
    private var resultRecorded = false
    private var hintLevel = 0       // 1 theme, 2 piece, 3 arrow
    private var themeHintShown = false
    private var nextPieceID = 0
    private var generation = 0

    init(settings: AppSettings, engine: EngineService, store: PuzzleStore, stats: Stats) {
        self.settings = settings
        self.engine = engine
        self.store = store
        self.stats = stats
    }

    var userColor: PieceColor { orientation }
    var isFinished: Bool { if case .finished = state { return true }; return false }
    var isInProgress: Bool { puzzle != nil && !isFinished }
    var canInteract: Bool { state == .awaitingUser }
    /// Wrong moves left before the answer is shown; nil when there is no limit.
    var triesLeft: Int? { settings.maxMistakes > 0 ? max(0, settings.maxMistakes - mistakes) : nil }
    var canStepBack: Bool { isFinished && reviewPly > 1 }
    var canStepForward: Bool { isFinished && reviewPly < played.count }

    // MARK: Loading

    /// Loads the next puzzle: a due review first (unless `allowReview` is false), otherwise a fresh one.
    func loadNext(allowReview: Bool = true) {
        let pick = store.next(history: stats.history,
                              levelRange: settings.puzzleLevel.range,
                              rating: settings.adaptiveLevel ? settings.playerRating(stats) : nil,
                              reviews: settings.reviewMissed && allowReview,
                              weakThemes: settings.focusWeakThemes,
                              excluding: puzzle?.id)
        guard let pick else {
            feedback = .info("No puzzles available for this level.")
            return
        }
        load(pick.puzzle, review: pick.isReview)
    }

    /// Starts the finished puzzle again from the beginning. Nothing is recorded this time.
    func retry() {
        guard isFinished, let puzzle else { return }
        load(puzzle, review: isReview, retry: true)
    }

    func load(_ p: Puzzle, review: Bool = false, retry: Bool = false) {
        generation += 1
        let gen = generation
        guard let pos = Position(fen: p.fen) else { return }
        if !retry { stats.markSeen(p.id) }
        puzzle = p
        isReview = review
        isRetry = retry
        position = pos
        orientation = pos.sideToMove.opposite
        resetPieces(from: pos)
        lastMove = nil
        selected = nil
        hintSquare = nil
        arrow = nil
        arrowIsThreat = false
        flash = nil
        pendingPromotion = nil
        solutionLine = nil
        bookLine = nil
        outcome = nil
        revealed = false
        ratingChange = nil
        mistakes = 0
        reviewPly = 0
        themeHintShown = false
        played = []
        frames = [(pieces, pos)]
        index = 0
        offBook = false
        userMovesLeft = p.moves.count / 2
        hadMistake = false
        usedHelp = false
        resultRecorded = false
        hintLevel = 0
        state = .opponentMoving
        feedback = .info("Watch the opponent's move…")

        Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard gen == generation else { return }
            apply(p.moves[0], sound: true)
            setupPosition = position
            index = 1
            beginUserTurn(message: "Find the best move.")
        }
    }

    private func resetPieces(from pos: Position) {
        pieces = pos.board.enumerated().compactMap { sq, p in
            guard let p else { return nil }
            nextPieceID += 1
            return BoardPiece(id: nextPieceID, piece: p, square: sq)
        }
    }

    private func beginUserTurn(message: String?) {
        state = .awaitingUser
        hintLevel = 0
        hintSquare = nil
        arrow = nil
        arrowIsThreat = false
        if let message { feedback = .info(message) }
    }

    // MARK: Moves

    private func apply(_ m: Move, sound: Bool) {
        let before = position
        guard let mover = before.board[m.from] else { return }
        var pcs = pieces
        if before.isEnPassant(m) {
            let capSq = m.to + (mover.color == .white ? -8 : 8)
            pcs.removeAll { $0.square == capSq }
        }
        pcs.removeAll { $0.square == m.to }
        if before.isCastling(m) {
            let (rf, rt) = m.to > m.from ? (m.from + 3, m.from + 1) : (m.from - 4, m.from - 1)
            if let i = pcs.firstIndex(where: { $0.square == rf }) { pcs[i].square = rt }
        }
        if let i = pcs.firstIndex(where: { $0.square == m.from }) {
            pcs[i].square = m.to
            if let promo = m.promotion { pcs[i].piece = Piece(promo, mover.color) }
        }
        let capture = before.isCapture(m)
        let after = before.applying(m)
        withAnimation(.easeInOut(duration: 0.22)) {
            pieces = pcs
            position = after
            lastMove = m
        }
        played.append(m)
        frames.append((pcs, after))
        if sound { play(capture ? "Pop" : "Tink") }
    }

    /// Puts the board back to how it was after `ply` plies, keeping the later moves.
    private func show(ply: Int) {
        guard frames.indices.contains(ply) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            pieces = frames[ply].pieces
            position = frames[ply].position
            lastMove = ply > 0 ? played[ply - 1] : nil
        }
    }

    /// Takes back every move after `ply`.
    private func rewind(to ply: Int) {
        guard ply < played.count else { return }
        played.removeLast(played.count - ply)
        frames.removeLast(frames.count - ply - 1)
        show(ply: ply)
    }

    /// Steps through a finished puzzle: -1 back, +1 forward. Stops at the puzzle's starting position.
    func step(_ delta: Int) {
        guard isFinished else { return }
        let target = min(max(reviewPly + delta, 1), played.count)
        guard target != reviewPly else { return }
        reviewPly = target
        arrow = nil
        flash = nil
        show(ply: target)
    }

    /// Called by the board when the user drops/clicks a piece onto a square.
    func attempt(from: Int, to: Int) {
        guard canInteract else { return }
        let candidates = position.legalMoves().filter { $0.from == from && $0.to == to }
        guard !candidates.isEmpty else { selected = nil; return }
        if candidates.count > 1 { // promotion choices
            pendingPromotion = Move(from: from, to: to)
            return
        }
        userMove(candidates[0])
    }

    func completePromotion(_ kind: PieceKind?) {
        guard let p = pendingPromotion else { return }
        pendingPromotion = nil
        guard let kind else { selected = nil; return }
        userMove(Move(from: p.from, to: p.to, promotion: kind))
    }

    private func userMove(_ m: Move) {
        guard canInteract, let puzzle, position.isLegal(m) else { return }
        let gen = generation
        let before = position
        let ply = played.count
        selected = nil
        hintSquare = nil
        arrow = nil
        apply(m, sound: true)

        if position.isCheckmate { return accept(m, alternative: false) }
        if !offBook, index < puzzle.moves.count, m == puzzle.moves[index] { return accept(m, alternative: false) }

        // The engine both decides whether another move is good enough and supplies the reply that punishes a bad one.
        let mayAccept = settings.acceptEngineAlternatives || offBook
        guard engine.isAvailable, mayAccept || settings.showRefutation else {
            return reject(m, ply: ply, verdict: Verdict(ok: false, reason: "That's not the solution."))
        }
        state = .checking
        feedback = .thinking("Asking the engine about \(before.san(m))…")
        let expected: Move? = offBook ? nil : puzzle.moves[index]
        Task {
            var verdict = await judge(before: before, user: m, expected: expected)
            guard gen == generation else { return }
            if verdict.ok && mayAccept {
                accept(m, alternative: expected != nil && m != expected)
            } else {
                if verdict.ok {
                    verdict = Verdict(ok: false, reason: "\(before.san(m)) is strong too, but the puzzle wants another move.")
                }
                if !settings.showRefutation { verdict.reply = nil }
                reject(m, ply: ply, verdict: verdict)
            }
        }
    }

    private struct Verdict {
        var ok: Bool
        var reason: String
        /// The opponent's best answer to a move that throws the win away.
        var reply: Move?
        var replyVerb = "answers"
    }

    private func judge(before: Position, user: Move, expected: Move?) async -> Verdict {
        let san = before.san(user)
        let best: EngineResult?
        if let expected {
            best = await engine.search(before, only: [expected])
        } else {
            best = await engine.search(before)
            if best?.bestMove == user { return Verdict(ok: true, reason: "") }
        }
        let mine = await engine.search(before, only: [user])
        guard let b = best?.score, let u = mine?.score else { return Verdict(ok: false, reason: "That's not the solution.") }
        if Self.acceptable(user: u, best: b) { return Verdict(ok: true, reason: "") }
        var verdict = Verdict(ok: false, reason: "")
        if let pv = mine?.pv, pv.count > 1, pv[0] == user { verdict.reply = pv[1] }
        switch u {
        case .mate(let n) where n < 0:
            verdict.reason = "After \(san) you get mated in \(-n)."
        case .mate:
            verdict.reason = "\(san) mates, but there's a much faster win."
            verdict.reply = nil
        case .cp(let c):
            let ev = String(format: "%+.1f", Double(c) / 100)
            if c < -150 {
                verdict.reason = "\(san) loses (engine: \(ev))."
            } else if c < 150 {
                verdict.reason = "After \(san) it's roughly equal (\(ev))."
                verdict.replyVerb = "holds with"
            } else {
                verdict.reason = "\(san) is OK (\(ev)) but there's a much stronger move."
                verdict.reply = nil
            }
        }
        return verdict
    }

    /// Accepts an alternative move when it is (nearly) as good as the best line.
    static func acceptable(user u: EngineScore, best b: EngineScore) -> Bool {
        if case .mate(let n) = b, n > 0 {
            if case .mate(let k) = u, k > 0, k <= n + 1 { return true }
            return false
        }
        if u.isWinningMate { return true }
        let bv = b.value, uv = u.value
        let tolerance = max(80, bv / 4)
        return uv >= bv - tolerance
    }

    private func accept(_ m: Move, alternative: Bool) {
        let gen = generation
        if alternative { offBook = true }
        if !offBook { index += 1 }
        userMovesLeft -= 1
        flash = SquareFlash(square: m.to, good: true)
        play("Glass")

        let gameOver = position.legalMoves().isEmpty
        if userMovesLeft <= 0 || gameOver || (!offBook && index >= (puzzle?.moves.count ?? 0)) {
            return finish()
        }
        feedback = .ok(alternative ? "That works too! Keep going…" : "Keep going…")
        state = .opponentMoving
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            guard gen == generation, let reply = await opponentReply(), gen == generation else {
                if gen == generation { finish() }
                return
            }
            flash = nil
            apply(reply, sound: true)
            if !offBook { index += 1 }
            beginUserTurn(message: nil)
            feedback = .ok("Now find the next move.")
        }
    }

    private func opponentReply() async -> Move? {
        if offBook { return await engine.bestMove(position) }
        guard let puzzle, index < puzzle.moves.count else { return nil }
        return puzzle.moves[index]
    }

    private func reject(_ m: Move, ply: Int, verdict: Verdict) {
        let gen = generation
        mistakes += 1
        hadMistake = true
        record(.failed)
        flash = SquareFlash(square: m.to, good: false)
        feedback = .notOK(verdict.reason)
        play("Basso")
        state = .checking
        Task {
            if let reply = verdict.reply, position.isLegal(reply) {
                // Show what the opponent does about it before taking the move back.
                try? await Task.sleep(for: .milliseconds(650))
                guard gen == generation else { return }
                flash = nil
                feedback = .notOK("\(verdict.reason) \(userColor.opposite.name) \(verdict.replyVerb) \(position.san(reply)).")
                arrowIsThreat = true
                withAnimation { arrow = reply }
                try? await Task.sleep(for: .milliseconds(450))
                guard gen == generation else { return }
                apply(reply, sound: true)
                try? await Task.sleep(for: .milliseconds(1400))
            } else {
                try? await Task.sleep(for: .milliseconds(1000))
            }
            guard gen == generation else { return }
            arrow = nil
            arrowIsThreat = false
            flash = nil
            rewind(to: ply)
            state = .awaitingUser
            if settings.maxMistakes > 0, mistakes >= settings.maxMistakes { showAnswer() }
        }
    }

    /// Records the result once per puzzle. A failure is recorded as soon as it happens, so closing
    /// or skipping afterwards doesn't hide it.
    private func record(_ result: Outcome) {
        guard !resultRecorded, let puzzle else { return }
        resultRecorded = true
        guard !isRetry else { return }
        ratingChange = stats.record(puzzle, outcome: result, seedRating: settings.puzzleLevel.seedRating)
    }

    private func finish(revealed: Bool = false) {
        let result: Outcome = (hadMistake || revealed) ? .failed : usedHelp ? .helped : .clean
        record(result)
        outcome = result
        self.revealed = revealed
        state = .finished(success: result == .clean)
        hintSquare = nil
        arrow = nil
        arrowIsThreat = false
        reviewPly = played.count
        if let setupPosition {
            solutionLine = setupPosition.sanLine(Array(played.dropFirst()))
            if offBook, let puzzle { bookLine = setupPosition.sanLine(Array(puzzle.moves.dropFirst())) }
        }
        if revealed {
            feedback = .failed("Here's how it goes.")
        } else {
            switch result {
            case .clean:
                feedback = .solved("Clean solve. Nicely done.")
                play("Hero")
            case .helped:
                feedback = .solved("Solved, with a hint.")
            case .failed:
                feedback = .solved("Solved after a miss.")
            }
        }
    }

    // MARK: Help

    private func expectedMove() async -> Move? {
        if offBook { return await engine.bestMove(position) }
        guard let puzzle, index < puzzle.moves.count else { return nil }
        return puzzle.moves[index]
    }

    /// Each press gives a little more: the theme, then the piece, then the move.
    func hint() {
        guard canInteract else { return }
        usedHelp = true
        if hintLevel == 0, !themeHintShown, let labels = puzzle?.patternLabels, !labels.isEmpty {
            themeHintShown = true
            hintLevel = 1
            feedback = .info("Hint · theme: \(labels.prefix(2).joined(separator: ", ")). Press again for the piece.")
            return
        }
        let gen = generation
        state = .checking
        Task {
            let m = await expectedMove()
            guard gen == generation else { return }
            state = .awaitingUser
            guard let m, let piece = position.board[m.from] else { return }
            hintSquare = m.from
            if hintLevel < 2 {
                hintLevel = 2
                let names = ["pawn", "knight", "bishop", "rook", "queen", "king"]
                feedback = .info("Hint: use the \(piece.color.name.lowercased()) \(names[piece.kind.rawValue]) on \(Square.name(m.from)).")
            } else {
                hintLevel = 3
                arrowIsThreat = false
                arrow = m
                feedback = .info("Hint: play the arrow move.")
            }
        }
    }

    func showAnswer() {
        guard canInteract, puzzle != nil else { return }
        generation += 1
        let gen = generation
        usedHelp = true
        record(.failed)
        state = .opponentMoving
        selected = nil
        hintSquare = nil
        arrowIsThreat = false
        feedback = .info("Showing the solution…")
        Task {
            // If a wrong move is still on the board, let the take-back finish first.
            while userMovesLeft > 0 {
                guard let m = await expectedMove(), gen == generation else { break }
                withAnimation { arrow = m }
                try? await Task.sleep(for: .milliseconds(650))
                guard gen == generation else { return }
                arrow = nil
                apply(m, sound: true)
                if !offBook { index += 1 }
                userMovesLeft -= 1
                if userMovesLeft <= 0 || position.legalMoves().isEmpty { break }
                try? await Task.sleep(for: .milliseconds(550))
                guard gen == generation, let reply = await opponentReply(), gen == generation else { break }
                apply(reply, sound: true)
                if !offBook { index += 1 }
                try? await Task.sleep(for: .milliseconds(450))
            }
            guard gen == generation else { return }
            finish(revealed: true)
        }
    }

    func skip() {
        if isInProgress && !resultRecorded && !isRetry { stats.recordSkipped() }
        loadNext()
    }

    // MARK: Sound

    private func play(_ name: String) {
        guard settings.sounds else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}
