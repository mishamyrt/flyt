import Foundation

enum CompletionSound: String, CaseIterable, Codable {
    case bell, bowl, glass
}

enum AppTheme: String, CaseIterable, Codable {
    case system, light, dark
}

struct Preferences: Codable, Equatable {
    var focus = 25
    var flowName = "Flow"
    var shortBreak = 5
    var longBreak = 30
    var rounds = 4
    var autoBreak = false
    var autoFocus = false
    var playCompletionSound = true
    var completionVolume = 1.0
    var flowSound = CompletionSound.bell
    var breakSound = CompletionSound.bell
    var showWindowAtLaunch = true
    var resetCycleAtLaunch = true
    var startTimerAtLaunch = false
    var theme = AppTheme.system
    var showColoredBreakIcon = true

    private enum LegacyKeys: String, CodingKey { case completionSound }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        focus = try values.decode(Int.self, forKey: .focus)
        flowName = try values.decodeIfPresent(String.self, forKey: .flowName) ?? flowName
        shortBreak = try values.decode(Int.self, forKey: .shortBreak)
        longBreak = try values.decode(Int.self, forKey: .longBreak)
        rounds = try values.decode(Int.self, forKey: .rounds)
        autoBreak = try values.decode(Bool.self, forKey: .autoBreak)
        autoFocus = try values.decode(Bool.self, forKey: .autoFocus)
        playCompletionSound = try values.decodeIfPresent(Bool.self, forKey: .playCompletionSound) ?? true
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        let previousSound = try legacy.decodeIfPresent(CompletionSound.self, forKey: .completionSound) ?? .bell
        completionVolume = min(1, max(0, try values.decodeIfPresent(Double.self, forKey: .completionVolume) ?? completionVolume))
        flowSound = try values.decodeIfPresent(CompletionSound.self, forKey: .flowSound) ?? previousSound
        breakSound = try values.decodeIfPresent(CompletionSound.self, forKey: .breakSound) ?? previousSound
        showWindowAtLaunch = try values.decodeIfPresent(Bool.self, forKey: .showWindowAtLaunch) ?? showWindowAtLaunch
        resetCycleAtLaunch = try values.decodeIfPresent(Bool.self, forKey: .resetCycleAtLaunch) ?? resetCycleAtLaunch
        startTimerAtLaunch = try values.decodeIfPresent(Bool.self, forKey: .startTimerAtLaunch) ?? startTimerAtLaunch
        theme = try values.decodeIfPresent(AppTheme.self, forKey: .theme) ?? theme
        showColoredBreakIcon = try values.decodeIfPresent(Bool.self, forKey: .showColoredBreakIcon) ?? showColoredBreakIcon
    }
}

struct Session: Codable {
    enum Phase: String, Codable { case focus, rest }

    private(set) var phase = Phase.focus
    private(set) var index = 0
    private(set) var rounds: Int
    private(set) var duration: TimeInterval
    private(set) var secondsAtPause: TimeInterval
    private(set) var deadline: Date?
    private(set) var started = false

    init(_ preferences: Preferences) {
        rounds = preferences.rounds
        duration = TimeInterval(preferences.focus * 60)
        secondsAtPause = duration
    }

    func remaining(at now: Date) -> TimeInterval {
        min(duration, max(0, deadline?.timeIntervalSince(now) ?? secondsAtPause))
    }

    var phaseName: String { phase == .focus ? "Flow" : "Break" }

    func timeText(at now: Date) -> String {
        let seconds = Int(ceil(remaining(at: now)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    mutating func toggle(at now: Date) {
        if deadline != nil {
            secondsAtPause = remaining(at: now)
            deadline = nil
        } else {
            deadline = now.addingTimeInterval(secondsAtPause)
            started = true
        }
    }

    mutating func configure(_ preferences: Preferences) {
        guard !started else { return }
        if phase == .focus && index == 0 { rounds = preferences.rounds }
        let minutes = phase == .focus ? preferences.focus
            : (index == rounds - 1 ? preferences.longBreak : preferences.shortBreak)
        duration = TimeInterval(minutes * 60)
        secondsAtPause = duration
    }

    mutating func step(forward: Bool, preferences: Preferences) {
        if phase == .rest {
            if forward { index = (index + 1) % rounds }
            phase = .focus
        } else {
            guard forward || index > 0 else { return }
            if !forward { index -= 1 }
            phase = .rest
        }
        started = false
        deadline = nil
        configure(preferences)
    }

    mutating func suspend(at now: Date, preferences: Preferences) {
        guard deadline != nil else { return }
        advance(to: now, preferences: preferences)
        if deadline != nil { toggle(at: now) }
    }

    @discardableResult
    mutating func advance(to now: Date, preferences: Preferences) -> Phase? {
        var completedPhase: Phase?
        while let boundary = deadline, boundary <= now {
            completedPhase = phase
            step(forward: true, preferences: preferences)
            if phase == .focus ? preferences.autoFocus : preferences.autoBreak {
                toggle(at: boundary)
            }
        }
        return completedPhase
    }
}
