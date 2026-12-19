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
            // No badge: the app has no count worth a red dot (section 7.14).
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await refreshAuthorizationStatus()
            return granted
        } catch {
            await refreshAuthorizationStatus()
            return false
        }
    }

    /// Permission is asked the first time a task with an alert is saved, when the reason is plain,
    /// not during setup (MED-2.2). Never asked again once answered.
    func requestAuthorizationIfNeeded(for task: PlannerTask) async {
        let wantsAlert = task.isAllDay
            ? task.allDayAlertOn
            : task.startMinuteOfDay != nil && (!task.alertOffsets.isEmpty || task.alertAtEnd)
        guard wantsAlert, !task.isBookendAnchor else { return }
        await refreshAuthorizationStatus()
        guard authorizationStatus == .notDetermined else { return }
        #if DEBUG
        // A sample day or a setup rehearsal never asks.
        guard !ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-demo") }) else { return }
        #endif
        _ = await requestAuthorization()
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
        // Everything is rebuilt from the tasks, except an alert snoozed with In 10 Minutes.
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { !$0.hasPrefix(TaskAlertActions.snoozePrefix) }
        )

        let now = Date()
        for alert in Self.taskAlerts(for: tasks, now: now, fallbackWake: AppPreferences.shared.wakeMinuteOfDay) {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = .default
            content.categoryIdentifier = alert.category
            // One stack per day on the Lock Screen.
            content.threadIdentifier = alert.dayKey
            content.userInfo = alert.userInfo
            // Time Sensitive only for a task starting now; the rest may wait for a Focus to end (B18).
            content.interruptionLevel = alert.isStart ? .timeSensitive : .active
            let trigger = UNCalendarNotificationTrigger(dateMatching: alert.when, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger))
        }

        if morningPlanningEnabled {
            for morning in Self.morningReminders(for: tasks, now: now, fallbackWake: AppPreferences.shared.wakeMinuteOfDay) {
                let content = UNMutableNotificationContent()
                content.title = morning.title
                content.body = morning.body
                content.sound = .default
                content.threadIdentifier = morning.dayKey
                let trigger = UNCalendarNotificationTrigger(dateMatching: morning.when, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: morning.id, content: content, trigger: trigger))
            }
        }

        if overdueNudgeEnabled,
           let reminder = Self.unfinishedReminder(for: tasks, now: now, fallbackBedtime: AppPreferences.shared.sleepMinuteOfDay) {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = "Open Today to move them or tick them off."
            content.sound = .default
            content.threadIdentifier = reminder.dayKey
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
        /// The task it is about; none for tasks starting together, shown as one.
        var taskID: UUID? = nil
        var dayKey: String = ""
        /// Which buttons it offers (`TaskAlertActions`).
        var category: String = TaskAlertActions.startCategory

        var userInfo: [String: String] {
            guard let taskID else { return ["dayKey": dayKey] }
            return ["taskID": taskID.uuidString, "dayKey": dayKey]
        }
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
                    isStart: false,
                    taskID: task.id,
                    dayKey: dayKey,
                    category: TaskAlertActions.allDayCategory
                ))
            }

            var dayAlerts: [TaskAlert] = []

            for block in dayBlocks where !block.isCompleted && !block.isBookendAnchor && !block.isExternal {
                let matchingTask = tasks.first { $0.id == block.taskID }
                var offsets = matchingTask?.alertOffsets ?? [0]
                if matchingTask?.alertAtEnd == true {
                    offsets.append(block.durationMinutes)
                }

                for offset in Set(offsets).sorted() {
                    let triggerMinute = block.startMinute + offset
                    guard triggerMinute >= 0 && triggerMinute < 1440 else { continue }
                    if dayOffset == 0 && triggerMinute <= currentMinute { continue }

                    var comps = calendar.dateComponents([.year, .month, .day], from: targetDate)
                    comps.hour = triggerMinute / 60
                    comps.minute = triggerMinute % 60
                    comps.second = 0

                    let isEnd = offset == block.durationMinutes && offset != 0
                    let body: String
                    if isEnd {
                        body = "Open Today to tick it off or move it."
                    } else if offset == 0 {
                        body = Self.startBody(for: block, among: dayBlocks)
                    } else {
                        body = "Starts in \(abs(offset)) min"
                    }
                    dayAlerts.append(TaskAlert(
                        id: "task-\(block.taskID.uuidString)-\(dayKey)-\(offset)",
                        when: comps,
                        title: isEnd ? "Time's up: \(block.title)" : block.title,
                        body: body,
                        isStart: offset == 0,
                        taskID: block.taskID,
                        dayKey: dayKey,
                        category: isEnd ? TaskAlertActions.endCategory : TaskAlertActions.startCategory
                    ))
                }
            }

            for alert in Self.groupedStarts(dayAlerts, dayKey: dayKey) where alerts.count < limit {
                alerts.append(alert)
            }
        }
        return alerts
    }

    /// "17:00 to 18:30. Next: Gym at 19:00." The next is the next task that day still to start.
    static func startBody(for block: TimelineRenderBlock, among dayBlocks: [TimelineRenderBlock]) -> String {
        let span = "\(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute)) to \(DayKeyFormatter.formatTime(minuteOfDay: (block.startMinute + block.durationMinutes) % 1440))"
        let next = dayBlocks
            .filter { $0.startMinute > block.startMinute && !$0.isBookendAnchor && !$0.isCompleted && $0.taskID != block.taskID }
            .min { $0.startMinute < $1.startMinute }
        guard let next else { return "\(span)." }
        return "\(span). Next: \(next.title) at \(DayKeyFormatter.formatTime(minuteOfDay: next.startMinute))."
    }

    /// Tasks starting in the same minute arrive as one alert, which opens Today (section 7.14).
    static func groupedStarts(_ alerts: [TaskAlert], dayKey: String) -> [TaskAlert] {
        var result: [TaskAlert] = []
        var starts: [String: [TaskAlert]] = [:]
        func key(_ alert: TaskAlert) -> String { "\(alert.when.hour ?? 0):\(alert.when.minute ?? 0)" }
        for alert in alerts where alert.isStart { starts[key(alert), default: []].append(alert) }
        var done: Set<String> = []
        for alert in alerts {
            guard alert.isStart, let group = starts[key(alert)], group.count > 1 else {
                result.append(alert)
                continue
            }
            guard done.insert(key(alert)).inserted else { continue }
            let titles = group.map(\.title)
            result.append(TaskAlert(
                id: "group-\(dayKey)-\(key(alert))",
                when: alert.when,
                title: ListFormatter.localizedString(byJoining: titles),
                body: titles.count == 2 ? "Both start now." : "All \(titles.count) start now.",
                isStart: true,
                taskID: nil,
                dayKey: dayKey,
                category: TaskAlertActions.groupCategory
            ))
        }
        return result
    }

    /// "Plan your day" at each day's Wake Up for the week ahead, with what that day holds.
    static func morningReminders(
        for tasks: [PlannerTask],
        now: Date,
        days: Int = 7,
        fallbackWake: Int,
        calendar: Calendar = .current
    ) -> [TaskAlert] {
        let currentMinute = DayKeyFormatter.minuteOfDay(from: now, calendar: calendar)
        var reminders: [TaskAlert] = []
        for dayOffset in 0..<days {
            guard let date = calendar.date(byAdding: .day, value: dayOffset, to: now) else { continue }
            let dayKey = DayKeyFormatter.string(from: date, calendar: calendar)
            let blocks = TimelineLayoutEngine.dayBlocks(from: tasks, on: date, calendar: calendar)
            let wake = SpatialDragCoordinator.dayWindow(
                in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
                draggedTaskID: nil,
                fallbackWake: fallbackWake,
                fallbackSleep: 1440
            ).wake
            if dayOffset == 0 && wake <= currentMinute { continue }
            let timed = blocks.filter { !$0.isBookendAnchor && !$0.isCompleted }.count
            let allDay = tasks.filter {
                $0.isAllDay && !$0.isBookendAnchor && $0.occurs(on: date, calendar: calendar) && !$0.isCompleted(on: dayKey)
            }.count
            let count = timed + allDay
            var comps = calendar.dateComponents([.year, .month, .day], from: date)
            comps.hour = wake / 60
            comps.minute = wake % 60
            comps.second = 0
            reminders.append(TaskAlert(
                id: "planner-morning-\(dayKey)",
                when: comps,
                title: "Plan your day",
                body: count == 0 ? "Nothing planned yet." : count == 1 ? "You have 1 task today." : "You have \(count) tasks today.",
                isStart: false,
                dayKey: dayKey,
                category: ""
            ))
        }
        return reminders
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
