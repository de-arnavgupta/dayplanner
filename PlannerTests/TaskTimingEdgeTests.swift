import Foundation
import Testing
@testable import Planner

/// The timing engine at the edges: odd clocks, odd calendars, odd names, a damaged record, and a
/// person who changes. Each test says what a sensible planner does there.
@Suite("Task timing: edge cases")
@MainActor
struct TaskTimingEdgeTests {
    typealias T = TaskTiming

    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: Date()) }

    private func at(_ minute: Int, daysAway: Int = 0) -> Date {
        calendar.date(byAdding: .minute, value: minute, to: calendar.date(byAdding: .day, value: daysAway, to: today)!)!
    }

    private func key(_ daysAway: Int) -> String {
        DayKeyFormatter.string(from: calendar.date(byAdding: .day, value: daysAway, to: today)!)
    }

    private func planned(_ title: String, _ daysAway: Int, _ start: Int, _ length: Int) -> PlannerTask {
        PlannerTask(title: title, dayKey: key(daysAway), startMinuteOfDay: start, durationMinutes: length)
    }

    /// Wake Up and Bedtime every day, as the app keeps them, from four weeks back.
    private func ends(wake: Int = 420, bedtime: Int = 1380) -> [PlannerTask] {
        [
            PlannerTask(title: "Wake Up", dayKey: key(-28), startMinuteOfDay: wake, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
            PlannerTask(title: "Bedtime", dayKey: key(-28), startMinuteOfDay: bedtime, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
        ]
    }

    private func ask(
        _ task: PlannerTask, among tasks: [PlannerTask], chosenDay: Date? = nil, now minute: Int,
        store: TaskTimingStore = TaskTimingStore(), wake: Int = 420, sleep: Int = 1380
    ) -> TaskTimingGatherer.Answer {
        TaskTimingGatherer.suggest(for: task, among: tasks + [task], chosenDay: chosenDay, now: at(minute), store: store, fallbackWake: wake, fallbackSleep: sleep)
    }

    // MARK: Clocks

    @Test("Asked after Bedtime, the first time offered is tomorrow from Wake Up, and nothing tonight")
    func afterBedtime() throws {
        let task = PlannerTask(title: "Stuff", durationMinutes: 30)
        let answer = ask(task, among: ends(), now: 1410)
        let first = try #require(answer.options.first)
        #expect(first.time.daysAway == 1)
        #expect(first.time.start == 420)
        #expect(answer.rated.allSatisfy { $0.daysAway > 0 })
    }

    @Test("Asked before Wake Up, nothing is offered before it")
    func beforeWakeUp() throws {
        let task = PlannerTask(title: "Stuff", durationMinutes: 30)
        let answer = ask(task, among: ends(), now: 300)
        let first = try #require(answer.options.first)
        #expect(first.time.daysAway == 0)
        #expect(first.time.start == 420)
    }

    @Test("With a Bedtime after midnight, which the app keeps as the day's last half hour, no time runs into it or starts before Wake Up")
    func bedtimeAfterMidnight() {
        let bedtime = DayWindow.windDownStartMinute(wake: 540, sleep: 60)
        let task = PlannerTask(title: "Stuff", durationMinutes: 45)
        let answer = ask(task, among: ends(wake: 540, bedtime: bedtime), now: 600, wake: 540, sleep: 60)
        #expect(!answer.rated.isEmpty)
        #expect(answer.rated.allSatisfy { $0.start >= 540 && $0.end <= bedtime })
    }

    @Test("Someone who wakes in the afternoon and sleeps in the morning is never offered their sleeping hours")
    func wakesInTheAfternoon() {
        // Wake Up 15:00, Bedtime 07:00 the next morning: the app keeps Bedtime as the day's last half hour.
        let bedtime = DayWindow.windDownStartMinute(wake: 900, sleep: 420)
        let task = PlannerTask(title: "Stuff", durationMinutes: 30)
        let answer = ask(task, among: ends(wake: 900, bedtime: bedtime), now: 600, wake: 900, sleep: 420)
        #expect(!answer.rated.isEmpty)
        #expect(answer.rated.allSatisfy { $0.start >= 900 })
    }

    @Test("On the days the clocks change, a suggested time is the same time on the clock", arguments: ["2027-03-14", "2027-11-07", "2027-06-01"])
    func clocksChange(day: String) throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let parts = day.split(separator: "-").compactMap { Int($0) }
        let start = try #require(newYork.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])))
        let answer = TaskTimingGatherer.Answer(today: start, length: 30)
        for minute in [60, 150, 600, 1320] {
            let time = T.Candidate(daysAway: 0, start: minute, length: 30, host: nil, freeUntil: 1380)
            let date = answer.date(of: time, calendar: newYork)
            // 02:30 does not exist on the day the clocks go forward: any time that day will do for it.
            if day == "2027-03-14", minute == 150 { continue }
            #expect(DayKeyFormatter.minuteOfDay(from: date, calendar: newYork) == minute, "\(day) \(minute)")
            #expect(newYork.isDate(date, inSameDayAs: start))
        }
        // A time on the day after the change is on that day, at that time.
        let next = T.Candidate(daysAway: 1, start: 600, length: 30, host: nil, freeUntil: 1380)
        let date = answer.date(of: next, calendar: newYork)
        #expect(DayKeyFormatter.minuteOfDay(from: date, calendar: newYork) == 600)
        #expect(newYork.dateComponents([.day], from: start, to: newYork.startOfDay(for: date)).day == 1)
    }

    // MARK: What is on the calendar

    @Test("With every waking hour of the week booked, nothing is offered and nothing breaks")
    func noRoomAnywhere() {
        let full = (0..<7).map { planned("Shift", $0, 420, 960) }
        let task = PlannerTask(title: "Stuff", durationMinutes: 30)
        let answer = ask(task, among: ends() + full, now: 400)
        #expect(answer.options.isEmpty)
        #expect(answer.first == nil)
        #expect(!PickTimeSheet.hasSomethingToSay(answer))
    }

    @Test("A task longer than the waking day gets no time, and one with no length is given a minute")
    func oddLengths() {
        let long = PlannerTask(title: "Drive north", durationMinutes: 1200)
        #expect(ask(long, among: ends(), now: 400).options.isEmpty)
        let none = PlannerTask(title: "Stuff", durationMinutes: 0)
        #expect(ask(none, among: ends(), now: 600).options.first?.time.start == 600)
    }

    @Test("Entries that overlap, run past midnight, have no length or last all day do not break a day, and no time starts inside a timed one")
    func oddEntries() throws {
        let odd = [
            planned("Lecture", 0, 600, 120), planned("Seminar", 0, 660, 120),
            planned("Night bus", 0, 1350, 180),
            planned("Reminder", 0, 840, 0),
            PlannerTask(title: "Birthday", dayKey: key(0), startMinuteOfDay: nil, durationMinutes: 15, isAllDay: true),
        ]
        let task = PlannerTask(title: "Stuff", durationMinutes: 30)
        let answer = ask(task, among: ends() + odd, now: 590)
        let first = try #require(answer.options.first)
        // The two classes run together from 10:00 to 13:00.
        #expect(first.time.daysAway == 0)
        #expect(first.time.start == 780)
        #expect(answer.rated.filter { $0.daysAway == 0 }.allSatisfy { $0.start >= 780 && $0.end <= 1350 })
    }

    @Test("An entry that repeats every week is in the way next week too")
    func repeatingEntry() throws {
        let weekly = PlannerTask(title: "Choir", dayKey: key(-14), startMinuteOfDay: 420, durationMinutes: 600, recurrence: .weekly)
        let task = PlannerTask(title: "Stuff", durationMinutes: 30)
        let day = calendar.date(byAdding: .day, value: 7, to: today)!
        let answer = ask(task, among: ends() + [weekly], chosenDay: day, now: 400)
        let first = try #require(answer.options.first)
        #expect(first.time.daysAway == 7)
        #expect(first.time.start == 1020)
    }

    @Test("With two thousand entries on the calendar a suggestion still comes quickly")
    func crowdedCalendar() {
        var tasks = ends()
        for day in -28..<12 {
            for slot in 0..<50 { tasks.append(planned("Entry \(slot % 9)", day, 420 + slot * 18, 12)) }
        }
        let task = PlannerTask(title: "Call the bank", durationMinutes: 30)
        let clock = ContinuousClock()
        let began = clock.now
        let answer = ask(task, among: tasks, now: 600)
        let took = clock.now - began
        Trial.note("crowdedCalendar: \(tasks.count) entries, one suggestion took \(took)")
        #expect(took < .seconds(5))
        #expect(answer.options.isEmpty || answer.options.count <= 3)
    }

    // MARK: Names

    @Test("A name written only in pictures is a name of its own, a picture added to a name does not make it another, and other scripts are kept apart")
    func namesThatAreNotWords() {
        #expect(!T.nameKey("🏋️").isEmpty)
        #expect(Set(["🏋️", "☎️", "📞", "❤️"].map(T.nameKey)).count == 4)
        #expect(T.nameKey("Gym 💪") == T.nameKey("gym"))
        #expect(T.nameKey("!!!").isEmpty)
        #expect(T.nameKey(" - ").isEmpty)

        var memory = T.Memory()
        memory.correct([3, 0, 0], for: T.ActivityFacts(id: "a", title: "🏋️", minutes: 60))
        #expect(T.describe(T.ActivityFacts(id: "a2", title: "🏋️", minutes: 60), corrections: memory.corrections).levels == [3, 0, 0])
        for other in ["☎️", "📞"] {
            let profile = T.describe(T.ActivityFacts(id: "b", title: other, minutes: 10), corrections: memory.corrections)
            #expect(!profile.body.source.isThePersonsWord, "\(other)")
        }

        memory.correct([0, 0, 0], for: T.ActivityFacts(id: "c", title: "माँ को फ़ोन", minutes: 20))
        memory.correct([0, 3, 0], for: T.ActivityFacts(id: "d", title: "写报告", minutes: 90))
        memory.correct([2, 0, 0], for: T.ActivityFacts(id: "e", title: "تمرين", minutes: 45))
        let again = T.describe(T.ActivityFacts(id: "f", title: " माँ  को फ़ोन ", minutes: 20), corrections: memory.corrections)
        #expect(again.levels == [0, 0, 0])
        #expect(again.people.source == .sameName)
        #expect(T.describe(T.ActivityFacts(id: "g", title: "写报告", minutes: 90), corrections: memory.corrections).levels == [0, 3, 0])
        #expect(T.describe(T.ActivityFacts(id: "h", title: "تمرين", minutes: 45), corrections: memory.corrections).levels == [2, 0, 0])
        #expect(Set(["माँ को फ़ोन", "写报告", "تمرين"].map(T.nameKey)).count == 3)
    }

    @Test("A name written with other capitals, spaces or marks is the same name")
    func sameNameWrittenDifferently() {
        #expect(T.nameKey("Call Mum") == T.nameKey("  call   mum "))
        #expect(T.nameKey("Call Mum") == T.nameKey("CALL MUM!"))
        #expect(T.nameKey("Call Mum") != T.nameKey("Call Mumbai office"))
    }

    @Test("A name two thousand words long does not slow a suggestion or the record")
    func veryLongName() {
        let name = (0..<2000).map { "word\($0)" }.joined(separator: " ")
        let task = PlannerTask(title: name, durationMinutes: 30)
        let store = TaskTimingStore()
        let clock = ContinuousClock()
        let began = clock.now
        let answer = ask(task, among: ends(), now: 600, store: store)
        TaskTimingAdvisor(task: task, store: store, now: { self.at(600) }, everything: { [] }).picked(day: today, minute: 900, in: answer)
        let took = clock.now - began
        Trial.note("veryLongName: suggestion and record took \(took)")
        #expect(took < .seconds(5))
        #expect(answer.options.first?.time.start == 600)
    }

    // MARK: Picking

    @Test("A time set by hand far from any open time, or on a day that was not looked at, is simply not learned from")
    func pickedOutsideWhatWasOpen() {
        let task = PlannerTask(title: "Stuff", durationMinutes: 30)
        let store = TaskTimingStore()
        let tasks = ends() + [planned("Shift", 0, 420, 900)]
        let answer = ask(task, among: tasks, now: 400, store: store)
        let advisor = TaskTimingAdvisor(task: task, store: store, now: { self.at(400) }, everything: { tasks })
        advisor.picked(day: today, minute: 720, in: answer)
        advisor.picked(day: calendar.date(byAdding: .day, value: 30, to: today)!, minute: 600, in: answer)
        advisor.picked(day: calendar.date(byAdding: .day, value: -3, to: today)!, minute: 600, in: answer)
        // The time inside the shift is kept, with what it was inside. The days not looked at are not.
        #expect(store.memory.episodes.count == 1)
        #expect(store.memory.episodes.first.map { $0.times[$0.chosen].host } == "Shift")
    }

    @Test("Several tasks planned in one sitting are not all sent to the same time: each one planned is in the way of the next")
    func oneSittingManyTasks() throws {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...109) { memory.record(episode) }
        memory.learn(through: 109)
        let store = TaskTimingStore(memory: memory)
        var tasks = ends()
        var starts: [Int] = []
        for name in ["Call mum", "Call dad", "Call the bank"] {
            let task = PlannerTask(title: name, durationMinutes: 30)
            let answer = TaskTimingGatherer.suggest(for: task, among: tasks + [task], now: at(600), store: store, fallbackWake: 420, fallbackSleep: 1380)
            let first = try #require(answer.options.first)
            starts.append(first.time.daysAway * 1440 + first.time.start)
            // They take the suggestion, and the task is saved there.
            tasks.append(planned(name, first.time.daysAway, first.time.start, 30))
        }
        #expect(Set(starts).count == 3)
        #expect(zip(starts, starts.dropFirst()).allSatisfy { abs($0 - $1) >= 30 })
    }

    // MARK: The record

    @Test("A record file that cannot be read starts the store empty, and the file is kept aside, not written over")
    func unreadableFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("TaskTiming.json")
        let damaged = Data("{\"episodes\": [ {\"week\": 3, \"name\": ".utf8)
        try damaged.write(to: url)
        let store = TaskTimingStore(url: url)
        #expect(store.memory == T.Memory())
        store.change { $0.setRoom(true, forEntryNamed: "Train") }
        // The new record is saved, and what could not be read is still there to be looked at.
        #expect(TaskTimingStore(url: url).memory.rooms["train"] != nil)
        let aside = folder.appendingPathComponent("TaskTiming.unreadable.json")
        #expect((try? Data(contentsOf: aside)) == damaged)
    }

    @Test("A record file with damaged entries in it is read: the damaged ones are dropped and the rest is kept")
    func damagedEntriesInTheFile() throws {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...103) { memory.record(episode) }
        var outOfRange = TimingRecord.episode(week: 103, name: "Call mum", at: 1140)
        outOfRange.chosen = 999
        var noShares = TimingRecord.episode(week: 103, name: "Call mum", at: 1140)
        noShares.shares = []
        var shortList = TimingRecord.episode(week: 103, name: "Call mum", at: 1140)
        shortList.times[3].carried = [0]
        memory.episodes += [outOfRange, noShares, shortList]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("TaskTiming.json")
        try JSONEncoder().encode(memory).write(to: url)
        let store = TaskTimingStore(url: url)
        #expect(store.memory.episodes.count == 12)
        store.learnIfDue(through: 103)
        #expect(store.memory.learnedThrough == 103)
    }

    @Test("Forgetting everything while the week's look at the record is under way leaves nothing: what it finds is not taken up")
    func forgetWhileLearning() async throws {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...109) { memory.record(episode) }
        let store = TaskTimingStore(memory: memory, learnsAway: true)
        store.learnIfDue(through: 109)
        store.change { $0.forgetEverything() }
        // Long enough for the look to finish and try to hand over what it found.
        #expect(store.isLearning)
        while store.isLearning { try await Task.sleep(for: .milliseconds(50)) }
        #expect(store.memory.found.isEmpty)
        #expect(store.memory.learnedThrough == nil)
        #expect(store.memory == T.Memory())
    }

    @Test("A no said while the week's look is under way still stands when it finishes")
    func answerWhileLearning() async throws {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...109) { memory.record(episode) }
        memory.learn(through: 108)
        let pattern = try #require(memory.found.first { $0.reliable }?.pattern)
        let store = TaskTimingStore(memory: memory, learnsAway: true)
        store.learnIfDue(through: 109)
        store.change { $0.answer(.no, to: pattern, week: 110) }
        while store.isLearning { try await Task.sleep(for: .milliseconds(50)) }
        #expect(store.memory.learnedThrough == 109)
        #expect(store.memory.denied.contains(pattern))
        #expect(store.memory.found.first { $0.pattern == pattern }?.maySay != true)
    }

    // MARK: What became of a task, and times inside something planned

    /// A store holding one pick of `task`, made at 08:00 today for `minute` on the day `daysAway`.
    private func storeWithPick(of task: PlannerTask, among tasks: [PlannerTask], daysAway: Int, minute: Int) -> TaskTimingStore {
        let store = TaskTimingStore()
        let answer = ask(task, among: tasks, now: 480, store: store)
        let advisor = TaskTimingAdvisor(task: task, store: store, now: { self.at(480) }, everything: { tasks })
        advisor.picked(day: calendar.date(byAdding: .day, value: daysAway, to: today)!, minute: minute, in: answer)
        return store
    }

    @Test("What became of a task is noted: ticked where it was put, ticked somewhere else, left unticked, or still to come")
    func whatBecameOfATask() throws {
        func outcome(_ change: (PlannerTask) -> Void, later days: Int) throws -> (T.Episode.Outcome?, Int) {
            let task = PlannerTask(title: "Stuff", durationMinutes: 30)
            let store = storeWithPick(of: task, among: ends(), daysAway: 1, minute: 600)
            let before = try #require(store.memory.episodes.first)
            #expect(before.task == task.id.uuidString)
            #expect(before.outcome == nil)
            task.dayKey = key(1)
            task.startMinuteOfDay = 600
            change(task)
            store.change { TaskTimingGatherer.settle(&$0, among: self.ends() + [task], now: self.at(480, daysAway: days)) }
            let after = try #require(store.memory.episodes.first)
            return (after.outcome, after.times[after.chosen].start)
        }
        // Ticked where it was put.
        #expect(try outcome({ $0.isCompleted = true }, later: 2).0 == .done)
        // Moved to 15:00 the same day and ticked there: the time chosen is now the open time
        // kept in the record that is nearest to that.
        let moved = try outcome({ $0.startMinuteOfDay = 900; $0.isCompleted = true }, later: 2)
        #expect(moved.0 == .doneElsewhere)
        #expect(abs(moved.1 - 900) <= 30)
        // Left unticked: nothing is said until a day after its time, then it was not kept.
        #expect(try outcome({ _ in }, later: 1).0 == nil)
        #expect(try outcome({ _ in }, later: 3).0 == .undone)
        // Put back in the Inbox.
        #expect(try outcome({ $0.dayKey = nil; $0.startMinuteOfDay = nil }, later: 3).0 == .moved)
        // Moved to a day the record does not hold, and done there.
        #expect(try outcome({ $0.dayKey = self.key(20); $0.isCompleted = true }, later: 21).0 == .moved)
    }

    @Test("A task that was deleted leaves its pick as it was, and one given a time twice counts the first as not kept")
    func deletedOrPlannedAgain() throws {
        let task = PlannerTask(title: "Stuff", durationMinutes: 30)
        let store = storeWithPick(of: task, among: ends(), daysAway: 1, minute: 600)
        store.change { TaskTimingGatherer.settle(&$0, among: self.ends(), now: self.at(480, daysAway: 9)) }
        #expect(store.memory.episodes.first?.outcome == nil)
        // Given a time again.
        let answer = ask(task, among: ends(), now: 480, store: store)
        TaskTimingAdvisor(task: task, store: store, now: { self.at(480) }, everything: { self.ends() })
            .picked(day: calendar.date(byAdding: .day, value: 2, to: today)!, minute: 900, in: answer)
        store.change { TaskTimingGatherer.settle(&$0, among: self.ends(), now: self.at(480, daysAway: 9)) }
        #expect(store.memory.episodes.count == 2)
        #expect(store.memory.episodes.first?.outcome == .moved)
        #expect(store.memory.episodes.last?.outcome == nil)
    }

    @Test("A task put inside something planned is kept in the record with what it was inside, and after two such picks times inside that entry are looked at but not suggested on that alone")
    func insideSomethingPlanned() throws {
        let store = TaskTimingStore()
        let tasks = ends() + (0..<7).map { planned("Shift", $0, 540, 480) }
        for number in 0..<2 {
            let task = PlannerTask(title: "Ring the dentist \(number)", durationMinutes: 15)
            let answer = ask(task, among: tasks, now: 480, store: store)
            #expect(answer.rated.allSatisfy { $0.host == nil })
            TaskTimingAdvisor(task: task, store: store, now: { self.at(480) }, everything: { tasks })
                .picked(day: today, minute: 720 + 30 * number, in: answer)
        }
        #expect(store.memory.episodes.count == 2)
        let kept = try #require(store.memory.episodes.first)
        #expect(kept.times[kept.chosen].host == "Shift")
        #expect(kept.times[kept.chosen].start == 720)
        #expect(store.memory.usedInside == [T.nameKey("Shift")])

        let next = PlannerTask(title: "Ring the plumber", durationMinutes: 15)
        let answer = ask(next, among: tasks, now: 480, store: store)
        let inside = answer.rated.filter { $0.host == "Shift" }
        #expect(!inside.isEmpty)
        #expect(inside.allSatisfy { $0.byUse && $0.start >= 540 && $0.end <= 1020 })
        // Nothing learned speaks for them yet, so none is shown.
        #expect(answer.options.allSatisfy { $0.time.host == nil })
        #expect(answer.first?.host == nil)
    }

    @Test("Once a pattern about tasks named alike speaks for a time inside an entry they use, that time can be suggested; a pattern about tasks in general does not open it")
    func insideWithAPatternForIt() throws {
        let tasks = ends() + (0..<7).map { planned("Shift", $0, 540, 480) }
        var memory = T.Memory()
        let shift = T.nameKey("Shift")
        // Their word is the quickest way to a pattern: tasks with "ring" in the name, during Shift.
        let pattern = T.Pattern(rung: T.Rung(level: .word, value: "ring"), fact: T.Fact(family: .during, entry: T.Rung(level: .name, value: shift)))
        memory.confirmed[pattern] = 2
        memory.found = [T.Found(pattern: pattern, amount: 2, gain: 0, open: 0, taken: 0, expected: 0, confirmed: true)]
        let store = TaskTimingStore(memory: memory)
        for number in 0..<2 {
            let task = PlannerTask(title: "Ring the dentist \(number)", durationMinutes: 15)
            let answer = ask(task, among: tasks, now: 480, store: store)
            TaskTimingAdvisor(task: task, store: store, now: { self.at(480) }, everything: { tasks })
                .picked(day: today, minute: 720, in: answer)
        }
        let next = PlannerTask(title: "Ring the plumber", durationMinutes: 15)
        let answer = ask(next, among: tasks, now: 480, store: store)
        let first = try #require(answer.options.first)
        #expect(first.time.host == "Shift")
        #expect(first.label == .suggested)
        // A task named otherwise is not offered the inside of the shift on that pattern.
        let other = PlannerTask(title: "Post the parcel", durationMinutes: 15)
        #expect(ask(other, among: tasks, now: 480, store: store).options.allSatisfy { $0.time.host == nil })
        // Nor on a pattern about tasks in general.
        var general = T.Memory()
        let broad = T.Pattern(rung: .any, fact: T.Fact(family: .during, entry: T.Rung(level: .name, value: shift)))
        general.confirmed[broad] = 2
        general.found = [T.Found(pattern: broad, amount: 2, gain: 0, open: 0, taken: 0, expected: 0, confirmed: true)]
        general.episodes = store.memory.episodes
        #expect(ask(next, among: tasks, now: 480, store: TaskTimingStore(memory: general)).options.allSatisfy { $0.time.host == nil })
    }

}

