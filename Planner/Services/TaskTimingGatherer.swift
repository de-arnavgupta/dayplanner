import Foundation
import SwiftData

/// Builds what the timing engine needs from the saved tasks and what it has learned, the way
/// `FreeTime.slot` does for the next free time, and asks it for the times to show.
///
/// What goes in: each day's tasks and calendar copies, described by `TaskTiming.describe`; the
/// person's own past four weeks, for what "a lot" is to them; and the memory in `TaskTimingStore`.
/// Nothing is typed in by the person, and no task gains a field.
enum TaskTimingGatherer {
    /// The engine's options with the days it looked at, so a screen can make dates and words.
    nonisolated struct Answer: Equatable, Sendable {
        /// Three at most. Empty when nothing fits on any day looked at.
        var options: [TaskTiming.Option] = []
        /// Every day looked at, the allowed ones and the ones after a day the person chose.
        var days: [TaskTiming.Day] = []
        /// The start of today: what `daysAway` counts from.
        var today: Date
        /// The task's length in minutes.
        var length: Int
        /// What the task is taken to take, and where that came from.
        var profile = TaskTiming.Profile()
        /// The profile is unsure and the answer would change the time put first.
        var asks = false
        /// An entry that looks like a ride, long enough for this task, that the person has not been
        /// asked about as a place for calls.
        var rideToAskAbout: String? = nil
        /// The next free time, shown or not.
        var first: TaskTiming.Candidate? = nil
        /// Every time rated on the allowed days, for recording what the person picks.
        var rated: [TaskTiming.Candidate] = []
        var facts = TaskTiming.TaskFacts(length: 1)
        var person = TaskTiming.Person()
        /// The day before the first one looked at, for what the body carries overnight.
        var dayBefore: TaskTiming.Day? = nil

        func day(_ daysAway: Int) -> TaskTiming.Day? {
            days.first { $0.daysAway == daysAway }
        }

        /// Any of the `rated` times as a finished option, with its cause and what is said of
        /// it as the engine settles them for its own options. `set` is the times it was chosen
        /// among: one day's, or the week's.
        func option(for time: TaskTiming.Candidate, among set: [TaskTiming.Candidate]) -> TaskTiming.Option {
            TaskTiming.option(for: time, among: set, task: facts, days: days, dayBefore: dayBefore, first: first, person: person)
        }

        func day(of time: TaskTiming.Candidate, calendar: Calendar = .current) -> Date {
            calendar.date(byAdding: .day, value: time.daysAway, to: today) ?? today
        }

        /// The moment a time starts: that time on the clock, also on a day the clocks change.
        func date(of time: TaskTiming.Candidate, calendar: Calendar = .current) -> Date {
            let day = day(of: time, calendar: calendar)
            return calendar.date(bySettingHour: time.start / 60, minute: time.start % 60, second: 0, of: day)
                ?? calendar.date(byAdding: .minute, value: time.start, to: day) ?? day
        }

        /// The next free time, when it is among the options.
        var nextFreeTime: TaskTiming.Option? {
            options.first { $0.label == .nextFreeTime || $0.label == .asNow }
        }
    }

    /// What is known of a saved task before any guessing.
    static func facts(for task: PlannerTask) -> TaskTiming.ActivityFacts {
        TaskTiming.ActivityFacts(
            id: task.id.uuidString, title: task.title, minutes: max(1, task.durationMinutes),
            isCalendarEntry: task.isExternal, marked: task.energyImpact.feel
        )
    }

