import AppKit
import SwiftUI

@MainActor
final class TimerModel: ObservableObject {
    private let defaults: UserDefaults
    @Published private(set) var session: Session {
        didSet { defaults.set(try? JSONEncoder().encode(session), forKey: "session") }
    }
    @Published var preferences: Preferences {
        didSet {
            if preferences.focus != oldValue.focus || preferences.shortBreak != oldValue.shortBreak
                || preferences.longBreak != oldValue.longBreak || preferences.rounds != oldValue.rounds {
                session.configure(preferences)
            }
            defaults.set(try? JSONEncoder().encode(preferences), forKey: "preferences")
        }
    }
    private var alarm: Timer?
    private var sound: NSSound?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: "preferences")
            .flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) }
        let settings = saved ?? Preferences()
        preferences = settings
        if !settings.resetCycleAtLaunch,
           let data = defaults.data(forKey: "session"),
           var restored = try? JSONDecoder().decode(Session.self, from: data) {
            restored.suspend(at: Date(), preferences: settings)
            session = restored
        } else {
            session = Session(settings)
        }
        defaults.set(try? JSONEncoder().encode(session), forKey: "session")
    }

    func toggle() {
        let now = Date()
        advance(to: now)
        session.toggle(at: now)
        schedule()
    }

    func setRunning(_ running: Bool) {
        let now = Date()
        if (currentSession(at: now).deadline != nil) != running {
            session.toggle(at: now)
            schedule()
        }
    }

    func currentSession(at now: Date) -> Session {
        if let deadline = session.deadline, deadline <= now {
            advance(to: now)
            schedule()
        }
        return session
    }

    func step(forward: Bool) {
        advance(to: Date())
        session.step(forward: forward, preferences: preferences)
        schedule()
    }

    func reset() {
        session = Session(preferences)
        schedule()
    }

    func refresh() {
        advance(to: Date())
        schedule()
    }

    func suspend() {
        session.suspend(at: Date(), preferences: preferences)
        alarm?.invalidate()
    }

    private func advance(to now: Date) {
        guard let deadline = session.deadline, deadline <= now else { return }
        let completedPhase = session.advance(to: now, preferences: preferences)
        if let completedPhase, preferences.playCompletionSound {
            playSound(completedPhase == .focus ? preferences.flowSound : preferences.breakSound)
        }
    }

    func playSound(_ selection: CompletionSound) {
        sound?.stop()
        guard preferences.completionVolume > 0 else { return }
        let name = selection.rawValue
        let url = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Assets")
            ?? Bundle.module.url(forResource: name, withExtension: "wav", subdirectory: "Assets")
        sound = url.flatMap { NSSound(contentsOf: $0, byReference: true) }
        sound?.volume = Float(preferences.completionVolume)
        sound?.play()
    }

    private func schedule() {
        alarm?.invalidate()
        guard let deadline = session.deadline else { return }
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        alarm = timer
    }
}
