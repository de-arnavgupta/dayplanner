import Foundation
import SwiftData

/// What the Inbox does to its tasks: plan them into free time, change a length, tick, delete and
/// capture a typed line. Each change has one Undo, and says where a task went (B14).
enum InboxActions {
    /// Lengths offered on a row's chip.
    static let lengths = [15, 30, 45, 60, 90, 120, 180]

    /// Plans tasks on `day` at its free times, one after another so none lands on another. A task
    /// that finds no room before midnight stays in the Inbox, and the message says so.
    static func plan(_ tasks: [PlannerTask], on day: Date, among everything: [PlannerTask], in context: ModelContext) {
        guard !tasks.isEmpty else { return }
        let calendar = Calendar.current
        let key = DayKeyFormatter.string(from: day, calendar: calendar)

        var among = everything
        var placed: [(PlannerTask, Int)] = []
        for task in tasks {
            guard let minute = FreeTime.slot(length: task.durationMinutes, on: day, among: among, ignoring: task.id, calendar: calendar) else { continue }
            placed.append((task, minute))
            // Holds its new place, so the next one goes after it.
            among.append(PlannerTask(title: "", dayKey: key, startMinuteOfDay: minute, durationMinutes: task.durationMinutes))
        }

        let dayName = TaskQuickActions.dayName(key)
        let left = tasks.count - placed.count
        let message: String
        if placed.isEmpty {
            message = tasks.count == 1 ? "\(dayName) is full: still in Inbox" : "\(dayName) is full: all still in Inbox"
        } else if tasks.count == 1, let only = placed.first {
            message = "Planned for \(dayName), \(DayKeyFormatter.formatTime(minuteOfDay: only.1))"
        } else if left == 0 {
            message = "Planned \(placed.count) tasks for \(dayName)"
        } else {
            message = "\(placed.count) planned for \(dayName), \(left) still in Inbox: no more room"
        }

        UndoCenter.shared.record(message, before: tasks)
        for (task, minute) in placed {
            task.dayKey = key
            task.isAllDay = false
            task.startMinuteOfDay = minute
        }
        try? context.save()
        AudioHapticEngine.shared.playSelectionTick()
    }

    /// Plans one task at the day and time picked in the Plan sheet.
    static func plan(_ task: PlannerTask, day: Date, minute: Int, in context: ModelContext) {
        let key = DayKeyFormatter.string(from: day)
        let snapped = TimelineLayoutEngine.snap(minute: minute)
        UndoCenter.shared.record("Planned for \(TaskQuickActions.dayName(key)), \(DayKeyFormatter.formatTime(minuteOfDay: snapped))", before: [task])
        task.dayKey = key
        task.isAllDay = false
        task.startMinuteOfDay = snapped
        try? context.save()
        AudioHapticEngine.shared.playSelectionTick()
    }

    static func setLength(_ minutes: Int, of task: PlannerTask, in context: ModelContext) {
        guard task.durationMinutes != minutes else { return }
        task.durationMinutes = minutes
        try? context.save()
        AudioHapticEngine.shared.playSelectionTick()
    }

    /// Ticks tasks done, or brings ticked ones back. `feedback: false` when the tick already played it.
    static func setDone(_ done: Bool, _ tasks: [PlannerTask], in context: ModelContext, feedback: Bool = true) {
        let changing = tasks.filter { $0.isCompleted != done }
        guard !changing.isEmpty else { return }
        if changing.count > 1 || !done {
            let what = changing.count == 1 ? changing[0].title : "\(changing.count) tasks"
            UndoCenter.shared.record(done ? "Marked \(what) done" : "Brought back \(what)", before: changing)
        }
        changing.forEach { $0.isCompleted = done }
        try? context.save()
        guard feedback else { return }
        if done {
            AudioHapticEngine.shared.playCompletionFeedback()
        } else {
            AudioHapticEngine.shared.playSelectionTick()
        }
    }

    /// Deletes at once, with Undo in place of a question (B33).
    static func delete(_ tasks: [PlannerTask], completed: Bool = false, in context: ModelContext) {
        guard !tasks.isEmpty else { return }
        let message = tasks.count == 1
            ? "Deleted \(tasks[0].title)"
            : "Deleted \(tasks.count)\(completed ? " completed" : "") tasks"
        UndoCenter.shared.record(message, before: tasks)
        tasks.forEach(context.delete)
        try? context.save()
        AudioHapticEngine.shared.playDeleteFeedback()
    }

    // MARK: Capture

    /// Where a typed line goes: a time or a day sends it there, as the add sheet would; anything
    /// else waits in the Inbox, with a length if one was typed (MED-8.1).
    enum Landing: Equatable {
        case inbox
        case timed(day: Date, minute: Int)
        case allDay(Date)

