import Foundation

/// One task being given a time: the times the engine offers, the one put forward, and what the
/// person changes about it. Made once, when Plan is tapped, so the engine is not asked again each
/// time the screen behind the sheet redraws.
@Observable
final class TaskPlan: Identifiable {
    /// What is wrong with the time put forward.
    enum Change: CaseIterable {
        case earlier, later, otherDay
    }

    let task: PlannerTask
    let advisor: TaskTimingAdvisor
    /// Everything saved, as it was when the sheet opened.
    let tasks: [PlannerTask]
    private let calendar: Calendar
    private let now: () -> Date

    private(set) var answer: TaskTimingGatherer.Answer
    /// Times found because the person asked for something else.
    private(set) var found: [TaskTiming.Option] = []
    private(set) var day: Date
    private(set) var minute: Int
    /// Times shown on the dial's page, kept so that taking one counts as taking a suggestion.
    @ObservationIgnored private var offered: [TaskTiming.Candidate] = []
    /// Days turned down with "A different day": they are not put forward again.
    @ObservationIgnored private var daysTurnedDown: Set<Int> = []

    init(
        task: PlannerTask, tasks: [PlannerTask], store: TaskTimingStore = .shared,
        calendar: Calendar = .current, now: @escaping () -> Date = Date.init
    ) {
        self.task = task
        self.tasks = tasks
        self.calendar = calendar
        self.now = now
        let advisor = TaskTimingAdvisor(task: task, store: store, now: now, everything: { tasks })
        self.advisor = advisor
        let answer = advisor.answer(asking: false)
        self.answer = answer
        if let top = answer.options.first {
            day = answer.day(of: top.time, calendar: calendar)
            minute = top.time.start
        } else {
            // Nothing fits this week: tomorrow, where it lands on top of something and says so.
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: answer.today) ?? answer.today
            day = tomorrow
            minute = FreeTime.start(for: task, on: tomorrow, among: tasks, now: now(), calendar: calendar)
        }
    }

    // MARK: What is shown

    var options: [TaskTiming.Option] { answer.options + found }

    /// The option the chosen time is, when it is one.
    var current: TaskTiming.Option? {
        options.first { isChosen($0) } ?? dayOption(at: minute)
    }

    /// The times to list beneath the one put forward: never that one again.
    var others: [TaskTiming.Option] {
        Array(options.filter { !isChosen($0) }.prefix(3))
    }

    /// What a listed time says. What the time put forward says already is not said again: the
    /// room around this one is said in its place.
    func rowLine(for option: TaskTiming.Option) -> String {
        let line = TaskTimingWords.rowLine(for: option, in: answer, calendar: calendar)
        guard line == note(at: minute).text else { return line }
        if answer.day(option.time.daysAway)?.blocks.isEmpty == true { return "Nothing else planned" }
        return TaskTimingWords.place(of: option.time, in: answer, calendar: calendar)
    }

    var daysAway: Int { daysAway(day) }

    var dayName: String {
        TaskTimingWords.dayName(daysAway, in: answer, capitalised: true, calendar: calendar)
    }

    var time: String { DayKeyFormatter.formatTime(minuteOfDay: minute, calendar: calendar) }

    /// The seven days that were looked at.
    var week: [Date] {
        (0..<TaskTiming.Number.daysAhead).compactMap { calendar.date(byAdding: .day, value: $0, to: answer.today) }
    }

    /// What is said of a time on the chosen day, and whether it speaks against it.
    func note(at minute: Int) -> (text: String, isCaution: Bool) {
        if let option = options.first(where: { $0.time.daysAway == daysAway && $0.time.start == minute }) ?? dayOption(at: minute) {
            return (TaskTimingWords.line(for: option, in: answer, calendar: calendar), TaskTimingWords.isCaution(option))
        }
        let end = minute + answer.length
        if daysAway == 0, minute < DayKeyFormatter.minuteOfDay(from: now(), calendar: calendar) {
            return ("This time has passed", true)
        }
        let blocks = TimelineLayoutEngine.dayBlocks(from: tasks, on: day, calendar: calendar)
            .filter { !$0.isBookendAnchor && $0.taskID != task.id }
        if let over = blocks.first(where: { $0.startMinute < end && $0.startMinute + max(1, $0.durationMinutes) > minute }) {
            return ("Overlaps \(over.title)", true)
        }
        return answer.day(daysAway).map { minute < $0.wake || end > $0.bedtime } == true
            ? ("Outside your waking day", true)
            : ("Your own time", false)
    }

    /// Up to three good times on the chosen day, one for each part of it that has room, earliest first.
    var timesOnDay: [TaskTiming.Option] {
        let open = answer.rated.filter { $0.daysAway == daysAway && $0.maySuggest }
        let clear = open.filter { $0.caution == nil && $0.share(.hours) == 0 }
        let listed = options.filter { $0.time.daysAway == daysAway }
        let parts = [0..<720, 720..<1020, 1020..<1441]
        return parts.compactMap { part in
            if let option = listed.first(where: { part.contains($0.time.start) }) { return option }
            return TaskTiming.best(of: (clear.isEmpty ? open : clear).filter { part.contains($0.start) }).map(option)
        }
    }

    // MARK: Choosing

    func choose(_ option: TaskTiming.Option) {
        day = answer.day(of: option.time, calendar: calendar)
        minute = option.time.start
    }

    /// The person went to another day: its best time is put forward, or its next free one past the week.
    func choose(day new: Date) {
        let new = calendar.startOfDay(for: new)
        guard !calendar.isDate(new, inSameDayAs: day) else { return }
        day = new
        let open = answer.rated.filter { $0.daysAway == daysAway && $0.maySuggest }
        if let listed = options.first(where: { $0.time.daysAway == daysAway }) {
            minute = listed.time.start
        } else if let best = TaskTiming.best(of: open) {
            minute = best.start
        } else {
            minute = FreeTime.start(for: task, on: new, among: tasks, now: now(), calendar: calendar)
        }
    }

    /// Times are kept to the quarter hour, as everywhere a task is planned.
    func choose(minute new: Int) {
        minute = min(max(0, TimelineLayoutEngine.snap(minute: new)), max(0, (1440 - answer.length) / 15 * 15))
    }

    // MARK: Not right?

    /// Whether there is a time that would be the change.
    func canChange(_ change: Change) -> Bool { another(change) != nil }

    /// Finds a time by what the person said was wrong. `levels` is what the task takes, when they said.
    func change(_ change: Change?, levels: [Int]? = nil) {
        if let levels {
            advisor.setEffort(levels)
            answer = advisor.answer(asking: false)
            found = []
            offered = []
        }
        if let change {
            if change == .otherDay { daysTurnedDown.insert(daysAway) }
            guard let time = another(change) else { return }
            if !options.contains(where: { $0.time.isSameTime(as: time) }) { found.append(option(time)) }
            choose(option(time))
        } else if levels != nil, let top = answer.options.first {
            choose(top)
        }
    }

    private func another(_ change: Change) -> TaskTiming.Candidate? {
        let away = daysAway
        let open = answer.rated.filter { time in
            guard time.maySuggest else { return false }
            switch change {
            // An hour at least: a quarter of an hour is not what "later" asks for.
            case .earlier: return time.daysAway == away && time.start <= minute - 60
            case .later: return time.daysAway == away && time.start >= minute + 60
            case .otherDay: return time.daysAway != away && !daysTurnedDown.contains(time.daysAway)
            }
        }
        return TaskTiming.best(of: open)
    }

    /// The kind of effort the task draws on most, when anything is known of it.
    var kind: TaskTiming.Kind? { answer.profile.topKind }

    /// How tiring the task is taken to be, 1 to 3, or nil when nothing is known.
    var tiring: Int? {
        kind.map { answer.profile[$0].level }
    }

    /// One answer to "how tiring" as the three levels: the kinds it draws on most take it, and the
    /// others are never put above it.
    func levels(tiring level: Int, kind chosen: TaskTiming.Kind?) -> [Int]? {
        guard let kind = kind ?? chosen else { return nil }
        let top = answer.profile[kind].level
        return TaskTiming.Kind.allCases.map { one in
            let now = answer.profile[one].isKnown ? answer.profile[one].level : 0
            return one == kind || (top > 0 && now == top) ? level : min(now, level)
        }
    }

    // MARK: Done

    /// The person planned it: what they chose among what they saw is what is learned from.
    func commit() {
        advisor.picked(day: day, minute: minute, in: answer, offered: found.map(\.time) + offered, calendar: calendar)
    }

    /// The dial's page showed these.
    func didShow(_ options: [TaskTiming.Option]) {
        offered += options.map(\.time).filter { time in !offered.contains { $0.isSameTime(as: time) } }
    }

    // MARK: Pieces

    private func daysAway(_ day: Date) -> Int {
        calendar.dateComponents([.day], from: answer.today, to: calendar.startOfDay(for: day)).day ?? 0
    }

    func isChosen(_ option: TaskTiming.Option) -> Bool {
        option.time.daysAway == daysAway && option.time.start == minute
    }

    private func dayOption(at minute: Int) -> TaskTiming.Option? {
        answer.rated.first { $0.maySuggest && $0.daysAway == daysAway && $0.start == minute }.map(option)
    }

    /// A rated time as an option, with what is to be said of it.
    private func option(_ time: TaskTiming.Candidate) -> TaskTiming.Option {
        var time = time
        if time.strainedBy != nil, let day = answer.day(time.daysAway),
           let load = TaskTiming.dayLoads(for: answer.days, dayBefore: answer.dayBefore)[time.daysAway] {
            time.cause = TaskTiming.cause(of: time, task: answer.facts, on: day, load: load, person: answer.person)
        }
        let isFirst = answer.first?.isSameTime(as: time) == true
        return TaskTiming.Option(
            label: isFirst ? .nextFreeTime : .otherDay, time: time, reason: TaskTiming.reason(for: time, first: answer.first)
        )
    }
}
