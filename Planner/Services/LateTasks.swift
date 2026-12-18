import Foundation

/// A task left unticked on a day already past: the task, and the day it was missed on. For a
/// one-off task that is its own day; for a repeating task, the one day of the series that was missed.
struct LateTask: Identifiable {
    let task: PlannerTask
    let dayKey: String

    var id: String { "\(task.id.uuidString)-\(dayKey)" }
}

/// What was left undone on earlier days, for Today's "not done from earlier" row and the
/// Unfinished Tasks list (MED-11.1, MED-11.2).
enum LateTasks {
    /// How far back a repeating task is looked at. Its last time decides: once that is done,
    /// skipped or moved, the days before it are left alone.
    static let lookBackDays = 31

    /// Every task not ticked on a day before `referenceDate`, the newest day first and, within a
    /// day, in order of start. A repeating task shows once at most, for its last time before
    /// today, and only if that time was missed. Wake Up and Bedtime, hidden events and Inbox tasks
    /// are never late.
    static func earlier(
        from tasks: [PlannerTask],
        before referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [LateTask] {
        let todayStart = calendar.startOfDay(for: referenceDate)
        var late: [LateTask] = []

        for task in tasks where !task.isHiddenLocally && !task.isBookendAnchor {
            guard let key = task.dayKey, let origin = DayKeyFormatter.date(from: key, calendar: calendar) else { continue }
            let originDay = calendar.startOfDay(for: origin)

            if task.recurrence == .none {
                if originDay < todayStart, !task.isCompleted {
                    late.append(LateTask(task: task, dayKey: key))
                }
                continue
            }

            if let missed = lastMissedDay(of: task, from: originDay, before: todayStart, calendar: calendar) {
                late.append(LateTask(task: task, dayKey: missed))
            }
        }

        return late.sorted {
            if $0.dayKey != $1.dayKey { return $0.dayKey > $1.dayKey }
            return ($0.task.isAllDay ? -1 : $0.task.startMinuteOfDay ?? 0) < ($1.task.isAllDay ? -1 : $1.task.startMinuteOfDay ?? 0)
        }
    }

    /// The repeating task's last day before today, if it was missed: going back from yesterday, the
    /// first day it was due decides. Ticked, or taken out of the series (deleted or moved on that
    /// day), and nothing is late.
    private static func lastMissedDay(
        of task: PlannerTask,
        from originDay: Date,
        before todayStart: Date,
        calendar: Calendar
    ) -> String? {
        for back in 1...lookBackDays {
            guard let day = calendar.date(byAdding: .day, value: -back, to: todayStart), day >= originDay else { return nil }
            let key = DayKeyFormatter.string(from: day, calendar: calendar)
            if task.excludedDayKeys.contains(key) { return nil }
            guard task.occurs(on: day, calendar: calendar) else { continue }
            return task.isCompleted(on: key) ? nil : key
        }
        return nil
    }
}