    /// One day as the engine sees it: the waking day, and every task and calendar copy in it but
    /// Wake Up, Bedtime and the task being planned, each with what it is taken to take.
    static func picture(
        of date: Date,
        daysAway: Int,
        among tasks: [PlannerTask],
        ignoring ignoredID: UUID?,
        memory: TaskTiming.Memory,
        fallbackWake: Int,
        fallbackSleep: Int,
        calendar: Calendar = .current
    ) -> TaskTiming.Day {
        let blocks = TimelineLayoutEngine.dayBlocks(from: tasks, on: date, calendar: calendar)
        let window = SpatialDragCoordinator.dayWindow(
            in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
            draggedTaskID: nil,
            fallbackWake: fallbackWake,
            fallbackSleep: fallbackSleep
        )
        let busy = blocks
            .filter { !$0.isBookendAnchor && $0.taskID != ignoredID }
            .map { block in
                let minutes = max(block.durationMinutes, 1)
                let facts = TaskTiming.ActivityFacts(
                    id: block.taskID.uuidString, title: block.title, minutes: minutes,
                    isCalendarEntry: block.isExternal, marked: block.energyImpact.feel
                )
                let asked = memory.rooms[TaskTiming.nameKey(block.title)]
                return TaskTiming.Block(
                    title: block.title,
                    start: block.startMinute,
                    end: block.startMinute + minutes,
                    profile: TaskTiming.describe(facts, corrections: memory.corrections),
                    room: asked.flatMap(TaskTiming.Room.init(rawValue:)) ?? .none,
                    mayHaveRoom: asked == nil && TaskTiming.looksLikeARide(block.title)
                )
            }
        return TaskTiming.Day(
            daysAway: daysAway,
            wake: window.wake,
            bedtime: window.sleep > window.wake ? window.sleep : 1440,
            blocks: busy,
            weekday: calendar.component(.weekday, from: date)
        )
    }

