import Foundation
import Observation
import SwiftData
import UIKit

/// What a Focus timer does, named by what happens (MIN-9.1).
enum FocusMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case untilEnd
    case twentyFive
    case fifty

    var id: String { rawValue }

    var name: String {
        switch self {
        case .untilEnd: "Until the Task Ends"
        case .twentyFive: "25 Minutes, Then a Break"
        case .fifty: "50 Minutes, Then a Break"
        }
    }

    /// A round's length in minutes; none when the timer runs to the task's end.
    var roundMinutes: Int? {
        switch self {
        case .untilEnd: nil
        case .twentyFive: 25
        case .fifty: 50
        }
    }

    var breakMinutes: Int {
        switch self {
        case .untilEnd: 0
        case .twentyFive: 5
        case .fifty: 10
        }
    }
}

/// One focus session. One timer, measured against the task (B15): `task` is the work left in the
/// task, and the arch and the number always read from it. In a mode with breaks, `phase` is the
/// round or break under way; a round never runs past the task's end.
nonisolated struct FocusSession: Codable, Equatable, Sendable {
    let taskID: UUID
    let dayKey: String
    /// The task's whole length: what the arch measures.
    var taskSeconds: Int
    var mode: FocusMode
    /// Work left in the task. Runs while working; stops on pause and through a break.
    var task: FocusCountdown
    /// The round or break under way, in a mode with breaks.
    var phase: FocusCountdown?
    var isBreak = false

    init(taskID: UUID, dayKey: String, taskSeconds: Int, secondsLeft: Int, mode: FocusMode, now: Date) {
        self.taskID = taskID
        self.dayKey = dayKey
        self.taskSeconds = max(60, taskSeconds)
        self.mode = mode
        task = FocusCountdown(seconds: secondsLeft, startingAt: now)
        phase = Self.round(for: mode, workLeft: secondsLeft, now: now)
    }

    private static func round(for mode: FocusMode, workLeft: Int, now: Date) -> FocusCountdown? {
        mode.roundMinutes.map { FocusCountdown(seconds: min($0 * 60, workLeft), startingAt: now) }
    }

    /// What the number counts down: the round or break, or the task itself.
    var shown: FocusCountdown { phase ?? task }

    var isRunning: Bool { shown.isRunning }

    func isTimeUp(at now: Date) -> Bool { task.isFinished(at: now) }

    /// How far through the task, 0 to 1: a task a third done starts a third full.
    func taskFraction(at now: Date) -> Double {
        min(1, max(0, 1 - task.remaining(at: now) / Double(taskSeconds)))
    }

    /// Where on the task the round under way ends, 0 to 1: a notch on the arch, so the number's
    /// target can be seen. None in a break or without rounds.
    func roundEndFraction(at now: Date) -> Double? {
        guard let phase, !isBreak else { return nil }
        let workAfterRound = task.remaining(at: now) - phase.remaining(at: now)
        guard workAfterRound > 0.5 else { return nil }
        return min(1, max(0, 1 - workAfterRound / Double(taskSeconds)))
    }

    /// The word over the number follows what the timer is doing.
    func label(at now: Date) -> String {
        if isTimeUp(at: now) { return "Time's Up" }
        if !isRunning { return "Paused" }
        return isBreak ? "Break" : "Focusing"
    }

    mutating func pause(at now: Date) {
        task.pause(at: now)
        phase?.pause(at: now)
    }

    mutating func resume(at now: Date) {
        if !isBreak { task.resume(at: now) }
        phase?.resume(at: now)
    }

    /// A new mode starts a fresh round from the work left; paused stays paused.
    mutating func setMode(_ newMode: FocusMode, at now: Date) {
        let wasRunning = isRunning
        if isBreak { task.resume(at: now) }
        mode = newMode
        isBreak = false
        let left = Int(task.remaining(at: now).rounded(.up))
        phase = Self.round(for: newMode, workLeft: left, now: now)
        if !wasRunning { pause(at: now) }
    }

    /// Time's up and the work isn't: more time on the task, and a fresh round.
    mutating func addTime(minutes: Int, at now: Date) {
        taskSeconds += minutes * 60
        task = FocusCountdown(seconds: minutes * 60, startingAt: now)
        isBreak = false
        phase = Self.round(for: mode, workLeft: minutes * 60, now: now)
    }

    /// Moves on through every round and break that has ended by `now`, at the moment each ended,
    /// so time away from the app is counted as it happened. True when a bell is due.
    @discardableResult
    mutating func advance(to now: Date) -> Bool {
        var rang = false
        while true {
            if !isBreak, task.isRunning, task.isFinished(at: now) {
                // The task's time is up: everything stops.
                let end = task.endDate ?? now
                task.pause(at: end)
                phase?.pause(at: end)
                return true
            }
            guard let current = phase, current.isRunning, current.isFinished(at: now), let end = current.endDate else {
                return rang
            }
            rang = true
            if isBreak {
                // The break is over: back to work, from when it ended.
                isBreak = false
                task.resume(at: end)
                let left = Int(task.remaining(at: end).rounded(.up))
                phase = Self.round(for: mode, workLeft: left, now: end)
            } else {
                // A round is over: a break, from when it ended.
                task.pause(at: end)
                isBreak = true
                phase = FocusCountdown(seconds: mode.breakMinutes * 60, startingAt: end)
            }
        }
    }

    /// When the next round, break or the task ends, if the timer is running.
    var nextDeadline: Date? {
        [task.endDate, phase?.endDate].compactMap { $0 }.min()
    }
}

