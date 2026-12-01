import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var engine: EngineService
    @ObservedObject var scheduler: PuzzleScheduler
    @ObservedObject var stats: Stats
    let store: PuzzleStore
    var onLevelChanged: () -> Void

    @State private var launchAtLogin = AppSettings.shared.launchAtLogin
    private let frequencies = [0, 1, 2, 3, 4, 6, 8, 12]
    private let goals = [0, 1, 2, 3, 5, 10]
    private let mistakeLimits = [0, 1, 2, 3, 5]

    var body: some View {
        Form {
            Section("Puzzles") {
                Picker("Level", selection: $settings.level) {
                    ForEach(PuzzleLevel.all) { lvl in
                        Text("\(lvl.label) — \(store.count(in: lvl.range)) puzzles").tag(lvl.id)
                    }
                }
                .onChange(of: settings.level) { onLevelChanged() }
                .disabled(settings.adaptiveLevel)
                Toggle("Accept other winning moves (checked by the engine)", isOn: $settings.acceptEngineAlternatives)
            }

            Section("Learning") {
                Toggle(isOn: $settings.adaptiveLevel) {
                    Text("Match difficulty to my rating")
                    Text(verbatim: "Your rating is \(settings.playerRating(stats)). It moves with your results and replaces the fixed level.")
                }
                .onChange(of: settings.adaptiveLevel) { onLevelChanged() }
                Toggle(isOn: $settings.reviewMissed) {
                    Text("Bring back puzzles I missed")
                    Text(reviewCaption)
                }
                Toggle(isOn: $settings.focusWeakThemes) {
                    Text("Favour the themes I miss most")
                    Text(weakThemesCaption)
                }
                Toggle(isOn: $settings.showRefutation) {
                    Text("Show the reply that punishes a wrong move")
                    Text(engine.isAvailable ? "The opponent's answer is played before your move is taken back."
                                            : "Needs the chess engine, which isn't running.")
                }
                Picker("Show the answer after", selection: $settings.maxMistakes) {
                    ForEach(mistakeLimits, id: \.self) { n in
                        Text(n == 0 ? "Never (unlimited tries)" : n == 1 ? "1 wrong move" : "\(n) wrong moves").tag(n)
                    }
                }
                Picker("Daily goal", selection: $settings.dailyGoal) {
                    ForEach(goals, id: \.self) { n in
                        Text(n == 0 ? "Off" : n == 1 ? "1 puzzle" : "\(n) puzzles").tag(n)
                    }
                }
            }

            Section("Chess engine") {
                Picker("Analysis strength", selection: $settings.engineStrength) {
                    ForEach(EngineStrength.all) { Text($0.name).tag($0.id) }
                }
                LabeledContent("Status") {
                    HStack {
                        Circle().fill(engine.isAvailable ? Color.green : Color.orange).frame(width: 8, height: 8)
                        Text(engine.status).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    TextField("Custom engine path (optional)", text: $settings.customEnginePath, prompt: Text("Bundled Stockfish"))
                    Button("Choose…") { chooseEngine() }
                    Button("Restart") { engine.start() }
                }
            }

            Section("Pop-up schedule") {
                Picker("Show a puzzle automatically", selection: $settings.puzzlesPerDay) {
                    ForEach(frequencies, id: \.self) { n in
                        Text(n == 0 ? "Never (only when I click the icon)" : n == 1 ? "Once a day" : "\(n) times a day").tag(n)
                    }
                }
                HStack {
                    Picker("Between", selection: $settings.activeFromHour) {
                        ForEach(0..<24, id: \.self) { Text(hourLabel($0)).tag($0) }
                    }
                    Picker("and", selection: $settings.activeToHour) {
                        ForEach(1...24, id: \.self) { Text(hourLabel($0)).tag($0) }
                    }
                }
                .disabled(settings.puzzlesPerDay == 0)
                if let next = scheduler.nextFire, settings.puzzlesPerDay > 0 {
                    LabeledContent("Next puzzle") {
                        Text(next, format: .dateTime.weekday().hour().minute()).foregroundStyle(.secondary)
                    }
                }
            }
            .onChange(of: settings.puzzlesPerDay) { scheduler.reschedule() }
            .onChange(of: settings.activeFromHour) { scheduler.reschedule() }
            .onChange(of: settings.activeToHour) { scheduler.reschedule() }

            Section("Appearance") {
                Picker("Board", selection: $settings.boardTheme) {
                    ForEach(BoardTheme.allCases) { Text($0.name).tag($0.rawValue) }
                }
                LabeledContent("Board size") {
                    HStack {
                        Slider(value: $settings.boardSize, in: AppSettings.boardSizeRange, step: 20)
                            .frame(width: 180)
                        Text(verbatim: "\(Int(settings.boardSize)) pt").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Toggle("Show coordinates", isOn: $settings.showCoordinates)
                Toggle("Sounds", isOn: $settings.sounds)
            }

            Section("General") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { settings.launchAtLogin = launchAtLogin }
                LabeledContent("Statistics") {
                    HStack {
                        Text("\(stats.solved) clean · \(stats.helped) hinted · \(stats.failed) missed · \(stats.skipped) skipped · \(stats.dayStreak)-day streak")
                            .foregroundStyle(.secondary)
                        Button("Reset") { confirmReset() }
                    }
                }
            }

            Section {
                Text("Puzzles from the Lichess open database (CC0). Analysis by Stockfish (GPLv3).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .tint(Ink.accent)
        // Taller than a laptop screen when fully expanded, so cap the height and let the form scroll.
        .frame(width: 520, height: min(860, (NSScreen.main?.visibleFrame.height ?? 800) - 80))
    }

    private var reviewCaption: String {
        let due = stats.reviewsDue
        let waiting = stats.history.records.values.filter { $0.due != nil }.count
        let schedule = "A missed puzzle returns after 1, 3, 7 and 21 days."
        if waiting == 0 { return schedule }
        return "\(schedule) \(due) due now, \(waiting - due) scheduled."
    }

    private var weakThemesCaption: String {
        let weak = stats.history.weakestThemes()
        guard !weak.isEmpty else { return "Once you've solved a few puzzles, the ones you miss most come up more often." }
        let list = weak.map { "\(Puzzle.label($0.theme)) \($0.stat.clean)/\($0.stat.total)" }.joined(separator: " · ")
        return "Needs work (clean solves): \(list)"
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Reset all statistics?"
        alert.informativeText = "This clears your results, rating, day streak, theme history and scheduled reviews. It can't be undone."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { stats.reset() }
    }

    private func hourLabel(_ h: Int) -> String {
        h == 24 ? "midnight" : String(format: "%02d:00", h)
    }

    private func chooseEngine() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.message = "Choose a UCI chess engine executable"
        if panel.runModal() == .OK, let url = panel.url {
            settings.customEnginePath = url.path
            engine.start()
        }
    }
}
