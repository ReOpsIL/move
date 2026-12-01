import Foundation
import SwiftUI
import ServiceManagement

struct PuzzleLevel: Identifiable, Hashable {
    let id: Int
    let name: String
    let range: ClosedRange<Int>
    var label: String { "\(name) (\(range.lowerBound)–\(range.upperBound == 3200 ? "2800+" : String(range.upperBound)))" }
    /// Starting rating for someone who picked this level.
    var seedRating: Double { Double(range.lowerBound + 150) }

    static let all: [PuzzleLevel] = [
        .init(id: 0, name: "Beginner", range: 600...1099),
        .init(id: 1, name: "Casual", range: 1100...1399),
        .init(id: 2, name: "Medium", range: 1400...1699),
        .init(id: 3, name: "Hard", range: 1700...1999),
        .init(id: 4, name: "Expert", range: 2000...2299),
        .init(id: 5, name: "Master", range: 2300...3200),
    ]
}

struct EngineStrength: Identifiable, Hashable {
    let id: Int
    let name: String
    let movetimeMs: Int

    static let all: [EngineStrength] = [
        .init(id: 0, name: "Quick (0.25s)", movetimeMs: 250),
        .init(id: 1, name: "Normal (0.6s)", movetimeMs: 600),
        .init(id: 2, name: "Strong (1.2s)", movetimeMs: 1200),
        .init(id: 3, name: "Deep (2.5s)", movetimeMs: 2500),
    ]
}

enum BoardTheme: Int, CaseIterable, Identifiable {
    case brown, green, blue, gray
    var id: Int { rawValue }
    var name: String { ["Wood", "Green", "Blue", "Slate"][rawValue] }
    var light: Color {
        switch self {
        case .brown: return Color(red: 0.94, green: 0.85, blue: 0.71)
        case .green: return Color(red: 0.93, green: 0.93, blue: 0.82)
        case .blue: return Color(red: 0.87, green: 0.89, blue: 0.90)
        case .gray: return Color(red: 0.86, green: 0.86, blue: 0.86)
        }
    }
    var dark: Color {
        switch self {
        case .brown: return Color(red: 0.71, green: 0.53, blue: 0.39)
        case .green: return Color(red: 0.46, green: 0.59, blue: 0.34)
        case .blue: return Color(red: 0.55, green: 0.64, blue: 0.68)
        case .gray: return Color(red: 0.55, green: 0.57, blue: 0.60)
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var level: Int { didSet { d.set(level, forKey: "level") } }
    @Published var engineStrength: Int { didSet { d.set(engineStrength, forKey: "engineStrength") } }
    /// 0 = never show automatically.
    @Published var puzzlesPerDay: Int { didSet { d.set(puzzlesPerDay, forKey: "puzzlesPerDay") } }
    @Published var activeFromHour: Int { didSet { d.set(activeFromHour, forKey: "activeFromHour") } }
    @Published var activeToHour: Int { didSet { d.set(activeToHour, forKey: "activeToHour") } }
    @Published var boardTheme: Int { didSet { d.set(boardTheme, forKey: "boardTheme") } }
    @Published var sounds: Bool { didSet { d.set(sounds, forKey: "sounds") } }
    @Published var showCoordinates: Bool { didSet { d.set(showCoordinates, forKey: "showCoordinates") } }
    @Published var acceptEngineAlternatives: Bool { didSet { d.set(acceptEngineAlternatives, forKey: "acceptEngineAlternatives") } }
    @Published var customEnginePath: String { didSet { d.set(customEnginePath, forKey: "customEnginePath") } }
    /// Side length of the board in points (the whole panel scales around it).
    @Published var boardSize: Double { didSet { d.set(boardSize, forKey: "boardSize") } }
    static let boardSizeRange: ClosedRange<Double> = 340...820

    // Learning
    /// Bring missed puzzles back after 1, 3, 7 and 21 days.
    @Published var reviewMissed: Bool { didSet { d.set(reviewMissed, forKey: "reviewMissed") } }
    /// Pick puzzles near the user's own rating instead of a fixed level.
    @Published var adaptiveLevel: Bool { didSet { d.set(adaptiveLevel, forKey: "adaptiveLevel") } }
    /// Prefer puzzles with themes the user misses most.
    @Published var focusWeakThemes: Bool { didSet { d.set(focusWeakThemes, forKey: "focusWeakThemes") } }
    /// After a wrong move, play the opponent's reply before taking it back.
    @Published var showRefutation: Bool { didSet { d.set(showRefutation, forKey: "showRefutation") } }
    /// Wrong moves allowed before the answer is shown. 0 = unlimited.
    @Published var maxMistakes: Int { didSet { d.set(maxMistakes, forKey: "maxMistakes") } }
    /// Puzzles to complete per day. 0 = no goal.
    @Published var dailyGoal: Int { didSet { d.set(dailyGoal, forKey: "dailyGoal") } }

    private init() {
        d.register(defaults: [
            "level": 2, "engineStrength": 1, "puzzlesPerDay": 4,
            "activeFromHour": 9, "activeToHour": 21, "boardTheme": 0,
            "sounds": true, "showCoordinates": true, "acceptEngineAlternatives": true,
            "customEnginePath": "", "boardSize": 400.0,
            "reviewMissed": true, "adaptiveLevel": true, "focusWeakThemes": true,
            "showRefutation": true, "maxMistakes": 3, "dailyGoal": 3,
        ])
        level = d.integer(forKey: "level")
        engineStrength = d.integer(forKey: "engineStrength")
        puzzlesPerDay = d.integer(forKey: "puzzlesPerDay")
        activeFromHour = d.integer(forKey: "activeFromHour")
        activeToHour = d.integer(forKey: "activeToHour")
        boardTheme = d.integer(forKey: "boardTheme")
        sounds = d.bool(forKey: "sounds")
        showCoordinates = d.bool(forKey: "showCoordinates")
        acceptEngineAlternatives = d.bool(forKey: "acceptEngineAlternatives")
        customEnginePath = d.string(forKey: "customEnginePath") ?? ""
        boardSize = min(max(d.double(forKey: "boardSize"), Self.boardSizeRange.lowerBound), Self.boardSizeRange.upperBound)
        reviewMissed = d.bool(forKey: "reviewMissed")
        adaptiveLevel = d.bool(forKey: "adaptiveLevel")
        focusWeakThemes = d.bool(forKey: "focusWeakThemes")
        showRefutation = d.bool(forKey: "showRefutation")
        maxMistakes = max(0, d.integer(forKey: "maxMistakes"))
        dailyGoal = max(0, d.integer(forKey: "dailyGoal"))
    }

    var puzzleLevel: PuzzleLevel { PuzzleLevel.all[max(0, min(level, PuzzleLevel.all.count - 1))] }
    var strength: EngineStrength { EngineStrength.all[max(0, min(engineStrength, EngineStrength.all.count - 1))] }
    var theme: BoardTheme { BoardTheme(rawValue: boardTheme) ?? .brown }

    /// The user's rating, or the chosen level's starting rating before any rated puzzle.
    func playerRating(_ stats: Stats) -> Int { Int((stats.rating ?? puzzleLevel.seedRating).rounded()) }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Launch at login change failed: \(error)")
            }
        }
    }
}
