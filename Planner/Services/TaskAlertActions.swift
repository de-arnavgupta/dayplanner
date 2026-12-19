import Foundation
import SwiftData
import UserNotifications

/// The buttons on a task's alert, held on the Lock Screen or pulled down on a banner (section 7.14,
/// MED-14.2): Done ticks it off without opening the app, In 10 Minutes brings the alert back and
/// moves nothing, Start Focus opens Focus on it. A tap on the alert opens the task (MED-14.3).
enum TaskAlertActions {
    /// A task's start, or a few minutes before it: Done, In 10 Minutes, Start Focus.
    static let startCategory = "task-start"
    /// A task's end: Done.
    static let endCategory = "task-end"
    /// An all-day task: Done, In 10 Minutes.
    static let allDayCategory = "task-allday"
    /// Tasks starting together: no buttons, a tap opens Today.
    static let groupCategory = "task-group"

    static let done = "done"
    static let snooze = "snooze"
    static let focus = "focus"

    /// Snoozed alerts are kept when the rest are rebuilt.
    static let snoozePrefix = "snooze-"
    static let snoozeMinutes = 10

    static func register() {
        let done = UNNotificationAction(
            identifier: done, title: "Done", options: [],
            icon: UNNotificationActionIcon(systemImageName: "checkmark.circle")
        )
        let snooze = UNNotificationAction(
            identifier: snooze, title: "In 10 Minutes", options: [],
            icon: UNNotificationActionIcon(systemImageName: "clock")
        )
        let focus = UNNotificationAction(
            identifier: focus, title: "Start Focus", options: [.foreground],
            icon: UNNotificationActionIcon(systemImageName: "timer")
        )
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: startCategory, actions: [done, snooze, focus], intentIdentifiers: []),
            UNNotificationCategory(identifier: endCategory, actions: [done], intentIdentifiers: []),
            UNNotificationCategory(identifier: allDayCategory, actions: [done, snooze], intentIdentifiers: []),
            UNNotificationCategory(identifier: groupCategory, actions: [], intentIdentifiers: []),
        ])
    }
}

/// Answers alerts. Done runs with the app in the background; Start Focus and a tap bring it up.
final class TaskAlertResponder: NSObject, UNUserNotificationCenterDelegate {
    static let shared = TaskAlertResponder()

    /// The app's tasks, handed in at launch.
    var container: ModelContainer?

    /// While the app is open nothing drops down: the Now bar and the dial's centre change instead,
    /// as Apple asks.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        []
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let content = response.notification.request.content
        let action = response.actionIdentifier
        let taskID = (content.userInfo["taskID"] as? String).flatMap(UUID.init(uuidString:))
        let dayKey = content.userInfo["dayKey"] as? String ?? DayKeyFormatter.string(from: Date())
        let title = content.title
        let body = content.body
        let category = content.categoryIdentifier
        let thread = content.threadIdentifier

        if action == TaskAlertActions.snooze {
            await Self.snooze(title: title, body: body, category: category, thread: thread, taskID: taskID, dayKey: dayKey)
            return
        }
        guard let taskID else { return }
        await MainActor.run {
            switch action {
            case TaskAlertActions.done:
                complete(taskID, on: dayKey)
            case TaskAlertActions.focus:
                if let task = task(taskID) { FocusSessionStore.shared.open(task) }
            case UNNotificationDefaultActionIdentifier:
                PendingIntentActionStore.shared.pendingAction = .openTask(taskID)
            default:
                break
            }
        }
    }

    // MARK: Actions

    private func task(_ id: UUID) -> PlannerTask? {
        guard let context = container?.mainContext else { return nil }
        return try? context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.id == id })).first
    }

    /// Ticks the task off for the alert's day, and takes back its other alerts for that day.
    private func complete(_ id: UUID, on dayKey: String) {
        guard let task = task(id), let context = container?.mainContext else { return }
        if !task.isCompleted(on: dayKey) {
            task.toggleCompleted(on: dayKey)
            try? context.save()
        }
        if dayKey == DayKeyFormatter.string(from: Date()) {
            WidgetSnapshotStore.markCompleted(id)
        }
        let prefix = "task-\(id.uuidString)-\(dayKey)"
        let snoozed = "\(TaskAlertActions.snoozePrefix)\(id.uuidString)-\(dayKey)"
        let center = UNUserNotificationCenter.current()
        Task {
            let pending = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(
                withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) || $0 == snoozed }
            )
        }
    }

    /// The same alert again in 10 minutes. The task stays where it is.
    private nonisolated static func snooze(
        title: String, body: String, category: String, thread: String, taskID: UUID?, dayKey: String
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        content.threadIdentifier = thread
        content.interruptionLevel = .timeSensitive
        if let taskID { content.userInfo = ["taskID": taskID.uuidString, "dayKey": dayKey] }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(TaskAlertActions.snoozeMinutes * 60), repeats: false)
        let id = "\(TaskAlertActions.snoozePrefix)\(taskID?.uuidString ?? UUID().uuidString)-\(dayKey)"
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
