import Foundation
import Testing
@testable import Planner

/// The timing engine as the Inbox's Plan sheet uses it: gathered from saved tasks and what was
/// learned, and said in words.
@Suite("Task timing: the Plan sheet")
@MainActor
struct TaskTimingPlanSheetTests {
    typealias T = TaskTiming

    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: Date()) }

    private func at(_ minute: Int, daysAway: Int = 0) -> Date {
        calendar.date(byAdding: .minute, value: minute + daysAway * 1440, to: today)!
    }

    private func key(_ daysAway: Int) -> String {
        DayKeyFormatter.string(from: calendar.date(byAdding: .day, value: daysAway, to: today)!)
    }

    private func planned(_ title: String, _ daysAway: Int, _ start: Int, _ length: Int, _ impact: EnergyImpact = .neutral) -> PlannerTask {
        PlannerTask(title: title, dayKey: key(daysAway), startMinuteOfDay: start, durationMinutes: length, energyImpact: impact)
    }

    /// Wake Up 07:00 and Bedtime 23:00 every day, from four weeks back.
    private var bookends: [PlannerTask] {
        [
            PlannerTask(title: "Wake Up", dayKey: key(-28), startMinuteOfDay: 420, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
            PlannerTask(title: "Bedtime", dayKey: key(-28), startMinuteOfDay: 1380, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
        ]
    }

    /// Three weeks behind: Study every day, Cricket once a week, a workout every third day.
    private var threeWeeks: [PlannerTask] {
        (1...21).flatMap { back -> [PlannerTask] in
            var day = [planned("Study", -back, 600, 120)]
            if back % 7 == 0 { day.append(planned("Cricket", -back, 900, 180)) }
            if back % 3 == 0 { day.append(planned("Gym", -back, 1080, 60)) }
            return day
        }
    }

    /// Today: three hours of Cricket ending at 17:00.
    private var cricketDay: [PlannerTask] {
        bookends + threeWeeks + [planned("Cricket", 0, 840, 180)]
    }

    /// What the person has said: Cricket and Gym are heavy on the body.
    private func saidSo() -> TaskTimingStore {
        var memory = T.Memory()
        memory.correct([3, 0, 1], for: T.ActivityFacts(title: "Cricket", minutes: 180))
        memory.correct([3, 0, 0], for: T.ActivityFacts(title: "Gym", minutes: 45))
        return TaskTimingStore(memory: memory)
    }

    private func answer(
        for task: PlannerTask, among tasks: [PlannerTask], chosenDay: Date? = nil, now minute: Int, store: TaskTimingStore
    ) -> TaskTimingGatherer.Answer {
        TaskTimingGatherer.suggest(
            for: task, among: tasks, chosenDay: chosenDay, now: at(minute), store: store, fallbackWake: 420, fallbackSleep: 1380
        )
    }

    private func words(_ option: T.Option, _ answer: TaskTimingGatherer.Answer) -> [String?] {
        [
            TaskTimingWords.title(of: option.time, in: answer),
            TaskTimingWords.label(option.label),
            TaskTimingWords.place(of: option.time, in: answer),
            TaskTimingWords.reason(for: option, in: answer),
        ]
    }

    private func clock(_ minute: Int) -> String {
        DayKeyFormatter.formatTime(minuteOfDay: minute)
    }

    // MARK: Nothing known

    @Test("On an ordinary day, with nothing learned, the sheet opens where it always has and lists nothing")
    func ordinaryDay() {
        let tasks = bookends + [planned("Thing one", 0, 540, 180), planned("Thing two", 0, 750, 45)]
        let task = PlannerTask(title: "Stuff", durationMinutes: 30)
        let answer = answer(for: task, among: tasks + [task], now: 600, store: TaskTimingStore())
        #expect(answer.options.count == 1)
        #expect(answer.options.first?.time.start == 720)
        #expect(answer.options.first?.reason == nil)
        #expect(answer.options.first.map { TaskTimingWords.line(for: $0, in: answer) } == "The soonest free time")
        #expect(answer.profile.isAllUnknown)
        #expect(TaskTimingWords.summary(of: answer.profile) == "Not sure")
        #expect(answer.asks == false)
        #expect(answer.person.highIsOwn == false)
    }

    @Test("The task being planned never stands in its own way")
    func ignoresItself() {
        let task = planned("Essay", 0, 600, 60)
        let answer = answer(for: task, among: bookends + [task], now: 600, store: TaskTimingStore())
        #expect(answer.options.first?.time.start == 600)
    }

    // MARK: The same kind needs rest

    @Test("After three hours of Cricket a workout is offered tomorrow morning first, and tonight says what it follows")
    func afterCricket() throws {
        let gym = PlannerTask(title: "Gym", durationMinutes: 45)
        let answer = answer(for: gym, among: cricketDay + [gym], now: 1020, store: saidSo())
        // Three weeks of their own days: "a lot" is theirs, and not the stand-in.
        #expect(answer.person.highIsOwn)
        #expect(answer.profile.levels == [3, 0, 0])
        #expect(answer.profile.body.source == .sameName)
        let best = try #require(answer.options.first)
        #expect(words(best, answer) == ["Tomorrow, \(clock(420))", "Suggested", "Free until Bedtime", "Leaves a break after Cricket"])
        let first = answer.options[1]
        #expect(words(first, answer) == ["Today, \(clock(1020))", "Next free time", "Free until Bedtime", "After 3 hours of Cricket"])
        #expect(TaskTimingWords.isCaution(first))
        #expect(!TaskTimingWords.isCaution(best))
        #expect(answer.asks == false)
    }

    @Test("After Cricket a problem set is offered at once: nothing is said, because nothing speaks against it")
    func problemSetAfterCricket() {
        let task = PlannerTask(title: "Problem set", durationMinutes: 60)
        let answer = answer(for: task, among: cricketDay + [task], now: 1020, store: saidSo())
        #expect(answer.options.count == 1)
        #expect(answer.options.first?.time.start == 1020)
        #expect(answer.options.first?.reason == nil)
        #expect(answer.options.first.map { TaskTimingWords.line(for: $0, in: answer) } == "The soonest free time")
        #expect(TaskTimingWords.summary(of: answer.profile) == "Mental heavy")
        // Only a list of words has read it, and were it physical the time would change: the sheet says so.
        #expect(answer.asks)
    }

    @Test("Where Cricket is only guessed from its name, the time is reordered and no caution is said")
    func guessedCricket() throws {
        var memory = T.Memory()
        memory.correct([3, 0, 0], for: T.ActivityFacts(title: "Gym", minutes: 45))
        let gym = PlannerTask(title: "Gym", durationMinutes: 45)
        let answer = answer(for: gym, among: cricketDay + [gym], now: 1020, store: TaskTimingStore(memory: memory))
        #expect(answer.options.first?.label == .suggested)
        #expect(answer.options.allSatisfy { !TaskTimingWords.isCaution($0) })
        // The reason rests on a guess about Cricket, which the sheet lets the person change.
        #expect(answer.first?.cause?.title == "Cricket")
        #expect(answer.first?.cause?.isGuessed == true)
    }

    @Test("A caution that rests on a mark, and not on the person's word for the kind, is said in the same few words")
    func markedCricket() throws {
        var memory = T.Memory()
        memory.correct([3, 0, 0], for: T.ActivityFacts(title: "Gym", minutes: 45))
        let tasks = bookends + threeWeeks + [planned("Cricket", 0, 840, 180, .drainingMedium)]
        let gym = PlannerTask(title: "Gym", durationMinutes: 45)
        let answer = answer(for: gym, among: tasks + [gym], now: 1020, store: TaskTimingStore(memory: memory))
        let first = try #require(answer.options.first { $0.label == .nextFreeTime })
        #expect(TaskTimingWords.reason(for: first, in: answer) == "After 3 hours of Cricket")
    }

    @Test("A day the person picks stays first, with its caution, and one time on another day is added")
    func chosenDay() throws {
        let gym = PlannerTask(title: "Gym", durationMinutes: 45)
        let answer = answer(for: gym, among: cricketDay + [gym], chosenDay: today, now: 1020, store: saidSo())
        // Of the times today the one with most rest behind it comes first, and it is still
        // after a lot by this person's own days, so it says so.
        let first = try #require(answer.options.first)
        #expect(words(first, answer) == ["Today, \(clock(1335))", "Suggested", "Free until Bedtime", "After 3 hours of Cricket"])
        let next = try #require(answer.options.dropFirst().first)
        #expect(words(next, answer) == ["Today, \(clock(1020))", "Next free time", "Free until Bedtime", "After 3 hours of Cricket"])
        let other = try #require(answer.options.last)
        #expect(TaskTimingWords.label(other.label) == "Another day")
        #expect(other.time.daysAway == 1)
    }

    @Test("Any time the sheet lets the person look at is said the way the engine says its own")
    func anyTimeAsARow() throws {
        let gym = PlannerTask(title: "Gym", durationMinutes: 45)
        let answer = answer(for: gym, among: cricketDay + [gym], now: 1020, store: saidSo())
        // The engine's own options come out the same when made from the rated times.
        for option in answer.options {
            let plain = try #require(answer.rated.first { $0.isSameTime(as: option.time) })
            let made = answer.option(for: plain, among: answer.rated)
            #expect(made.time.cause == option.time.cause)
            #expect(made.reason == option.reason)
        }
        // A time it did not list, among today's times: 19:00, two hours after Cricket.
        let today = answer.rated.filter { $0.daysAway == 0 }
        let seven = try #require(today.first { $0.start == 1140 })
        #expect(seven.cause == nil)
        let row = answer.option(for: seven, among: today)
        #expect(row.time.cause?.title == "Cricket")
        #expect(row.time.cause?.endedBefore == 120)
        #expect(TaskTimingWords.reason(for: row, in: answer)?.contains("Cricket") == true)
    }

    // MARK: What the person says

    @Test("Setting what a task takes is the person's word: it is used at once, kept for the name, and not asked about again")
    func settingEffort() {
        let store = saidSo()
        let task = PlannerTask(title: "Stuff for Priya", durationMinutes: 45)
        let everything = cricketDay + [task]
        let advisor = TaskTimingAdvisor(task: task, store: store, now: { self.at(1020) }, everything: { everything })
        let before = advisor.answer()
        #expect(before.profile.isAllUnknown)
        // After Cricket, whether this is physical would change the time: worth asking.
        #expect(before.asks)
        #expect(before.options.count == 1)

        advisor.setEffort([3, 0, 0])
        let after = advisor.answer()
        #expect(after.profile.levels == [3, 0, 0])
        #expect(after.profile.body.confidence == 1)
        #expect(after.asks == false)
        #expect(after.options.first?.label == .suggested)
        // Another task with the same name gets it too.
        let again = PlannerTask(title: "stuff for priya", durationMinutes: 30)
        let next = answer(for: again, among: everything + [again], now: 1020, store: store)
        #expect(next.profile.levels == [3, 0, 0])
        #expect(next.profile.body.source == .sameName)
    }

    @Test("A question about a task that is waved away twice is not put a third time")
    func wavedAway() {
        let store = saidSo()
        for name in ["First thing", "Second thing"] {
            let task = PlannerTask(title: name, durationMinutes: 45)
            let everything = cricketDay + [task]
            let advisor = TaskTimingAdvisor(task: task, store: store, now: { self.at(1020) }, everything: { everything })
            #expect(advisor.answer().asks)
            advisor.wavedAway()
            // The same task is not asked about twice.
            #expect(advisor.answer().asks == false)
        }
        let third = PlannerTask(title: "Third thing", durationMinutes: 45)
        #expect(answer(for: third, among: cricketDay + [third], now: 1020, store: store).asks == false)
    }

    @Test("A call is offered during a train ride only once the person has said the ride is a good time for calls")
    func callOnTheTrain() throws {
        let store = TaskTimingStore()
        let call = PlannerTask(title: "Call mum", durationMinutes: 20)
        let everything = bookends + [planned("Train to work", 1, 500, 40), call]
        let advisor = TaskTimingAdvisor(task: call, store: store, now: { self.at(1200) }, everything: { everything })
        let before = advisor.answer()
        #expect(before.rideToAskAbout == "Train to work")
        // One question to a sheet: with the ride to ask about, what the call takes is not asked as well.
        #expect(before.asks == false)
        #expect(TaskTimingWords.rideQuestion("Train to work") == "Is Train to work a good time for calls?")
        #expect(before.rated.allSatisfy { $0.host == nil })

        advisor.setRoom(true, forEntryNamed: "Train to work")
        let after = advisor.answer()
        #expect(after.rideToAskAbout == nil)
        let best = try #require(after.options.first)
        #expect(words(best, after) == [
            "Tomorrow, \(clock(510))", "Suggested", "During Train to work", "During Train to work",
        ])
        #expect(after.options[1].label == .nextFreeTime)

        // Someone who said no is not asked again, and nothing is offered during the ride.
        let refused = TaskTimingStore()
        let other = TaskTimingAdvisor(task: call, store: refused, now: { self.at(1200) }, everything: { everything })
        other.setRoom(false, forEntryNamed: "Train to work")
        #expect(other.answer().rideToAskAbout == nil)
        #expect(other.answer().rated.allSatisfy { $0.host == nil })
    }

    // MARK: What the person picks

    @Test("The time planned is kept with the times that were open: a first suggestion taken counts a quarter, a time set by hand whole")
    func picking() throws {
        let store = saidSo()
        let gym = PlannerTask(title: "Gym", durationMinutes: 45)
        let everything = cricketDay + [gym]
        let advisor = TaskTimingAdvisor(task: gym, store: store, now: { self.at(1020) }, everything: { everything })
        let answer = advisor.answer()
        let top = try #require(answer.options.first)
        advisor.picked(day: answer.day(of: top.time), minute: top.time.start, in: answer)
        advisor.picked(day: today, minute: 1020, in: answer)
        advisor.picked(day: at(0, daysAway: 2), minute: 610, in: answer)
        let episodes = store.memory.episodes
        #expect(episodes.count == 3)
        #expect(episodes[0].how == .firstSuggestion && episodes[0].how.weight == 0.25)
        #expect(episodes[1].how == .otherSuggestion && episodes[1].how.weight == 0.75)
        #expect(episodes[2].how == .byHand && episodes[2].how.weight == 1)
        #expect(episodes[2].start == 615 || episodes[2].start == 600)
        #expect(episodes.allSatisfy { $0.name == "Gym" && $0.shares == [1, 0, 0] })
        // What was shown is kept with what was chosen, and each day with its weekday.
        #expect(episodes[0].shown.first == episodes[0].chosen)
        #expect(episodes.allSatisfy { $0.shown.count == answer.options.count })
        #expect(episodes[0].days.first?.weekday == calendar.component(.weekday, from: today))
        // A time on no day that was looked at teaches nothing.
        advisor.picked(day: at(0, daysAway: 20), minute: 600, in: answer)
        #expect(store.memory.episodes.count == 3)
    }

    @Test("Weeks that are over are learned from the next time a time is asked for")
    func learnsWeekly() throws {
        var memory = T.Memory()
        let thisWeek = T.week(of: at(600))
        // Ten weeks of calls put in the evening, learned from once five weeks ago.
        for episode in TimingRecord.eveningCalls(weeks: (thisWeek - 10)...(thisWeek - 1)) { memory.record(episode) }
        memory.learn(through: thisWeek - 5)
        let store = TaskTimingStore(memory: memory)
        let task = PlannerTask(title: "Call grandma", durationMinutes: 30)
        let advisor = TaskTimingAdvisor(task: task, store: store, now: { self.at(600) }, everything: { self.bookends + [task] })
        #expect(advisor.patternQuestion == nil)
        let answer = advisor.answer()
        #expect(store.memory.learnedThrough == thisWeek - 1)
        // A pattern that has stayed reliable four weeks is asked about, in what was counted.
        let question = try #require(advisor.patternQuestion)
        #expect(TaskTimingWords.question(.pattern(question)).hasPrefix("Do you usually plan "))
        // The next time a call is planned, what was found is used: an evening time is put first,
        // and the reason says so in a few words.
        let next = advisor.answer()
        let top = try #require(next.options.first)
        #expect(top.label == .suggested)
        #expect(top.time.start >= 1020)
        #expect(top.reason == .favours(.learned))
        let said = try #require(TaskTimingWords.reason(for: top, in: next))
        #expect(said.hasPrefix("You usually do ") || said.hasPrefix("You often do "))
        #expect(!said.contains("times you could"))
        // It is asked about after a call is planned, and never after another sort of task.
        #expect(advisor.question(after: answer) == .pattern(question))
        let other = PlannerTask(title: "Fold laundry", durationMinutes: 30)
        let another = TaskTimingAdvisor(task: other, store: store, now: { self.at(600) }, everything: { self.bookends + [other] })
        #expect(another.question(after: another.answer()) == nil || question.found.pattern.rung == .any)
        advisor.answerPattern(.yes, to: question.found.pattern)
        #expect(advisor.patternQuestion == nil)
        #expect(store.memory.learned.patterns.contains { $0.found.pattern == question.found.pattern && $0.standing == .confirmed })
    }

    // MARK: Words

    @Test("What a task takes is said in a few words")
    func effortWords() {
        #expect(TaskTimingWords.summary(of: T.Profile(levels: [0, 3, 1])) == "Mental heavy, Social light")
        #expect(TaskTimingWords.summary(of: T.Profile(levels: [0, 0, 0])) == "Nothing much")
        #expect(TaskTimingWords.summary(of: T.Profile()) == "Not sure")
        #expect(TaskTimingWords.name(ofLevel: 2) == "Moderate")
        #expect(TaskTimingWords.after(T.Cause(title: "Call", minutes: 20, endedBefore: 5, carried: .people, task: .people, isGuessed: false)) == "Straight after Call")
        #expect(TaskTimingWords.late(20) == "20 min after it is due")
        #expect(TaskTimingWords.late(1440) == "A day after it is due")
    }

    @Test("What was learned is kept in a file of its own, and read back")
    func storeKeeps() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("timing-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TaskTimingStore(url: url)
        store.change { $0.correct([3, 0, 1], for: T.ActivityFacts(title: "Cricket", minutes: 180)) }
        let again = TaskTimingStore(url: url)
        #expect(again.memory == store.memory)
        #expect(again.memory.corrections.byName["cricket"] == [3, 0, 1])
        // A scratch store keeps nothing.
        again.useScratch()
        again.change { $0.wavedAway = 2 }
        #expect(TaskTimingStore(url: url).memory.wavedAway == 0)
    }
}