        /// "Tomorrow, 17:00" or "Friday, all day"; nil for the Inbox.
        var words: String? {
            switch self {
            case .inbox: nil
            case .timed(let day, let minute):
                "\(TaskQuickActions.dayName(DayKeyFormatter.string(from: day))), \(DayKeyFormatter.formatTime(minuteOfDay: minute))"
            case .allDay(let day):
                "\(TaskQuickActions.dayName(DayKeyFormatter.string(from: day))), all day"
            }
        }
    }

    /// Whether a typed line is for a time that has already gone by today.
    static func hasPassed(_ landing: Landing, length: Int, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard case .timed(let day, let minute) = landing, calendar.isDate(day, inSameDayAs: now) else { return false }
        return minute + length <= calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
    }

    static func landing(for parse: ParsedTaskDetails?, now: Date = Date(), calendar: Calendar = .current) -> Landing {
        guard let parse else { return .inbox }
        let today = calendar.startOfDay(for: now)
        let day = parse.dayOffset.flatMap { calendar.date(byAdding: .day, value: $0, to: today) }
        if let minute = parse.startMinute {
            return .timed(day: day ?? today, minute: minute)
        }
        if let day { return .allDay(day) }
        return .inbox
    }

    /// What a typed line says, place and all: the Inbox line and what it saves read it alike.
    static func reading(of line: String) -> ParsedTaskDetails? {
        TaskTitleParser.parse(line, readsPlace: true)
    }

    /// A new task from words typed or said, with what Settings › New Tasks gives every new task: its
    /// length and alerts, and the kind, symbol and energy its title suggests. Every way of adding
    /// without the add sheet makes its task here, so none has defaults of its own.
    static func newTask(titled title: String, reading: ParsedTaskDetails?) -> PlannerTask {
        let preferences = AppPreferences.shared
        // The same guess as the add sheet: a kind and a symbol only when the title suggests one.
        let guessed = IconSuggestionEngine.suggestion(for: title) != nil
        let task = PlannerTask(
            title: title,
            iconName: guessed ? IconSuggestionEngine.suggestSymbol(for: title) : "checklist",
            category: guessed ? TaskCategory.guess(title: title) : .misc,
            durationMinutes: reading?.durationMinutes ?? preferences.defaultTaskMinutes,
            energyImpact: preferences.energyImpact(forNewTaskTitled: title),
            alertOffsets: preferences.defaultAlertOffsets.sorted(),
            alertAtEnd: preferences.defaultAlertAtEnd
        )
        task.location = reading?.place
        return task
    }

    /// Saves the lines of a pasted list, a task for each, with one Undo for them all.
    static func capture(lines: [String], in context: ModelContext) {
        guard lines.count > 1 else {
            if let line = lines.first { capture(line, in: context) }
            return
        }
        let made = lines.map { insert($0, in: context) }
        try? context.save()
        let waiting = made.filter { $0.landing == .inbox }.count
        let message = waiting == made.count ? "Added \(made.count) tasks to Inbox"
            : waiting == 0 ? "Added \(made.count) tasks to their days"
            : "Added \(made.count) tasks, \(waiting) in Inbox"
        UndoCenter.shared.record(message, before: [], inserting: made.map(\.task.id))
        AudioHapticEngine.shared.playSelectionTick()
    }

    private static func insert(_ line: String, in context: ModelContext) -> (task: PlannerTask, landing: Landing) {
        let parse = reading(of: line)
        let title = (parse?.cleanedTitle ?? line).trimmingCharacters(in: .whitespacesAndNewlines)
        let landing = landing(for: parse)
        let task = newTask(titled: title, reading: parse)
        switch landing {
        case .inbox:
            break
        case .timed(let day, let minute):
            task.dayKey = DayKeyFormatter.string(from: day)
            task.startMinuteOfDay = minute
        case .allDay(let day):
            task.dayKey = DayKeyFormatter.string(from: day)
            task.isAllDay = true
            task.allDayAlertOn = true
        }
        context.insert(task)
        return (task, landing)
    }

    /// Saves a typed line. Returns where it went.
    @discardableResult
    static func capture(_ line: String, in context: ModelContext) -> Landing {
        let (task, landing) = insert(line, in: context)
        try? context.save()
        if let words = landing.words {
            // It leaves the list it was typed into, so say where it went.
            UndoCenter.shared.record("Added to \(words)", before: [], inserting: [task.id])
            AudioHapticEngine.shared.playCompletionFeedback()
        } else {
            // Capturing isn't finishing anything: a light tick, not the completion chime.
            AudioHapticEngine.shared.playSelectionTick()
        }
        return landing
    }
}
