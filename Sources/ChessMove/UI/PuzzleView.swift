import SwiftUI
import ChessCore

struct PuzzleView: View {
    @ObservedObject var session: PuzzleSession
    @ObservedObject var settings: AppSettings
    @ObservedObject var stats: Stats
    @ObservedObject var engine: EngineService
    var onClose: () -> Void
    var onSettings: () -> Void
    /// Window-move gestures, handled by the app delegate (which owns the panel).
    var onMove: (PanelMove) -> Void = { _ in }

    @State private var resizeStart: (mouse: CGPoint, size: Double)?
    @State private var hoveringHeader = false

    private var boardSize: CGFloat { CGFloat(settings.boardSize) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
                .padding(.top, 6)
                .contentShape(Rectangle())
                .gesture(moveGesture)
            board
            statusRow
            levelChips
            Rectangle().fill(Ink.hairline).frame(height: 1)
            footer
        }
        .padding(20)
        .frame(width: boardSize + 40)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Ink.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Ink.hairline, lineWidth: 1)
        )
        .overlay(alignment: .top) { grabBar }
        .overlay(alignment: .bottomTrailing) { resizeGrip }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    // MARK: Move & resize

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { _ in onMove(.dragChanged) }
            .onEnded { _ in onMove(.dragEnded) }
    }

    /// Small handle at the top: drag to move, double-click to snap back under the menu-bar icon.
    private var grabBar: some View {
        Capsule()
            .fill(Color.white.opacity(hoveringHeader ? 0.35 : 0.16))
            .frame(width: 38, height: 4)
            .padding(.vertical, 7)
            .padding(.horizontal, 30)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { onMove(.resetPosition) }
            .gesture(moveGesture)
            .onHover { inside in
                hoveringHeader = inside
                if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
            }
            .help("Drag to move · double-click to put back under the menu-bar icon")
    }

    /// Bottom-right grip: drag to scale the board (and the whole panel).
    private var resizeGrip: some View {
        Canvas { ctx, size in
            for i in 0..<3 {
                let o = CGFloat(i) * 4
                var p = Path()
                p.move(to: CGPoint(x: size.width - 2 - o, y: size.height - 2))
                p.addLine(to: CGPoint(x: size.width - 2, y: size.height - 2 - o))
                ctx.stroke(p, with: .color(Color.white.opacity(0.3)), lineWidth: 1.2)
            }
        }
        .frame(width: 14, height: 14)
        .padding(6)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { _ in
                    let mouse = NSEvent.mouseLocation
                    if resizeStart == nil { resizeStart = (mouse, settings.boardSize) }
                    guard let start = resizeStart else { return }
                    // Right and down both grow the board (screen y grows upwards).
                    let delta = ((mouse.x - start.mouse.x) + (start.mouse.y - mouse.y)) / 2
                    let maxSize = min(AppSettings.boardSizeRange.upperBound,
                                      Double((NSScreen.main?.visibleFrame.height ?? 900) - 330))
                    let size = (start.size + delta).clamped(to: AppSettings.boardSizeRange.lowerBound...max(maxSize, AppSettings.boardSizeRange.lowerBound))
                    settings.boardSize = size.rounded()
                }
                .onEnded { _ in resizeStart = nil }
        )
        .onHover { inside in
            if inside { resizeCursor.push() } else { NSCursor.pop() }
        }
        .help("Drag to resize")
    }

    private var resizeCursor: NSCursor {
        if #available(macOS 15.0, *) { return NSCursor.frameResize(position: .bottomRight, directions: .all) }
        return NSCursor.crosshair
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(eyebrow)
                    .font(Ink.eyebrow)
                    .tracking(1.4)
                    .foregroundStyle(Ink.accent)
                    .lineLimit(1)
                HStack(spacing: 10) {
                    if session.puzzle != nil { sideDisc(session.userColor, size: 26) }
                    Text(title)
                        .font(Ink.title(32))
                        .foregroundStyle(Ink.text)
                }
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            HStack(spacing: 6) {
                Button(action: onSettings) { Image(systemName: "gearshape") }
                    .buttonStyle(IconStyle())
                    .help("Settings")
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(IconStyle())
                    .keyboardShortcut(.cancelAction)
                    .help("Close (Esc)")
            }
        }
    }

    private var levelName: String { settings.adaptiveLevel ? "Auto" : settings.puzzleLevel.name }

    private var eyebrow: String {
        guard let p = session.puzzle else { return "CHESS MOVE · \(levelName.uppercased())" }
        if session.isRetry { return "RETRY · \(p.rating)" }
        if session.isReview { return "REVIEW · \(p.rating)" }
        return "PUZZLE · \(levelName.uppercased()) · \(p.rating)"
    }

    private var title: String {
        guard session.puzzle != nil else { return "Chess Move" }
        return "\(session.userColor.name) to move"
    }

    private var subtitle: String {
        guard let p = session.puzzle else { return "A fresh puzzle, whenever you like" }
        if session.isFinished {
            // Name the pattern once it's over, so the idea sticks to the position.
            var parts = Array(p.patternLabels.prefix(2))
            if let r = session.ratingChange {
                parts.append("your rating \(r.rating) (\(r.delta >= 0 ? "+" : "−")\(abs(r.delta)))")
            } else if session.isRetry {
                parts.append("retry, not counted")
            } else if session.outcome != .clean, settings.reviewMissed {
                parts.append("back for review tomorrow")
            }
            if !parts.isEmpty {
                let text = parts.joined(separator: " · ")
                return text.prefix(1).uppercased() + text.dropFirst()
            }
        }
        let n = p.moves.count / 2
        let moves = "\(n) move\(n == 1 ? "" : "s") to find"
        if session.isReview && !session.isRetry { return "You missed this one before · \(moves)" }
        return "From a real game · \(moves)"
    }

    // MARK: Board

    private var board: some View {
        BoardView(session: session, settings: settings)
            .frame(width: boardSize, height: boardSize)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
    }

    // MARK: Status + actions

    private var statusRow: some View {
        HStack(spacing: 14) {
            if session.isFinished {
                Button { session.loadNext() } label: { Image(systemName: "arrow.right") }
                    .buttonStyle(PrimaryCircleStyle())
                    .keyboardShortcut(.defaultAction)
                    .help("Next puzzle (Return)")
            } else {
                Button { session.hint() } label: { Image(systemName: "lightbulb.fill") }
                    .buttonStyle(PrimaryCircleStyle())
                    .keyboardShortcut("h", modifiers: [])
                    .disabled(!session.canInteract)
                    .help("Hint (H). Each press tells you more: theme, piece, then the move")
                Button { session.showAnswer() } label: { Image(systemName: "eye") }
                    .buttonStyle(SecondaryCircleStyle())
                    .keyboardShortcut("a", modifiers: [])
                    .disabled(!session.canInteract)
                    .help("Show the answer (A)")
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(statusTitle)
                        .font(Ink.title(26))
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .fixedSize(horizontal: false, vertical: true) // shrink for width only, never for height
                    if case .thinking = session.feedback {
                        ProgressView().controlSize(.small).tint(Ink.accent)
                    }
                }
                Text(statusDetail)
                    .font(.system(size: 12, design: session.isFinished ? .monospaced : .default))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(height: 54, alignment: .leading)
            .animation(.easeOut(duration: 0.15), value: session.feedback)
            Spacer(minLength: 0)

            if session.isFinished {
                HStack(spacing: 6) {
                    Button { session.step(-1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(IconStyle())
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .disabled(!session.canStepBack)
                        .opacity(session.canStepBack ? 1 : 0.35)
                        .help("Step back through the solution (←)")
                    Button { session.step(1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(IconStyle())
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .disabled(!session.canStepForward)
                        .opacity(session.canStepForward ? 1 : 0.35)
                        .help("Step forward (→)")
                    if let p = session.puzzle {
                        Link(destination: p.lichessURL) { Image(systemName: "arrow.up.right") }
                            .buttonStyle(IconStyle())
                            .help("Open on Lichess")
                    }
                }
            }
        }
    }

    private var statusTitle: String {
        if session.isFinished {
            if session.revealed { return "Solution" }
            switch session.outcome {
            case .helped: return "Solved with a hint"
            case .failed: return "Solved after a miss"
            default: return "Solved"
            }
        }
        switch session.feedback {
        case .none: return "Ready"
        case .info: return session.state == .opponentMoving ? "\(opponent) moves…" : "\(me)'s move"
        case .thinking: return "Checking"
        case .ok: return session.state == .opponentMoving ? "OK · \(opponent) replies" : "OK · \(me) again"
        case .notOK:
            if let left = session.triesLeft, left > 0 { return "Not OK · \(left) \(left == 1 ? "try" : "tries") left" }
            return "Not OK"
        case .solved: return "Solved"
        case .failed: return "Solution"
        }
    }

    private var me: String { session.userColor.name }
    private var opponent: String { session.userColor.opposite.name }

    /// A small king in the colour of the side to move, on a light tile so black stays visible.
    private func sideDisc(_ color: PieceColor, size: CGFloat) -> some View {
        Image(nsImage: PieceImages.image(for: Piece(.king, color)))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(settings.theme.light))
            .help("\(color.name) to move")
    }

    private var statusColor: Color {
        if session.isFinished {
            if session.revealed { return Ink.accent }
            return session.outcome == .clean ? Ink.good : Ink.text
        }
        switch session.feedback {
        case .ok, .solved: return Ink.good
        case .notOK: return Ink.bad
        case .failed: return Ink.accent
        default: return Ink.text
        }
    }

    private var statusDetail: String {
        if session.isFinished, let line = session.solutionLine {
            // Solved another way: show both lines so the user can compare.
            if let book = session.bookLine, book != line { return "You   \(line)\nBook  \(book)" }
            return line
        }
        switch session.feedback {
        case .none: return ""
        case .info(let s), .thinking(let s), .ok(let s), .notOK(let s), .solved(let s), .failed(let s): return s
        }
    }

    // MARK: Levels

    private func choose(_ lvl: PuzzleLevel) {
        guard settings.adaptiveLevel || lvl.id != settings.level else { return }
        settings.adaptiveLevel = false
        settings.level = lvl.id
        session.loadNext(allowReview: false)
    }

    private func chooseAuto() {
        guard !settings.adaptiveLevel else { return }
        settings.adaptiveLevel = true
        session.loadNext(allowReview: false)
    }

    private var levelMenuItems: some View {
        Group {
            Button("Auto (follows your rating, now \(settings.playerRating(stats)))") { chooseAuto() }
            Divider()
            ForEach(PuzzleLevel.all) { lvl in
                Button(lvl.label) { choose(lvl) }
            }
        }
    }

    @ViewBuilder
    private var levelChips: some View {
        if settings.adaptiveLevel {
            // Auto: one chip with the user's rating, and a menu to go back to a fixed level.
            HStack(spacing: 10) {
                Text(verbatim: "Auto · \(settings.playerRating(stats))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Ink.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Ink.accent.opacity(0.14)))
                    .overlay(Capsule().strokeBorder(Ink.accent, lineWidth: 1))
                    .help("Puzzles are picked near your rating, which moves with your results")
                Text("Difficulty follows your results")
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Menu { levelMenuItems } label: { Text("Pick a level") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Choose a fixed level instead")
            }
        } else {
            ViewThatFits(in: .horizontal) {
                chipRow
                Menu { levelMenuItems } label: { Text("Level: \(settings.puzzleLevel.name)") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
            }
            .contextMenu { Button("Auto (follows your rating)") { chooseAuto() } }
        }
    }

    private var chipRow: some View {
        HStack(spacing: 6) {
            ForEach(PuzzleLevel.all) { lvl in
                Button(lvl.name) { choose(lvl) }
                    .buttonStyle(ChipStyle(selected: lvl.id == settings.level))
                    .help(lvl.label)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 18) {
            if !session.isFinished {
                Button("Skip") { session.skip() }
                    .buttonStyle(LinkStyle())
                    .keyboardShortcut("s", modifiers: [])
                    .help("Skip to another puzzle (S)")
            } else if session.outcome != .clean {
                Button("Retry") { session.retry() }
                    .buttonStyle(LinkStyle())
                    .keyboardShortcut("r", modifiers: [])
                    .help("Try this puzzle again from the start (R). Not counted")
            }
            Button("Close") { onClose() }
                .buttonStyle(LinkStyle())
            Spacer()
            HStack(spacing: 12) {
                if settings.dailyGoal > 0 { goalStat }
                stat("checkmark", stats.solved, "Solved cleanly")
                stat("xmark", stats.failed, "Missed (wrong move or answer shown) · \(stats.helped) more solved with a hint")
                stat("flame", stats.dayStreak, "Days in a row with a puzzle · best clean run \(stats.bestStreak)")
                Circle()
                    .fill(engine.isAvailable ? Ink.good : Ink.accent)
                    .frame(width: 6, height: 6)
                    .help(engine.status)
            }
        }
    }

    private var goalStat: some View {
        let done = stats.completedToday, goal = settings.dailyGoal
        return HStack(spacing: 4) {
            Image(systemName: done >= goal ? "checkmark.circle.fill" : "target").font(.system(size: 10, weight: .semibold))
            Text(verbatim: "\(done)/\(goal)").font(.system(size: 12, weight: .medium).monospacedDigit())
        }
        .foregroundStyle(done >= goal ? Ink.good : Ink.secondary)
        .help(done >= goal ? "Daily goal reached" : "Today's goal: \(goal) puzzles")
    }

    private func stat(_ icon: String, _ value: Int, _ help: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            Text(verbatim: "\(value)").font(.system(size: 12, weight: .medium).monospacedDigit())
        }
        .foregroundStyle(Ink.tertiary)
        .help(help)
    }
}


enum PanelMove {
    case dragChanged, dragEnded, resetPosition
}

extension Comparable {
    func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) }
}
