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

    /// Copies tasks, as they are on `sourceKey`, to another day at the same times, none of them done.
    static func paste(_ tasks: [PlannerTask], from sourceKey: String, onto targetKey: String, in context: ModelContext) {
        guard !tasks.isEmpty else { return }
        let copies = tasks.map { task in
            let copy = oneOff(of: task, on: sourceKey)
            copy.dayKey = targetKey
            copy.isCompleted = false
            copy.subtasks.forEach { $0.isCompleted = false }
            return copy
        }
        copies.forEach(context.insert)
        try? context.save()
        let what = copies.count == 1 ? copies[0].title : "\(copies.count) tasks"
        UndoCenter.shared.record("Pasted \(what) on \(dayName(targetKey))", before: [], inserting: copies.map(\.id))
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
    fileprivate static func oneOff(of task: PlannerTask, on dayKey: String) -> PlannerTask {
        let copy = PlannerTask(
            title: task.title,
            notes: task.notes,
            iconName: task.iconName,
            category: task.category,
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
        copy.location = task.location
        copy.allDayAlertOn = task.allDayAlertOn
        copy.allDayAlertMinute = task.allDayAlertMinute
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

// MARK: Late tasks

/// Where a late task can be moved from its row's Move menu or the Unfinished Tasks list.
enum LateMove {
    /// Today, in the first free stretch from now.
    case nextFreeTime
    /// Today, in the first free stretch from 18:00.
    case thisEvening
    /// Tomorrow, in the first free stretch from the time it had.
    case tomorrow
    case inbox
    /// A day and time picked by hand. The time is kept as given, even on top of something else.
    case at(day: Date, minute: Int)

    /// 18:00, where "This Evening" starts looking.
    static let eveningMinute = 18 * 60
}

extension TaskQuickActions {
    /// Moves one late task, as it was on its day, and says where it went, with Undo.
    static func move(_ late: LateTask, _ choice: LateMove, among tasks: [PlannerTask], in context: ModelContext) {
        moveAll([late], choice, among: tasks, in: context)
    }

    /// Moves late tasks together, each into its own free time so none lands on another, with one
    /// Undo for them all. A repeating task leaves only the day it was missed, as a one-off copy.
    static func moveAll(_ lates: [LateTask], _ choice: LateMove, among tasks: [PlannerTask], in context: ModelContext) {
        guard !lates.isEmpty else { return }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today

        // Copies stand in for the missed days of repeating tasks; the rest are moved as they are.
        var copies: [UUID] = []
        var movers: [PlannerTask] = []
        for late in lates {
            if late.task.recurrence != .none {
                let copy = oneOff(of: late.task, on: late.dayKey)
                copy.isCompleted = false
                copies.append(copy.id)
                movers.append(copy)
            } else {
                movers.append(late.task)
            }
        }

        // Worked out before anything changes, so the message is ready for the one Undo.
        var placed: [(PlannerTask, dayKey: String?, minute: Int?)] = []
        var among = tasks
        var toInbox = 0
        for (index, task) in movers.enumerated() {
            let late = lates[index]
            let wasAllDay = task.isAllDay || task.startMinuteOfDay == nil
            switch choice {
            case .inbox:
                placed.append((task, nil, nil))
            case .at(let day, let minute):
                placed.append((task, DayKeyFormatter.string(from: day, calendar: calendar), wasAllDay ? nil : minute))
            case .nextFreeTime, .thisEvening, .tomorrow:
                let day = choice.isTomorrow ? tomorrow : today
                let key = DayKeyFormatter.string(from: day, calendar: calendar)
                if wasAllDay {
                    placed.append((task, key, nil))
                    continue
                }
                let notBefore: Int? = switch choice {
                case .thisEvening: LateMove.eveningMinute
                case .tomorrow: task.startMinuteOfDay
                default: nil
                }
                let minute = FreeTime.slot(length: task.durationMinutes, on: day, among: among, ignoring: task.id, notBefore: notBefore, calendar: calendar)
                    // Tomorrow from its own time is full: from the start of the day, then.
                    ?? (choice.isTomorrow ? FreeTime.slot(length: task.durationMinutes, on: day, among: among, ignoring: task.id, calendar: calendar) : nil)
                if let minute {
                    placed.append((task, key, minute))
                    // Holds its new place, so the next one goes after it.
                    let stand = PlannerTask(title: "", dayKey: key, startMinuteOfDay: minute, durationMinutes: task.durationMinutes)
                    among.append(stand)
                } else {
                    placed.append((task, nil, nil))
                    toInbox += 1
                }
            }
        }

        UndoCenter.shared.record(message(for: placed, choice: choice, toInbox: toInbox), before: lates.map(\.task), inserting: copies)
        for late in lates where late.task.recurrence != .none {
            if !late.task.excludedDayKeys.contains(late.dayKey) { late.task.excludedDayKeys.append(late.dayKey) }
        }
        for (task, key, minute) in placed {
            if task.modelContext == nil { context.insert(task) }
            task.dayKey = key
            if key == nil {
                task.isAllDay = false
                task.startMinuteOfDay = nil
            } else if let minute {
                task.isAllDay = false
                task.startMinuteOfDay = minute
            }
        }
        try? context.save()
        AudioHapticEngine.shared.playSelectionTick()
    }

    /// Ticks late tasks on the day they were missed, with one Undo.
    /// `feedback: false` when the tick already played it, at the moment it was tapped.
    static func markDone(_ lates: [LateTask], in context: ModelContext, feedback: Bool = true) {
        guard !lates.isEmpty else { return }
        UndoCenter.shared.record(lates.count == 1 ? "Marked \(lates[0].task.title) done" : "Marked \(lates.count) tasks done", before: lates.map(\.task))
        for late in lates where !late.task.isCompleted(on: late.dayKey) {
            late.task.toggleCompleted(on: late.dayKey)
        }
        try? context.save()
        if feedback { AudioHapticEngine.shared.playCompletionFeedback() }
    }

    /// Deletes late tasks, with one Undo: a repeating task loses only the missed day, and a
    /// calendar event is kept out of sight so the next import does not bring it back.
    static func delete(_ lates: [LateTask], in context: ModelContext) {
        guard !lates.isEmpty else { return }
        UndoCenter.shared.record(lates.count == 1 ? "Deleted \(lates[0].task.title)" : "Deleted \(lates.count) tasks", before: lates.map(\.task))
        for late in lates {
            if late.task.isExternal {
                late.task.isHiddenLocally = true
            } else if late.task.recurrence != .none {
                if !late.task.excludedDayKeys.contains(late.dayKey) { late.task.excludedDayKeys.append(late.dayKey) }
            } else {
                context.delete(late.task)
            }
        }
        try? context.save()
        AudioHapticEngine.shared.playDeleteFeedback()
    }

    /// "Moved to Today, 21:30", "Moved 3 tasks to Tomorrow", "Moved to Inbox: Today is full",
    /// "1 moved to Today, 1 to Inbox: no more room".
    private static func message(for placed: [(PlannerTask, dayKey: String?, minute: Int?)], choice: LateMove, toInbox: Int) -> String {
        if placed.count == 1, let only = placed.first {
            guard let key = only.dayKey else {
                if case .inbox = choice { return "Moved to Inbox" }
                return "Moved to Inbox: \(choice.isTomorrow ? "Tomorrow" : "Today") is full"
            }
            let time = only.minute.map { ", \(DayKeyFormatter.formatTime(minuteOfDay: $0))" } ?? ""
            return "Moved to \(dayName(key))\(time)"
        }
        let target: String = switch choice {
        case .inbox: "Inbox"
        case .tomorrow: "Tomorrow"
        case .at(let day, _): dayName(DayKeyFormatter.string(from: day))
        default: "Today"
        }
        let onDay = placed.count - toInbox
        if toInbox == 0 { return "Moved \(placed.count) tasks to \(target)" }
        if onDay == 0 { return "Moved \(placed.count) tasks to Inbox: \(target) is full" }
        return "\(onDay) moved to \(target), \(toInbox) to Inbox: no more room"
    }
}

private extension LateMove {
    var isTomorrow: Bool {
        if case .tomorrow = self { return true }
        return false
    }
}
