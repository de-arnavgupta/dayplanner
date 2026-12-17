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
        guard let activity = currentActivity else { return }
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

    func endAll() {
        Task {
            for activity in Activity<FocusActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        currentActivity = nil
    }
}
