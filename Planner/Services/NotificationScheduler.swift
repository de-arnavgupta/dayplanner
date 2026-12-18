import Foundation
import Observation
import UserNotifications

@MainActor
@Observable
final class NotificationScheduler {
    static let shared = NotificationScheduler()

    var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private init() {}

    func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorizationStatus()
            return granted
        } catch {
            await refreshAuthorizationStatus()
            return false
        }
    }

    func syncNotifications(
        for tasks: [PlannerTask],
        morningPlanningEnabled: Bool,
        morningHour: Int = 8,
        morningMinute: Int = 0,
        overdueNudgeEnabled: Bool
    ) async {
        await refreshAuthorizationStatus()
        guard authorizationStatus == .authorized || authorizationStatus == .provisional else { return }

        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()

        let now = Date()
        for alert in Self.taskAlerts(for: tasks, now: now, fallbackWake: AppPreferences.shared.wakeMinuteOfDay) {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = .default
            // Time Sensitive only for a task starting now; the rest may wait for a Focus to end (B18).
            content.interruptionLevel = alert.isStart ? .timeSensitive : .active
            let trigger = UNCalendarNotificationTrigger(dateMatching: alert.when, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger))
        }

        if morningPlanningEnabled {
            var comps = DateComponents()
            comps.hour = morningHour
            comps.minute = morningMinute
            let content = UNMutableNotificationContent()
            content.title = "Plan today"
            content.body = "Open Today to give your tasks a time."
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
            try? await center.add(UNNotificationRequest(identifier: "planner-morning-planning", content: content, trigger: trigger))
        }

        if overdueNudgeEnabled,
           let reminder = Self.unfinishedReminder(for: tasks, now: now, fallbackBedtime: AppPreferences.shared.sleepMinuteOfDay) {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = "Open Today to move them or tick them off."
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.when, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "planner-unfinished-\(reminder.dayKey)", content: content, trigger: trigger))
        }
    }

    // MARK: - What to schedule

    /// One task alert, ready to hand to the system.
    struct TaskAlert: Equatable {
        let id: String
        let when: DateComponents
        let title: String
        let body: String
        /// The alert at the task's start, the only one marked Time Sensitive.
        let isStart: Bool
    }

    /// The task alerts still ahead over the next `days` days, soonest days first, at most `limit`
    /// of them: the system keeps 64 pending, and the morning and unfinished reminders need room.
    /// A week rather than two days, so alerts keep coming when the app is not opened (B18).
    static func taskAlerts(
        for tasks: [PlannerTask],
        now: Date,
        days: Int = 7,
        limit: Int = 48,
        fallbackWake: Int = 450,
        calendar: Calendar = .current
    ) -> [TaskAlert] {
        let currentMinute = DayKeyFormatter.minuteOfDay(from: now, calendar: calendar)
        var alerts: [TaskAlert] = []
        for dayOffset in 0..<days where alerts.count < limit {
            guard let targetDate = calendar.date(byAdding: .day, value: dayOffset, to: now) else { continue }
            let dayKey = DayKeyFormatter.string(from: targetDate, calendar: calendar)
            let dayBlocks = TimelineLayoutEngine.dayBlocks(from: tasks, on: targetDate, calendar: calendar)
                .sorted { $0.startMinute < $1.startMinute }

            // All-day tasks alert once, at the time chosen or at that day's Wake Up (MED-4.5).
            let wake = SpatialDragCoordinator.dayWindow(
                in: TimelineLayoutEngine.buildSlots(blocks: dayBlocks, includeGaps: false),
                draggedTaskID: nil,
                fallbackWake: fallbackWake,
                fallbackSleep: 1440
            ).wake
            for task in tasks where alerts.count < limit
                && task.isAllDay && task.allDayAlertOn && !task.isExternal && !task.isBookendAnchor
                && task.occurs(on: targetDate, calendar: calendar) && !task.isCompleted(on: dayKey) {
                let minute = min(1439, max(0, task.allDayAlertMinute ?? wake))
                if dayOffset == 0 && minute <= currentMinute { continue }
                var comps = calendar.dateComponents([.year, .month, .day], from: targetDate)
                comps.hour = minute / 60
                comps.minute = minute % 60
                comps.second = 0
                alerts.append(TaskAlert(
                    id: "task-\(task.id.uuidString)-\(dayKey)-allday",
                    when: comps,
                    title: task.title,
                    body: "Today, all day",
                    isStart: false
                ))
            }

            for block in dayBlocks where !block.isCompleted && !block.isBookendAnchor && !block.isExternal {
                let matchingTask = tasks.first { $0.id == block.taskID }
                var offsets = matchingTask?.alertOffsets ?? [0]
                if matchingTask?.alertAtEnd == true {
                    offsets.append(block.durationMinutes)
                }

                for offset in Set(offsets).sorted() where alerts.count < limit {
                    let triggerMinute = block.startMinute + offset
                    guard triggerMinute >= 0 && triggerMinute < 1440 else { continue }
                    if dayOffset == 0 && triggerMinute <= currentMinute { continue }

                    var comps = calendar.dateComponents([.year, .month, .day], from: targetDate)
                    comps.hour = triggerMinute / 60
                    comps.minute = triggerMinute % 60
                    comps.second = 0

                    let isEnd = offset == block.durationMinutes && offset != 0
                    alerts.append(TaskAlert(
                        id: "task-\(block.taskID.uuidString)-\(dayKey)-\(offset)",
                        when: comps,
                        title: isEnd ? "Time's up: \(block.title)" : block.title,
                        body: isEnd
                            ? "Open Today to tick it off or move it."
                            : (offset == 0 ? "Starts now, for \(DayKeyFormatter.formatDuration(minutes: block.durationMinutes))" : "Starts in \(abs(offset)) min"),
                        isStart: offset == 0
                    ))
                }
            }
        }
        return alerts
    }

    /// One reminder an hour before today's Bedtime about the tasks from today that will be over and
    /// not done by then. It points to Today, where they are: Catch Up lists only earlier days (B8).
    /// Nil when there are none, or the hour has passed.
    static func unfinishedReminder(
        for tasks: [PlannerTask],
        now: Date,
        fallbackBedtime: Int,
        calendar: Calendar = .current
    ) -> (when: DateComponents, title: String, dayKey: String)? {
        let blocks = TimelineLayoutEngine.dayBlocks(from: tasks, on: now, calendar: calendar)
        let window = SpatialDragCoordinator.dayWindow(
            in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
            draggedTaskID: nil,
            fallbackWake: AppPreferences.shared.wakeMinuteOfDay,
            fallbackSleep: fallbackBedtime
        )
        // A Bedtime after midnight counts as the end of the day.
        let bedtime = window.sleep > window.wake ? window.sleep : 1440
        let minute = bedtime - 60
        guard minute > DayKeyFormatter.minuteOfDay(from: now, calendar: calendar) else { return nil }
        let count = blocks.filter { !$0.isCompleted && !$0.isBookendAnchor && !$0.isExternal && $0.endMinute <= minute }.count
        guard count > 0 else { return nil }
        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = minute / 60
        comps.minute = minute % 60
        comps.second = 0
        let title = count == 1 ? "1 task from today is not done" : "\(count) tasks from today are not done"
        return (comps, title, DayKeyFormatter.string(from: now, calendar: calendar))
    }
}