/// The session now under way, kept while Focus is closed: it runs on in the Now bar, the dial's
/// centre and the Lock Screen, and any of them opens it again (MED-9.1). Saved, so a session
/// outlives the app being closed.
@MainActor
@Observable
final class FocusSessionStore {
    static let shared = FocusSessionStore(defaults: launchDefaults)

    /// Where the session is kept. A sample day's session is kept apart and thrown away, so it
    /// never turns up on a real launch.
    private static var launchDefaults: UserDefaults {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-demo") }) {
            let name = "demo-focus-session"
            UserDefaults.standard.removePersistentDomain(forName: name)
            if let scratch = UserDefaults(suiteName: name) { return scratch }
        }
        #endif
        return .standard
    }

    private(set) var session: FocusSession? {
        didSet { save() }
    }
    /// Focus is on screen.
    var isPresented = false

    @ObservationIgnored private var bell: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "focusSession"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(FocusSession.self, from: data),
           saved.dayKey == DayKeyFormatter.string(from: Date()) {
            // A session left from an earlier day is not brought back.
            session = saved
            check()
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }

    /// Opens Focus on a task: the session under way if it is this task's, else a new one.
    func open(_ task: PlannerTask, mode: FocusMode = .untilEnd, present: Bool = true, now: Date = Date()) {
        if session?.taskID != task.id {
            let dayKey = DayKeyFormatter.string(from: now)
            session = FocusSession(
                taskID: task.id,
                dayKey: dayKey,
                taskSeconds: max(1, task.durationMinutes) * 60,
                secondsLeft: FocusTimerView.fullBlockSeconds(
                    startMinute: task.startMinuteOfDay,
                    durationMinutes: task.durationMinutes,
                    isToday: true,
                    nowSecond: DayKeyFormatter.secondOfDay(from: now)
                ),
                mode: mode,
                now: now
            )
            if let session {
                FocusLiveActivityManager.shared.start(task: task, session: session, now: now)
            }
            scheduleBell()
        }
        if present { isPresented = true }
    }

    func togglePause(now: Date = Date()) {
        guard var current = session else { return }
        if current.isRunning { current.pause(at: now) } else { current.resume(at: now) }
        session = current
        changed()
    }

    func setMode(_ mode: FocusMode, now: Date = Date()) {
        guard var current = session, current.mode != mode else { return }
        current.setMode(mode, at: now)
        session = current
        changed()
    }

    func addTime(minutes: Int, now: Date = Date()) {
        guard var current = session else { return }
        current.addTime(minutes: minutes, at: now)
        session = current
        changed()
    }

    /// Stops the session and takes the timer off the Lock Screen.
    func end() {
        bell?.cancel()
        session = nil
        isPresented = false
        FocusLiveActivityManager.shared.endAll()
    }

    /// Catches up with rounds, breaks or the task's end that passed, ringing once if any did.
    /// Called on a timer, and when the app comes back.
    func check(now: Date = Date()) {
        guard var current = session else { return }
        if current.advance(to: now) {
            session = current
            AudioHapticEngine.shared.playFocusBell()
            FocusLiveActivityManager.shared.update(session: current, now: now)
        }
        scheduleBell()
    }

    private func changed() {
        guard let session else { return }
        FocusLiveActivityManager.shared.update(session: session)
        scheduleBell()
    }

    /// The Live Activity's buttons, run in the app's process even while it is closed: Pause or
    /// Resume, and Done, which ticks the task off for the session's day and ends the session.
    func perform(_ command: FocusActivityCommand, in context: ModelContext, now: Date = Date()) {
        guard let current = session else {
            FocusLiveActivityManager.shared.endAll()
            return
        }
        switch command {
        case .togglePause:
            if !current.isTimeUp(at: now) { togglePause(now: now) }
        case .complete:
            let id = current.taskID
            let descriptor = FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.id == id })
            if let task = try? context.fetch(descriptor).first, !task.isCompleted(on: current.dayKey) {
                task.toggleCompleted(on: current.dayKey)
                try? context.save()
                WidgetSnapshotStore.markCompleted(id)
            }
            end()
        }
    }

    /// Sleeps until the next round, break or end, then rings. A sleep doesn't run while the app is
    /// suspended; `check()` on return catches up.
    private func scheduleBell() {
        bell?.cancel()
        guard let deadline = session?.nextDeadline else { return }
        bell = Task { [weak self] in
            let wait = max(0, deadline.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    private func save() {
        if let session, let data = try? JSONEncoder().encode(session) {
            defaults.set(data, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }
}
