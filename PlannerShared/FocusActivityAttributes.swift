import ActivityKit
import AppIntents
import Foundation

/// The Focus session on the Lock Screen and in the Dynamic Island: the task as an open arch,
/// filled as far as the work has gone, the time left, what comes next, Pause and Done (section 13).
nonisolated struct FocusActivityAttributes: ActivityAttributes, Sendable {
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        /// What the number counts down: the round or break under way, or the task.
        var timerInterval: ClosedRange<Date>
        /// The task's whole length laid on the clock while the work runs, so the arch fills by
        /// itself with no updates. Nil while paused or on a break: the arch then holds `fraction`.
        var taskInterval: ClosedRange<Date>?
        /// How far through the task, 0 to 1, when this state was made.
        var fraction: Double
        var isPaused: Bool
        var isBreakPhase: Bool
        var pausedRemainingSeconds: Int
        /// The number is a round's, not the task's.
        var isRound: Bool
        /// The task's time is up: only Done is left.
        var isTimeUp: Bool
        var nextTitle: String?
        var nextStartMinute: Int?
    }

    var taskID: String
    var taskTitle: String
    var iconName: String
    var colorToken: String
    /// When the task ends on the clock, in minutes after midnight, if it has a time.
    var endMinute: Int?
}

/// What the Live Activity's buttons ask of the session.
nonisolated enum FocusActivityCommand: Sendable {
    case togglePause
    case complete
}

/// The Live Activity's buttons run in the app's process, even when the app is closed, but this
/// file is also built into the widget extension, which cannot see the app's session. The app
/// hands its handler in here when it starts.
@MainActor
enum FocusActivityBridge {
    static var handler: ((FocusActivityCommand) -> Void)?
}

struct PauseFocusActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Pause or Resume Focus"
    static var description = IntentDescription("Pauses the Focus timer, or carries on with it.")
    static var isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run { FocusActivityBridge.handler?(.togglePause) }
        return .result()
    }
}

struct CompleteFocusActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Finish Focus"
    static var description = IntentDescription("Marks the task in Focus done and ends the session.")
    static var isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run { FocusActivityBridge.handler?(.complete) }
        return .result()
    }
}