    /// Notes what became of each task that was given a time, as far as can be told now: ticked
    /// where it was put, ticked somewhere else, moved, or left unticked a day after its time.
    /// A task that cannot be found, or whose time has not come, is left open.
    static func settle(_ memory: inout TaskTiming.Memory, among tasks: [PlannerTask], now: Date, calendar: Calendar = .current) {
        var latest: [String: Int] = [:]
        for index in memory.episodes.indices {
            if let id = memory.episodes[index].task { latest[id] = index }
        }
        let open = memory.episodes.indices.filter { memory.episodes[$0].outcome == nil && memory.episodes[$0].task != nil }
        guard !open.isEmpty else { return }
        var byID: [String: PlannerTask] = [:]
        for task in tasks where task.recurrence == .none { byID[task.id.uuidString] = task }

        for index in open {
            let episode = memory.episodes[index]
            guard let id = episode.task, episode.at > 0, episode.times.indices.contains(episode.chosen) else { continue }
            // It was given a time again since: this one was not kept.
            if latest[id] != index {
                memory.episodes[index].outcome = .moved
                continue
            }
            guard let task = byID[id] else { continue }
            guard let key = task.dayKey, let start = task.startMinuteOfDay else {
                // Back without a time.
                memory.episodes[index].outcome = .moved
                continue
            }
            let madeOn = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: episode.at))
            let keys = episode.days.map { day in
                DayKeyFormatter.string(from: calendar.date(byAdding: .day, value: day.ahead, to: madeOn) ?? madeOn, calendar: calendar)
            }
            let chosen = episode.times[episode.chosen]
            let isThere = keys.indices.contains(chosen.day) && keys[chosen.day] == key && abs(chosen.start - start) <= 30
            if task.isCompleted {
                if isThere {
                    memory.episodes[index].outcome = .done
                } else if let other = episode.times.indices
                    .filter({ keys.indices.contains(episode.times[$0].day) && keys[episode.times[$0].day] == key && abs(episode.times[$0].start - start) <= 30 })
                    .min(by: { abs(episode.times[$0].start - start) < abs(episode.times[$1].start - start) }) {
                    // Done at another time that was open then: that is the time they chose in the end.
                    memory.episodes[index].chosen = other
                    memory.episodes[index].outcome = .doneElsewhere
                } else {
                    memory.episodes[index].outcome = .moved
                }
            } else if let day = DayKeyFormatter.date(from: key, calendar: calendar) {
                // Unticked a day after its time was over.
                let ends = calendar.startOfDay(for: day).addingTimeInterval(Double(start + max(1, task.durationMinutes)) * 60)
                if now.timeIntervalSince(ends) > 86_400 {
                    memory.episodes[index].outcome = isThere ? .undone : .moved
                }
            }
        }
    }

    /// The times to show for `task`.
    ///
    /// With no `chosenDay` the app picks the day, from today and the six days after.
    /// With a `chosenDay` the person picked it: only that day is rated, and the six days after it
    /// are there for the one "another day" the engine adds when that day's best carries a caution.
    /// `asking: false` leaves out working out whether a question would change the answer, which
    /// takes several times as long as the answer itself.
    static func suggest(
        for task: PlannerTask,
        among tasks: [PlannerTask],
        chosenDay: Date? = nil,
        now: Date = Date(),
        store: TaskTimingStore = .shared,
        asking: Bool = true,
        fallbackWake: Int? = nil,
        fallbackSleep: Int? = nil,
        calendar: Calendar = .current
    ) -> Answer {
        let preferences = AppPreferences.shared
        let fallbackWake = fallbackWake ?? preferences.wakeMinuteOfDay
        let fallbackSleep = fallbackSleep ?? preferences.sleepMinuteOfDay
        let today = calendar.startOfDay(for: now)
        let length = max(1, task.durationMinutes)
        var answer = Answer(today: today, length: length)

        let firstDay = chosenDay.map {
            calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: $0)).day ?? 0
        } ?? 0
        // A day already past holds no time to suggest.
        guard firstDay >= 0 else { return answer }

        // Filed once under their day, so a day's picture reads that day's entries and the
        // repeating ones, and not every saved task for each of the thirty-five days looked at.
        var onDay: [String: [PlannerTask]] = [:]
        var repeating: [PlannerTask] = []
        for one in tasks {
            if one.recurrence != .none {
                repeating.append(one)
            } else if let key = one.dayKey {
                onDay[key, default: []].append(one)
            }
        }
        func picture(_ daysAway: Int, memory: TaskTiming.Memory) -> TaskTiming.Day {
            let date = calendar.date(byAdding: .day, value: daysAway, to: today) ?? today
            return Self.picture(
                of: date, daysAway: daysAway,
                among: (onDay[DayKeyFormatter.string(from: date, calendar: calendar)] ?? []) + repeating,
                ignoring: task.id, memory: memory,
                fallbackWake: fallbackWake, fallbackSleep: fallbackSleep, calendar: calendar
            )
        }

        // Once a week, learn from the weeks that are over: first what became of the tasks that
        // were given a time, then the times themselves.
        store.learnIfDue(through: TaskTiming.week(of: now) - 1) { memory in
            Self.settle(&memory, among: tasks, now: now, calendar: calendar)
        }
        let memory = store.memory
        // The person's own past days: what "a lot" is to them.
        let history = (1...TaskTiming.Number.historyDays).map { picture(-$0, memory: memory) }
        let person = memory.person(history: history)

        answer.days = (firstDay..<(firstDay + TaskTiming.Number.daysAhead)).map { picture($0, memory: memory) }
        let dayBefore = firstDay == 0 ? history.first : picture(firstDay - 1, memory: memory)

        let activity = facts(for: task)
        let profile = TaskTiming.describe(activity, corrections: memory.corrections)
        let words = TaskTiming.readWords(task.title)
        let facts = TaskTiming.TaskFacts(
            name: task.title, length: length, profile: profile, need: words.need, needWasRead: words.need != nil,
            usualHours: TaskTiming.usualHours(task.title)
        )

        let personChose = chosenDay != nil
        let allowed = personChose ? Array(answer.days.prefix(1)) : answer.days
        let minute = DayKeyFormatter.minuteOfDay(from: now, calendar: calendar)
        let suggestion = TaskTiming.suggest(
            task: facts, allowed: allowed, personChoseDay: personChose,
            further: personChose ? Array(answer.days.dropFirst()) : [],
            dayBefore: dayBefore, now: minute, person: person
        )
        answer.options = suggestion.options
        answer.first = suggestion.first
        answer.rated = suggestion.rated
        answer.profile = profile
        answer.facts = facts
        answer.person = person
        answer.dayBefore = dayBefore

        // Ask what the task takes only when the answer would change the time put first, it was
        // not asked about before, and the last two such questions were not waved away.
        let name = TaskTiming.nameKey(task.title)
        let theirOwnWord = TaskTiming.Kind.allCases.allSatisfy { profile[$0].source.isThePersonsWord }
        if asking, !theirOwnWord, !memory.askedTasks.contains(name), memory.wavedAway < 2 {
            answer.asks = TaskTiming.shouldAsk(
                task: facts, allowed: allowed, personChoseDay: personChose,
                dayBefore: dayBefore, now: minute, person: person
            )
        }

        // A ride that could hold this call, and that the person has not been asked about.
        if facts.need == .voiceAndEars {
            for day in allowed {
                let from = day.daysAway == 0 ? minute : 0
                if let ride = day.blocks.first(where: { $0.mayHaveRoom && !memory.ridesPassedOver(TaskTiming.nameKey($0.title)) && $0.end - max($0.start, from) >= length }) {
                    answer.rideToAskAbout = ride.title
                    break
                }
            }
        }
        // One question to a sheet: the ride comes first, because its answer adds times.
        if answer.rideToAskAbout != nil { answer.asks = false }
        return answer
    }
}

