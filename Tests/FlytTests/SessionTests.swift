import Foundation
import Testing
@testable import Flyt

struct SessionTests {
    let start = Date(timeIntervalSince1970: 0)

    @Test func testPreferencesUpgradeAndRoundTrip() throws {
        let saved = Data("""
            {"focus":15,"shortBreak":3,"longBreak":20,"rounds":2,"autoBreak":true,"autoFocus":true,"completionSound":"bowl"}
            """.utf8)
        var preferences = try JSONDecoder().decode(Preferences.self, from: saved)
        #expect(preferences.focus == 15)
        #expect(preferences.flowName == "Flow")
        #expect(preferences.shortBreak == 3)
        #expect(preferences.longBreak == 20)
        #expect(preferences.rounds == 2)
        #expect(preferences.autoBreak)
        #expect(preferences.autoFocus)
        #expect(preferences.playCompletionSound)
        #expect(preferences.flowSound == .bowl)
        #expect(preferences.breakSound == .bowl)
        #expect(preferences.completionVolume == 1)
        #expect(preferences.showWindowAtLaunch)
        #expect(preferences.resetCycleAtLaunch)
        #expect(!preferences.startTimerAtLaunch)
        #expect(preferences.theme == .system)
        #expect(preferences.showColoredBreakIcon)

        preferences.playCompletionSound = false
        preferences.flowName = "Write a draft"
        preferences.flowSound = .bell
        preferences.completionVolume = 0.4
        preferences.showWindowAtLaunch = false
        preferences.resetCycleAtLaunch = false
        preferences.startTimerAtLaunch = true
        preferences.theme = .dark
        preferences.showColoredBreakIcon = false
        let updated = try JSONEncoder().encode(preferences)
        #expect(try JSONDecoder().decode(Preferences.self, from: updated) == preferences)
    }

    @Test func testDisplayedPhaseAndCountdown() {
        let preferences = Preferences()
        var session = Session(preferences)
        #expect(session.phaseName == "Flow")
        session.toggle(at: start)
        #expect(session.timeText(at: start + 1.2) == "24:59")
        #expect(session.advance(to: start + 1500, preferences: preferences) == .focus)
        #expect(session.phaseName == "Break")
        #expect(session.timeText(at: start + 1500) == "05:00")
        session.toggle(at: start + 1500)
        #expect(session.advance(to: start + 1800, preferences: preferences) == .rest)
    }

    @Test func testPauseResumeAndManualBreak() {
        let p = Preferences()
        var s = Session(p)
        s.toggle(at: start)
        s.toggle(at: start + 10)
        #expect(s.remaining(at: start + 90) == 1490)
        s.toggle(at: start + 90)
        s.advance(to: start + 1581, preferences: p)
        #expect(s.phase == .rest)
        #expect(s.index == 0)
        #expect(s.deadline == nil)
        #expect(s.remaining(at: start + 1581) == 300)
    }

    @Test func testAutomaticCycleAcrossSleepAndLongBreak() {
        var p = Preferences()
        p.autoFocus = true
        p.autoBreak = true
        var s = Session(p)
        s.toggle(at: start)
        let longBreak = start + (25 * 4 + 5 * 3) * 60
        #expect(s.advance(to: longBreak + 12, preferences: p) == .focus)
        #expect(s.phase == .rest)
        #expect(s.index == 3)
        #expect(s.remaining(at: longBreak + 12) == 1788)
        s.advance(to: longBreak + 1800, preferences: p)
        #expect(s.phase == .focus)
        #expect(s.index == 0)
        #expect(s.duration == 1500)
    }

    @MainActor
    @Test func testLaunchRestoresPausedBreakOrResetsCycle() throws {
        let suite = "FlytTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var preferences = Preferences()
        preferences.resetCycleAtLaunch = false
        defaults.set(try JSONEncoder().encode(preferences), forKey: "preferences")
        var session = Session(preferences)
        session.step(forward: true, preferences: preferences)
        session.toggle(at: start)
        session.suspend(at: start + 30, preferences: preferences)
        defaults.set(try JSONEncoder().encode(session), forKey: "session")

        let restored = TimerModel(defaults: defaults)
        #expect(restored.session.phase == .rest)
        #expect(restored.session.deadline == nil)
        #expect(restored.session.remaining(at: start) == 270)
        restored.toggle()
        #expect(restored.session.deadline != nil)
        restored.suspend()

        restored.preferences.resetCycleAtLaunch = true
        let reset = TimerModel(defaults: defaults)
        #expect(reset.session.phase == .focus)
        #expect(reset.session.index == 0)
        #expect(reset.session.deadline == nil)
        #expect(reset.session.remaining(at: start) == 1500)
    }

    @Test func testBackAndPreferencesDuringCycle() {
        var p = Preferences()
        var s = Session(p)
        s.toggle(at: start)
        p.rounds = 1
        p.focus = 1
        s.configure(p)
        #expect(s.duration == 1500)
        s.step(forward: true, preferences: p)
        #expect(s.duration == 300)
        s.step(forward: false, preferences: p)
        #expect(s.duration == 60)
        s.step(forward: true, preferences: p)
        #expect(s.duration == 1800)
    }
}
