import SwiftData
import SwiftUI

/// The moves a task offers outside the editor: from its row's hold menu, to VoiceOver as named
/// actions, and to the one-tap overlap fix. Each saves, gives feedback and can be undone.
///
/// A repeating task is changed on the day it was opened from only: that day is taken out of the
/// series and a one-off copy stands in for it, moved. The rest of the series stays where it was.
@MainActor
enum TaskQuickActions {
    /// Moves the task, as it is on `dayKey`, to another day at the same time.
    static func move(_ task: PlannerTask, from dayKey: String, toDay targetKey: String, in context: ModelContext) {
        let name = dayName(targetKey)
        change(task, on: dayKey, message: "Moved to \(name)", in: context) { moved in
            moved.dayKey = targetKey
        }
    }

    /// Takes the task off the day and into the Inbox.
    static func moveToInbox(_ task: PlannerTask, from dayKey: String, in context: ModelContext) {
        change(task, on: dayKey, message: "Moved to Inbox", in: context) { moved in
            moved.dayKey = nil
            moved.isAllDay = false
            moved.startMinuteOfDay = nil
        }
    }

    /// Moves a timed task earlier or later on its day, kept inside the day.
    static func shift(_ task: PlannerTask, on dayKey: String, byMinutes minutes: Int, in context: ModelContext) {
        guard let start = task.startMinuteOfDay else { return }
        let moved = max(0, min(1440 - task.durationMinutes, start + minutes))
        guard moved != start else { return }
        change(task, on: dayKey, message: "Moved to \(DayKeyFormatter.formatTime(minuteOfDay: moved))", in: context) {
            $0.startMinuteOfDay = moved
        }
    }

    /// A copy of the task, as it is on `dayKey`, placed straight after it.
    static func duplicate(_ task: PlannerTask, on dayKey: String, in context: ModelContext) {
        let copy = oneOff(of: task, on: dayKey)
        copy.title = "\(task.title) Copy"
        if let start = task.startMinuteOfDay {
            copy.startMinuteOfDay = min(1440 - task.durationMinutes, start + task.durationMinutes)
        }
        UndoCenter.shared.record("Duplicated \(task.title)", before: [], inserting: [copy.id])
        context.insert(copy)
        try? context.save()
        AudioHapticEngine.shared.playSelectionTick()
    }

    /// Tasks that share their time, put one after the other: each starts when the one before it
    /// ends. The first keeps its place; calendar events are never moved, and the rest go after them.
    static func lineUp(_ tasks: [PlannerTask], on dayKey: String, in context: ModelContext) {
        let ordered = tasks
            .filter { $0.startMinuteOfDay != nil }
            .sorted { ($0.startMinuteOfDay ?? 0, $0.durationMinutes) < ($1.startMinuteOfDay ?? 0, $1.durationMinutes) }
        guard let first = ordered.first, let firstStart = first.startMinuteOfDay else { return }

        var touched: [PlannerTask] = []
        var inserted: [UUID] = []
        var changes: [(PlannerTask, Int)] = []
        var end = firstStart + first.durationMinutes
        for task in ordered.dropFirst() {
            let start = task.startMinuteOfDay ?? 0
            if task.isExternal {
                end = max(end, start + task.durationMinutes)
                continue
            }
            let wanted = max(start, end)
            let placed = min(1440 - task.durationMinutes, wanted)
            if placed != start { changes.append((task, placed)) }
            end = placed + task.durationMinutes
        }
        guard !changes.isEmpty else { return }

        touched = changes.map(\.0)
        // Recorded before anything changes, so Undo puts every task back at once.
        var applied: [(PlannerTask, Int)] = []
        for (task, minute) in changes {
            if task.recurrence != .none {
                let copy = oneOff(of: task, on: dayKey)
                inserted.append(copy.id)
                applied.append((copy, minute))
            } else {
                applied.append((task, minute))
            }
        }
        UndoCenter.shared.record("Lined up \(changes.count + 1) tasks", before: touched, inserting: inserted)
        for (task, _) in changes where task.recurrence != .none {
            if !task.excludedDayKeys.contains(dayKey) { task.excludedDayKeys.append(dayKey) }
        }
        for (task, minute) in applied {
            if task.modelContext == nil { context.insert(task) }
            task.startMinuteOfDay = minute
        }
        try? context.save()
        AudioHapticEngine.shared.playSelectionTick()
    }

    // MARK: Shared

    /// Records Undo, then applies `edit` to the task, or, for a repeating task, to a one-off copy
    /// standing in for this day. Every change to one day of a task goes through here.
    static func change(
        _ task: PlannerTask,
        on dayKey: String,
        message: String,
        in context: ModelContext,
        edit: (PlannerTask) -> Void
    ) {
        if task.recurrence != .none {
            let copy = oneOff(of: task, on: dayKey)
            UndoCenter.shared.record(message, before: [task], inserting: [copy.id])
            if !task.excludedDayKeys.contains(dayKey) { task.excludedDayKeys.append(dayKey) }
            context.insert(copy)
            edit(copy)
        } else {
            UndoCenter.shared.record(message, before: [task])
            edit(task)
        }
        try? context.save()
        AudioHapticEngine.shared.playSelectionTick()
    }

    /// A one-off task that is the given task as it stands on `dayKey`.
    private static func oneOff(of task: PlannerTask, on dayKey: String) -> PlannerTask {
        let copy = PlannerTask(
            title: task.title,
            notes: task.notes,
            iconName: task.iconName,
            colorToken: task.colorToken,
            dayKey: dayKey,
            startMinuteOfDay: task.startMinuteOfDay,
            durationMinutes: task.durationMinutes,
            isCompleted: task.isCompleted(on: dayKey),
            isAllDay: task.isAllDay,
            recurrence: .none,
            energyImpact: task.energyImpact,
            alertOffsets: task.alertOffsets,
            alertAtEnd: task.alertAtEnd
        )
        for sub in task.sortedSubtasks {
            copy.subtasks.append(TaskSubtask(
                title: sub.title,
                isCompleted: sub.isCompleted,
                sortOrder: sub.sortOrder,
                startMinuteOfDay: sub.startMinuteOfDay
            ))
        }
        return copy
    }

    /// "Tomorrow", "Today", or the weekday for a day this week, else the date.
    static func dayName(_ dayKey: String) -> String {
        guard let date = DayKeyFormatter.date(from: dayKey) else { return dayKey }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: date).day ?? 99
        if (0..<7).contains(days) { return date.formatted(.dateTime.weekday(.wide)) }
        return date.formatted(.dateTime.day().month(.wide))
    }
}
