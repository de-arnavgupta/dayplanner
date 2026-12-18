import ActivityKit
import Foundation

@MainActor
final class FocusLiveActivityManager {
    static let shared = FocusLiveActivityManager()

    private var currentActivity: Activity<FocusActivityAttributes>?

    private init() {}

    func start(task: PlannerTask, countdown: FocusCountdown, isBreakPhase: Bool = false) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        endAll()

        let attributes = FocusActivityAttributes(
            taskID: task.id.uuidString,
            taskTitle: task.title,
            iconName: task.iconName,
            colorToken: task.colorToken
        )
        let (state, staleDate) = Self.contentState(for: countdown, isBreakPhase: isBreakPhase)

        do {
            currentActivity = try Activity.request(
                attributes: attributes,
                content: .init(state: state, staleDate: staleDate),
                pushType: nil
            )
        } catch {
            // Gracefully ignore on unsupported targets or missing capability.
        }
    }

    func update(countdown: FocusCountdown, isBreakPhase: Bool) {
        // After a relaunch the timer on the Lock Screen is still there, though not yet known here.
        guard let activity = currentActivity ?? Activity<FocusActivityAttributes>.activities.first else { return }
        let (state, staleDate) = Self.contentState(for: countdown, isBreakPhase: isBreakPhase)
        Task {
            await activity.update(.init(state: state, staleDate: staleDate))
        }
    }

    /// The activity counts down to the same deadline as the app, so the two never disagree.
    private static func contentState(
        for countdown: FocusCountdown,
        isBreakPhase: Bool,
        now: Date = Date()
    ) -> (FocusActivityAttributes.ContentState, Date?) {
        let remaining = countdown.remainingSeconds(at: now)
        let end = countdown.endDate ?? now.addingTimeInterval(TimeInterval(max(1, remaining)))
        let state = FocusActivityAttributes.ContentState(
            timerInterval: now...max(now, end),
            isPaused: !countdown.isRunning,
            isBreakPhase: isBreakPhase,
            pausedRemainingSeconds: remaining
        )
        return (state, countdown.isRunning ? end : nil)
    }

    /// Ends the timers that are showing now. The list is taken here, before anything else can
    /// start: ending is asynchronous, and reading the list later also ended the timer `start`
    /// had just put up, 22 ms after it appeared (B3).
    func endAll() {
        let showing = Activity<FocusActivityAttributes>.activities
        currentActivity = nil
        Task {
            for activity in showing {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
