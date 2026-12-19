import ActivityKit
import Foundation

/// Puts the Focus session on the Lock Screen and in the Dynamic Island, only when Focus starts
/// (R20), and keeps it in step with the session.
@MainActor
final class FocusLiveActivityManager {
    static let shared = FocusLiveActivityManager()

    private var currentActivity: Activity<FocusActivityAttributes>?

    private init() {}

    func start(task: PlannerTask, session: FocusSession, now: Date = Date()) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        endAll()

        let attributes = FocusActivityAttributes(
            taskID: task.id.uuidString,
            taskTitle: task.title,
            iconName: task.iconName,
            colorToken: task.colorToken,
            endMinute: task.startMinuteOfDay.map { ($0 + task.durationMinutes) % 1440 }
        )
        let (state, staleDate) = Self.contentState(for: session, now: now)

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

    func update(session: FocusSession, now: Date = Date()) {
        // After a relaunch the timer on the Lock Screen is still there, though not yet known here.
        guard let activity = currentActivity ?? Activity<FocusActivityAttributes>.activities.first else { return }
        let (state, staleDate) = Self.contentState(for: session, now: now)
        Task {
            await activity.update(.init(state: state, staleDate: staleDate))
        }
    }

    /// The activity reads the same deadlines as the app, so the two never disagree. It goes stale
    /// when the task's time is up, and then offers only Done.
    static func contentState(
        for session: FocusSession,
        now: Date = Date()
    ) -> (FocusActivityAttributes.ContentState, Date?) {
        let shown = session.shown
        let remaining = shown.remainingSeconds(at: now)
        let end = shown.endDate ?? now.addingTimeInterval(TimeInterval(max(1, remaining)))

        // While the work runs, the task's whole length is laid on the clock, ending when the work
        // left runs out, so the arch fills by itself.
        var taskInterval: ClosedRange<Date>?
        if !session.isBreak, let taskEnd = session.task.endDate {
            let start = taskEnd.addingTimeInterval(-TimeInterval(session.taskSeconds))
            taskInterval = start...max(start.addingTimeInterval(1), taskEnd)
        }

        let next = nextTask(after: session, now: now)
        let state = FocusActivityAttributes.ContentState(
            timerInterval: now...max(now, end),
            taskInterval: taskInterval,
            fraction: session.taskFraction(at: now),
            isPaused: !session.isRunning,
            isBreakPhase: session.isBreak,
            pausedRemainingSeconds: remaining,
            isRound: session.phase != nil && !session.isBreak,
            isTimeUp: session.isTimeUp(at: now),
            nextTitle: next?.title,
            nextStartMinute: next?.startMinute
        )
        return (state, session.isBreak ? nil : session.task.endDate)
    }

    /// The next task today after the one in Focus, not done.
    private static func nextTask(after session: FocusSession, now: Date) -> WidgetTaskItem? {
        guard let snapshot = WidgetSnapshotStore.loadLive() else { return nil }
        let minute = WidgetDaySnapshot.minute(of: now)
        return snapshot.notOver(at: now).first {
            $0.id != session.taskID && !$0.isCompleted && ($0.startMinute ?? 0) > minute
        }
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
