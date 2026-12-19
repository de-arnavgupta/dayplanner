import Foundation
import SwiftData
import UserNotifications

/// Today as widgets, Siri and Shortcuts read it: one sorted list, without Wake Up and Bedtime,
/// done or not (B2). Made from the saved tasks, so Siri answers right even when the app has not
/// been opened today.
enum DaySnapshot {
    static func make(from tasks: [PlannerTask], dailyEnergyLimit: Int, now: Date = Date()) -> WidgetDaySnapshot {
        let dayBlocks = TimelineLayoutEngine.dayBlocks(from: tasks, on: now)
        func item(_ block: TimelineRenderBlock, done: Bool) -> WidgetTaskItem {
            WidgetTaskItem(
                id: block.taskID, title: block.title, iconName: block.iconName, colorToken: block.colorToken,
                startMinute: block.startMinute, durationMinutes: block.durationMinutes,
                isCompleted: done, isAllDay: false
            )
        }
        let inbox = tasks
            .filter { $0.isInbox && !$0.isHiddenLocally && !$0.isCompleted }
            .map { task in
                WidgetTaskItem(
                    id: task.id, title: task.title, iconName: task.iconName, colorToken: task.colorToken,
                    startMinute: nil, durationMinutes: task.durationMinutes,
                    isCompleted: task.isCompleted, isAllDay: false
                )
            }
        let energy = TimelineLayoutEngine.computeEnergySummary(forTimedBlocks: dayBlocks, dailyLimit: dailyEnergyLimit)
        return WidgetDaySnapshot(
            upcomingBlocks: WidgetDaySnapshot.todayItems(from: dayBlocks).map { item($0, done: $0.isCompleted) },
            inboxItems: inbox,
            dailyEnergyUsed: energy.netUsedPoints,
            dailyEnergyLimit: energy.dailyLimit,
            updatedAt: now,
            day: Calendar.current.startOfDay(for: now),
            bookends: dayBlocks.filter(\.isBookendAnchor).map { item($0, done: false) }
        )
    }

    static func make(in context: ModelContext, now: Date = Date()) -> WidgetDaySnapshot {
        let tasks = (try? context.fetch(FetchDescriptor<PlannerTask>())) ?? []
        return make(from: tasks, dailyEnergyLimit: AppPreferences.shared.dailyEnergyLimit, now: now)
    }
}

/// Marking a task done from outside the app (an alert, the Live Activity, Siri): ticked for that
/// day, saved, shown on the widgets, its other alerts for that day taken back, and Focus on it ended.
enum TaskCompletion {
    @discardableResult
    static func markDone(_ task: PlannerTask, on dayKey: String, in context: ModelContext) -> Bool {
        let id = task.id
        let changed = !task.isCompleted(on: dayKey)
        if changed {
            task.toggleCompleted(on: dayKey)
            try? context.save()
        }
        if dayKey == DayKeyFormatter.string(from: Date()) {
            WidgetSnapshotStore.markCompleted(id)
        }
        if FocusSessionStore.shared.session?.taskID == id {
            FocusSessionStore.shared.end()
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
        return changed
    }

    static func task(_ id: UUID, in context: ModelContext) -> PlannerTask? {
        try? context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.id == id })).first
    }
}

/// When a task is, said the way people say it: "Today, 20:00", "Tomorrow, all day", "Inbox"
/// (MIN-15.1). Used by Siri and Spotlight.
enum TaskWhen {
    static func dayName(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(day, inSameDayAs: tomorrow) { return "Tomorrow" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day ?? 0
        if (2...6).contains(days) { return day.formatted(.dateTime.weekday(.wide)) }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    static func describe(_ task: PlannerTask, now: Date = Date()) -> String {
        guard !task.isInbox, let key = task.dayKey, let stored = DayKeyFormatter.date(from: key) else { return "Inbox" }
        // A repeating task is described by its next day, today if it happens today.
        let day = task.recurrence != .none && task.occurs(on: now) ? now : stored
        let name = task.recurrence != .none && !task.occurs(on: now) ? "Repeats" : dayName(day, now: now)
        if task.isAllDay { return "\(name), all day" }
        guard let start = task.startMinuteOfDay else { return name }
        return "\(name), \(DayKeyFormatter.formatTime(minuteOfDay: start))"
    }
}