/// Something worth asking the person, put after a task is planned and never while they choose.
nonisolated enum TimingQuestion: Equatable, Sendable {
    /// Whether an entry on their days is a good time for calls.
    case ride(String)
    case pattern(TaskTiming.PatternQuestion)
}

/// What the Plan sheet asks of the timing engine for one task, and what it tells it back.
final class TaskTimingAdvisor {
    private let task: PlannerTask
    private let everything: () -> [PlannerTask]
    private let store: TaskTimingStore
    private let now: () -> Date

    init(task: PlannerTask, store: TaskTimingStore = .shared, now: @escaping () -> Date = Date.init, everything: @escaping () -> [PlannerTask]) {
        self.task = task
        self.store = store
        self.now = now
        self.everything = everything
    }

    /// The times for the day the person picked, or for the days the app looks at when nil.
    func answer(chosenDay: Date? = nil, asking: Bool = true) -> TaskTimingGatherer.Answer {
        TaskTimingGatherer.suggest(for: task, among: everything(), chosenDay: chosenDay, now: now(), store: store, asking: asking)
    }

    /// Too few times have been chosen for anything to have been learned from them.
    var isNew: Bool { store.memory.episodes.count < 5 }

    /// The person set what this task takes: Body, Mind, People, each 0 to 3.
    func setEffort(_ levels: [Int]) {
        let facts = TaskTimingGatherer.facts(for: task)
        store.change {
            $0.correct(levels, for: facts)
            $0.askedTasks.insert(TaskTiming.nameKey(facts.title))
            $0.wavedAway = 0
        }
    }

    /// The person set what an entry on their day takes, by its name.
    func setEffort(_ levels: [Int], forEntryNamed title: String, minutes: Int) {
        store.change { $0.correct(levels, for: TaskTiming.ActivityFacts(title: title, minutes: minutes)) }
    }

    /// What an entry on their day is taken to take now.
    func effort(ofEntryNamed title: String, minutes: Int) -> TaskTiming.Profile {
        TaskTiming.describe(TaskTiming.ActivityFacts(title: title, minutes: minutes), corrections: store.memory.corrections)
    }

    /// The person was asked what the task takes and planned it without saying.
    func wavedAway() {
        let name = TaskTiming.nameKey(task.title)
        store.change {
            $0.askedTasks.insert(name)
            $0.wavedAway += 1
        }
    }

    /// The person said whether an entry is a good time for calls.
    func setRoom(_ hasRoom: Bool, forEntryNamed title: String) {
        store.change { $0.setRoom(hasRoom, forEntryNamed: title) }
    }