/// What is learned, at the edges. These need no screen and no saved task.
@Suite("Task timing: edge cases of learning")
struct TaskTimingLearningEdgeTests {
    typealias T = TaskTiming

    private func week() -> [T.Day] {
        (0..<2).map { T.Day(daysAway: $0, wake: 420, bedtime: 1380, blocks: [], weekday: 3 + $0) }
    }

    /// The time put first for a call on an empty day, asked at 08:00.
    private func firstTime(for memory: T.Memory, name: String = "Call mum") -> Int {
        let task = T.TaskFacts(name: name, length: 30, profile: T.Profile(levels: [0, 0, 1]))
        return T.suggest(task: task, allowed: week(), personChoseDay: false, now: 480, person: memory.person()).options.first?.time.start ?? -1
    }

    /// Someone who puts calls between 09:00 and 10:00.
    private func morningCalls(weeks: ClosedRange<Int>) -> [T.Episode] {
        let names = ["Call mum", "Call dad", "Call the bank"]
        return weeks.flatMap { week in
            (0..<3).map { number in
                TimingRecord.episode(week: week, name: names[number], weekday: 2 + (week + number) % 5, at: 540 + 30 * ((week + number) % 2), onDay: (week + number) % 2)
            }
        }
    }

    @Test("Thirty tasks given times in one sitting, and nothing else: nothing can be checked against another week, so nothing is said")
    func oneSitting() {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...100) + TimingRecord.eveningCalls(weeks: 100...100) { memory.record(episode) }
        for _ in 0..<4 { for episode in TimingRecord.eveningCalls(weeks: 100...100) { memory.record(episode) } }
        memory.learn(through: 100)
        #expect(memory.found.allSatisfy { !$0.reliable })
        #expect(memory.question == nil)
        #expect(memory.learnedThrough == 100)
    }

    @Test("A record with damaged entries in it is learned from without breaking: the damaged ones are passed over")
    func damagedEpisodes() {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...107) { memory.record(episode) }
        var outOfRange = TimingRecord.episode(week: 103, name: "Call mum", at: 1140)
        outOfRange.chosen = 999
        var negative = TimingRecord.episode(week: 103, name: "Call mum", at: 1140)
        negative.chosen = -1
        var noTimes = TimingRecord.episode(week: 104, name: "Call mum", at: 1140)
        noTimes.times = []
        var noDays = TimingRecord.episode(week: 104, name: "Call mum", at: 1140)
        noDays.days = []
        var wrongDay = TimingRecord.episode(week: 105, name: "Call mum", at: 1140)
        wrongDay.times[0].day = 7
        wrongDay.times[1].day = -2
        var notNumbers = TimingRecord.episode(week: 105, name: "Call mum", at: 1140)
        notNumbers.times[2].general = .nan
        notNumbers.times[3].general = .infinity
        notNumbers.times[4].wait = -.infinity
        notNumbers.times[5].carried = []
        notNumbers.times[6].parts = [1]
        var noShares = TimingRecord.episode(week: 106, name: "", at: 1140)
        noShares.shares = []
        var oddLength = TimingRecord.episode(week: 106, name: "Call mum", at: 1140)
        oddLength.length = -30
        let damaged = [outOfRange, negative, noTimes, noDays, wrongDay, notNumbers, noShares, oddLength]
        // None is taken into the record by the app itself.
        var asRecorded = memory
        for episode in damaged { asRecorded.record(episode) }
        #expect(asRecorded.episodes.count == memory.episodes.count)
        // A file that was damaged may hold them all the same.
        memory.episodes += damaged

        memory.learn(through: 107)
        #expect(memory.learnedThrough == 107)
        // What it found is still about the evening, and every amount is a number.
        #expect(memory.found.allSatisfy { $0.amount.isFinite && $0.gain.isFinite })
        let weights = memory.weights ?? T.Person.startingWeights
        #expect(weights.allSatisfy { $0.isFinite })
        let first = firstTime(for: memory)
        #expect(first >= 1080)
        for found in memory.found { _ = memory.instances(of: found.pattern) }
        _ = memory.learned
    }

    @Test("After the clock was wrong for a while and put right, the weeks that are over are still learned from")
    func clockPutRight() {
        var memory = T.Memory()
        // The phone's date was a year ahead when these were recorded and learned from.
        for episode in TimingRecord.eveningCalls(weeks: 160...161) { memory.record(episode) }
        memory.learn(through: 161)
        #expect(memory.learnedThrough == 161)
        // The date is right again: ten real weeks of calls in the evening.
        for episode in TimingRecord.eveningCalls(weeks: 100...109) { memory.record(episode) }
        memory.learn(through: 109)
        #expect(memory.found.contains { $0.reliable })
        #expect(firstTime(for: memory) >= 1080)
        // And the weeks that were dated ahead do not hold up the next look either.
        for episode in TimingRecord.eveningCalls(weeks: 110...110) { memory.record(episode) }
        let before = memory.found
        memory.learn(through: 110)
        #expect(memory.learnedThrough == 110 || memory.found != before)
    }

    @Test("A long gap with nothing planned, then use again: learning takes up where it left off")
    func longGap() {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...107) { memory.record(episode) }
        memory.learn(through: 107)
        let sure = memory.found.filter(\.reliable).map(\.pattern)
        #expect(!sure.isEmpty)
        // Two years away.
        memory.learn(through: 211)
        #expect(memory.found.filter(\.reliable).map(\.pattern) == sure)
        for episode in TimingRecord.eveningCalls(weeks: 212...212) { memory.record(episode) }
        memory.learn(through: 212)
        #expect(memory.learnedThrough == 212)
        #expect(firstTime(for: memory) >= 1080)
    }

    @Test("Answers given in any order leave the record in order: no pattern is both confirmed and denied, none is in use twice, and none set aside is in use")
    func answersInAnyOrder() {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...109) + TimingRecord.byLot(weeks: 100...109) { memory.record(episode) }
        memory.learn(through: 105)
        var state: UInt64 = 11
        func next(_ below: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(below))
        }
        var week = 106
        for step in 0..<240 {
            let known = memory.found.map(\.pattern) + Array(memory.denied) + Array(memory.held) + Array(memory.confirmed.keys)
            guard !known.isEmpty else { break }
            let pattern = known.sorted(by: T.inOrder)[next(known.count)]
            switch next(8) {
            case 0: memory.answer(.yes, to: pattern, week: week)
            case 1: memory.answer(.no, to: pattern, week: week)
            case 2: memory.answer(nil, to: pattern, week: week)
            case 3: memory.narrow(pattern, to: "Call mum", week: week)
            case 4: memory.widen(pattern, example: "Call mum", week: week)
            case 5: memory.doNotUse(pattern)
            case 6: memory.useAgain(pattern)
            default: break
            }
            if step % 40 == 39, week <= 109 {
                memory.learn(through: week)
                week += 1
            }
            let confirmed = Set(memory.confirmed.keys)
            #expect(confirmed.isDisjoint(with: memory.denied), "step \(step)")
            #expect(confirmed.isDisjoint(with: memory.held), "step \(step)")
            #expect(memory.denied.isDisjoint(with: memory.held), "step \(step)")
            #expect(Set(memory.found.map(\.pattern)).count == memory.found.count, "step \(step)")
            #expect(memory.found.allSatisfy { !memory.held.contains($0.pattern) }, "step \(step)")
            #expect(memory.found.allSatisfy { !(memory.denied.contains($0.pattern) && $0.maySay) }, "step \(step)")
            if let question = memory.question {
                #expect(!memory.denied.contains(question.found.pattern) && !memory.held.contains(question.found.pattern), "step \(step)")
            }
        }
    }

    @Test("When a habit changes, what is suggested follows within six weeks")
    func changeOfHabit() {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...107) { memory.record(episode) }
        memory.learn(through: 107)
        #expect(firstTime(for: memory) >= 1080)
        // From week 108 the calls are made in the morning.
        var followed: Int?
        for week in 108...123 {
            for episode in morningCalls(weeks: week...week) { memory.record(episode) }
            memory.learn(through: week)
            if followed == nil, firstTime(for: memory) < 720 { followed = week - 107 }
        }
        Trial.note("changeOfHabit: after 8 weeks of evening calls, morning calls were put first after \(followed.map(String.init) ?? "more than 16") weeks; evening still listed as sure: \(memory.found.filter { $0.reliable && $0.amount > 0 }.count) patterns in favour at the end")
        #expect((followed ?? 99) <= 3)
    }

    @Test("When a habit the person said yes to changes, what is suggested follows what they do, or they are asked again")
    func confirmedHabitChanges() throws {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...107) { memory.record(episode) }
        memory.learn(through: 107)
        let evening = try #require(memory.found.filter(\.reliable).max { $0.gain < $1.gain })
        memory.answer(.yes, to: evening.pattern, week: 108)
        var followed: Int?
        var askedAgain: Int?
        for week in 108...123 {
            for episode in morningCalls(weeks: week...week) { memory.record(episode) }
            memory.learn(through: week)
            if followed == nil, firstTime(for: memory) < 720 { followed = week - 107 }
            if askedAgain == nil, memory.question?.found.pattern == evening.pattern { askedAgain = week - 107 }
        }
        Trial.note("confirmedHabitChanges: said yes to \(evening.pattern); morning put first after \(followed.map(String.init) ?? "more than 16") weeks; asked again after \(askedAgain.map(String.init) ?? "never") weeks; still confirmed at the end: \(memory.confirmed[evening.pattern] != nil)")
        #expect((followed ?? 99) <= 8 || askedAgain != nil)
    }

    @Test("A full record of three hundred times, forty names: the week's look at it is timed")
    func fullRecord() {
        var memory = T.Memory()
        let names = (0..<40).map { ["Call", "Email", "Pay", "Clean", "Write", "Buy", "Fix", "Book"][$0 % 8] + " thing \($0)" }
        var state: UInt64 = 5
        func next(_ below: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(below))
        }
        for index in 0..<300 {
            var one = TimingRecord.episode(week: 100 + index / 12, name: names[next(names.count)], weekday: 1 + next(7), at: 480)
            one.chosen = next(8) == 0 ? next(one.times.count) : min(one.times.count - 1, 20 + next(6))
            memory.record(one)
        }
        let clock = ContinuousClock()
        let began = clock.now
        memory.learn(through: 124)
        let took = clock.now - began
        Trial.note("fullRecord: 300 episodes, \(memory.looked) possible patterns looked at, \(memory.found.count) in use, the look took \(took)")
        #expect(memory.learnedThrough == 124)
        #expect(took < .seconds(300))
    }

    // MARK: What came of a task

    @Test("A time chosen and then not kept counts less, the more they usually tick what they plan; for someone who never ticks, it counts as before")
    func notKeptCountsLess() {
        var episode = TimingRecord.episode(week: 100, name: "Call mum", at: 540)
        #expect(episode.weight(ticks: 1) == 1)
        episode.outcome = .done
        #expect(episode.weight(ticks: 1) == 1)
        episode.outcome = .undone
        #expect(abs(episode.weight(ticks: 1) - T.Finding.notKept) < 1e-9)
        #expect(abs(episode.weight(ticks: T.Finding.ticksInFull) - T.Finding.notKept) < 1e-9)
        #expect(episode.weight(ticks: 0) == 1)
        #expect(episode.weight(ticks: 0.25) > T.Finding.notKept && episode.weight(ticks: 0.25) < 1)
    }

    /// Eight weeks of someone who plans three calls a week for the morning and two for the
    /// evening. With `outcomes`, the morning ones were never made and the evening ones were.
    private func falsePicks(outcomes: Bool) -> T.Memory {
        var memory = T.Memory()
        for week in 100...107 {
            for var episode in morningCalls(weeks: week...week) {
                if outcomes { episode.outcome = .undone }
                memory.record(episode)
            }
            for var episode in TimingRecord.eveningCalls(weeks: week...week).prefix(2) {
                if outcomes { episode.outcome = .done }
                memory.record(episode)
            }
        }
        memory.learn(through: 107)
        return memory
    }

    @Test("Someone who keeps planning calls for the morning and only makes the ones planned for the evening is offered the evening, once what came of them is known")
    func learnsFromWhatCameOfIt() {
        // By where they put them alone, the morning has it.
        #expect(firstTime(for: falsePicks(outcomes: false)) < 720)
        // By what came of them, the evening.
        #expect(firstTime(for: falsePicks(outcomes: true)) >= 1080)
    }

    @Test("A habit they said yes to that the last weeks go against is asked about again: yes keeps it and it is not doubted again for a season, no lets it go")
    func stillTrue() throws {
        func changed() throws -> (T.Memory, T.Pattern) {
            var memory = T.Memory()
            for episode in TimingRecord.eveningCalls(weeks: 100...107) { memory.record(episode) }
            memory.learn(through: 107)
            let evening = try #require(memory.found.filter(\.reliable).max { $0.gain < $1.gain })
            memory.answer(.yes, to: evening.pattern, week: 108)
            for week in 108...113 {
                for episode in morningCalls(weeks: week...week) { memory.record(episode) }
                memory.learn(through: week)
            }
            return (memory, evening.pattern)
        }
        var (memory, evening) = try changed()
        #expect(memory.doubted?.contains(evening) == true)
        let question = try #require(memory.question)
        #expect(question.found.pattern == evening)
        #expect(question.again == true)
        #expect(TaskTimingWords.patternQuestion(question).contains("still"))
        // While in doubt it is not given as a reason.
        #expect(!memory.found.contains { $0.pattern == evening && $0.maySay })

        // No: it goes, and nothing is held against it.
        memory.answer(.no, to: evening, week: 114)
        #expect(memory.confirmed[evening] == nil)
        #expect(!memory.denied.contains(evening))
        #expect(memory.doubted?.contains(evening) != true)
        #expect(memory.question == nil)

        // Yes: their word stands, and the same weeks do not put it in doubt again.
        (memory, evening) = try changed()
        memory.answer(.yes, to: evening, week: 114)
        #expect(memory.confirmed[evening] != nil)
        #expect(memory.found.contains { $0.pattern == evening && $0.confirmed })
        for episode in morningCalls(weeks: 114...114) { memory.record(episode) }
        memory.learn(through: 114)
        #expect(memory.doubted?.contains(evening) != true)
        #expect(memory.found.contains { $0.pattern == evening && $0.confirmed })
    }

    @Test("A steady habit is not counted as changed: eight weeks of evening calls and then eight more turn nothing")
    func steadyHabitDoesNotTurn() {
        var memory = T.Memory()
        for week in 100...115 {
            for episode in TimingRecord.eveningCalls(weeks: week...week) { memory.record(episode) }
            memory.learn(through: week)
        }
        #expect((memory.turns ?? [:]).isEmpty)
        #expect(memory.found.contains { $0.reliable })
        #expect(firstTime(for: memory) >= 1080)
    }

}