    /// What to ask once this task is planned: about a ride that could have held it, or a pattern
    /// found in tasks like it. One at most, and never about another sort of task.
    func question(after answer: TaskTimingGatherer.Answer) -> TimingQuestion? {
        if let ride = answer.rideToAskAbout { return .ride(ride) }
        guard let waiting = patternQuestion else { return nil }
        let rungs = TaskTiming.rungs(name: answer.facts.name, shares: answer.facts.profile.shares)
        return rungs.contains(waiting.found.pattern.rung) ? .pattern(waiting) : nil
    }

    /// Yes, no, or nil when it was put away without an answer.
    func answer(_ question: TimingQuestion, _ reply: Bool?) {
        switch question {
        case .ride(let title):
            if let reply {
                setRoom(reply, forEntryNamed: title)
            } else {
                store.change { $0.passOverRide(named: title) }
            }
        case .pattern(let asked):
            answerPattern(reply.map { $0 ? .yes : .no }, to: asked.found.pattern)
        }
    }

    /// The pattern question waiting to be put, if any.
    var patternQuestion: TaskTiming.PatternQuestion? { store.memory.question }

    func answerPattern(_ answer: TaskTiming.PatternAnswer?, to pattern: TaskTiming.Pattern) {
        let week = TaskTiming.week(of: now())
        store.change { $0.answer(answer, to: pattern, week: week) }
    }

    /// The person planned the task at `minute` of `day`. What they chose among the times that were
    /// open is kept as an episode, with how the time came to be chosen: the first suggestion simply
    /// taken counts a quarter, another listed time three quarters, and a time set by hand counts whole.
    /// `offered` are times the sheet showed besides the engine's own options.
    func picked(
        day: Date, minute: Int, in answer: TaskTimingGatherer.Answer, offered: [TaskTiming.Candidate] = [], calendar: Calendar = .current
    ) {
        let daysAway = calendar.dateComponents([.day], from: answer.today, to: calendar.startOfDay(for: day)).day ?? 0
        let shown = answer.options.map(\.time) + offered
        let listed = shown.firstIndex { $0.daysAway == daysAway && $0.start == minute }
        let how: TaskTiming.Episode.How = listed == nil ? .byHand : (listed == 0 ? .firstSuggestion : .otherSuggestion)
        let moment = now()
        var rated = answer.rated
        // A time of their own that was not among the open ones, inside something planned or
        // outside the waking day, is rated as the others were, so that it can be learned from.
        if !rated.contains(where: { $0.daysAway == daysAway && abs($0.start - minute) <= 30 }),
           let day = answer.days.first(where: { $0.daysAway == daysAway }),
           let load = TaskTiming.dayLoads(for: answer.days, dayBefore: answer.dayBefore)[daysAway] {
            var own = TaskTiming.rate(
                task: answer.facts, day: day, load: load, now: DayKeyFormatter.minuteOfDay(from: moment, calendar: calendar),
                person: answer.person, theirOwn: minute
            ).filter(\.theirOwn)
            let origin = rated.map { $0.daysAway * 1440 + $0.start }.min() ?? daysAway * 1440 + minute
            for index in own.indices {
                let wait = max(0, Double(own[index].daysAway * 1440 + own[index].start - origin) / 60)
                own[index].waitHours = wait
                own[index].shares[.sooner] = -TaskTiming.Number.waitCost * wait
            }
            TaskTiming.weigh(&own, by: answer.person.weights)
            rated += own
        }
        let episode = TaskTiming.episode(
            from: rated, days: answer.days, chosenDaysAway: daysAway, chosenStart: minute, task: answer.facts,
            shown: shown, how: how, week: TaskTiming.week(of: moment), at: moment.timeIntervalSinceReferenceDate,
            taskID: task.id.uuidString
        )
        guard let episode else { return }
        store.change { $0.record(episode) }
    }
}
