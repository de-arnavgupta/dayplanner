import Foundation
import Testing
@testable import Planner

/// What the timing engine has learned, as Settings lists it, and what removing each thing does.
@Suite("Task timing: what was learned")
@MainActor
struct TaskTimingLearnedTests {
    typealias T = TaskTiming

    /// Ten weeks of calls put in the evening, learned from, with the pattern that was asked about.
    private func learned() throws -> (memory: T.Memory, pattern: T.Pattern) {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...109) { memory.record(episode) }
        memory.learn(through: 105)
        memory.learn(through: 109)
        return (memory, try #require(memory.question).found.pattern)
    }

    // MARK: The list

    @Test("With nothing learned the list is empty, and Settings says so")
    func nothingLearned() {
        let learned = T.Memory().learned
        #expect(learned.isEmpty)
        #expect(learned.count == 0)
        #expect(TaskTimingWords.learnedCount(learned) == "Nothing yet")
    }

    @Test("What the person said tasks take is listed by name as they wrote it, in order, with rides")
    func listed() {
        var memory = T.Memory()
        memory.correct([3, 0, 0], for: T.ActivityFacts(id: "a", title: "Gym", minutes: 45))
        memory.correct([3, 0, 1], for: T.ActivityFacts(title: " Cricket ", minutes: 180))
        memory.correct([0, 2, 0], for: T.ActivityFacts(title: "Stuff for Priya", minutes: 30))
        memory.setRoom(true, forEntryNamed: "Train to work")
        memory.setRoom(false, forEntryNamed: "Bus home")
        let learned = memory.learned
        #expect(learned.efforts.map(\.title) == ["Cricket", "Gym", "Stuff for Priya"])
        #expect(learned.efforts.map(\.id) == ["cricket", "gym", "stuff for priya"])
        #expect(learned.efforts.map(\.levels) == [[3, 0, 1], [3, 0, 0], [0, 2, 0]])
        #expect(learned.rooms.map(\.title) == ["Bus home", "Train to work"])
        #expect(learned.rooms.map(\.hasRoom) == [false, true])
        #expect(learned.patterns.isEmpty)
        #expect(learned.count == 5)
        #expect(learned.isEmpty == false)
        #expect(TaskTimingWords.learnedCount(learned) == "5 things")
        // Setting the same name again changes its row and adds none.
        memory.correct([1, 0, 0], for: T.ActivityFacts(title: "gym", minutes: 45))
        #expect(memory.learned.efforts.count == 3)
        #expect(memory.learned.efforts[1].levels == [1, 0, 0])
        #expect(memory.learned.efforts[1].title == "gym")
    }

    @Test("Times chosen alone are something learned, and are counted")
    func picksCount() {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 1...1) { memory.record(episode) }
        #expect(memory.learned.episodes == 3)
        #expect(memory.learned.isEmpty == false)
        #expect(memory.learned.count == 0)
        #expect(TaskTimingWords.timesChosen(5) == "5 times")
        #expect(TaskTimingWords.timesChosen(1) == "1 time")
    }

    // MARK: Removing

    @Test("Forgetting a name takes back all that was said under it: the name, its sort, the person in it and the activity itself")
    func forgetEffort() {
        var memory = T.Memory()
        let call = T.ActivityFacts(id: "task-1", title: "Call mum", minutes: 20)
        memory.correct([0, 0, 0], for: call)
        memory.askedTasks.insert("call mum")
        memory.correct([3, 0, 0], for: T.ActivityFacts(id: "task-2", title: "Gym", minutes: 45))
        #expect(T.describe(call, corrections: memory.corrections).people.source == .thisActivity)
        #expect(T.describe(T.ActivityFacts(title: "Lunch with mum", minutes: 60), corrections: memory.corrections).people.source == .samePerson)

        memory.forgetEffort(named: "call mum")
        #expect(memory.learned.efforts.map(\.title) == ["Gym"])
        // The very task it was set on is guessed from its name again.
        let again = T.describe(call, corrections: memory.corrections)
        #expect(again.people.source == .words)
        #expect(again.people.level == 1)
        // What it lent to mum is gone too.
        #expect(T.describe(T.ActivityFacts(title: "Lunch with mum", minutes: 60), corrections: memory.corrections).people.source == .words)
        #expect(memory.corrections.byPerson.isEmpty)
        // And it may be asked about again.
        #expect(!memory.askedTasks.contains("call mum"))
        // Other names are untouched.
        #expect(T.describe(T.ActivityFacts(id: "task-2", title: "Gym", minutes: 45), corrections: memory.corrections).body.source == .thisActivity)
    }

    @Test("Forgetting a ride means it is asked about again, and until then no call is offered during it")
    func forgetRoom() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let tomorrow = DayKeyFormatter.string(from: calendar.date(byAdding: .day, value: 1, to: today)!)
        let call = PlannerTask(title: "Call mum", durationMinutes: 20)
        let everything = [
            PlannerTask(title: "Train to work", dayKey: tomorrow, startMinuteOfDay: 500, durationMinutes: 40), call,
        ]
        let store = TaskTimingStore()
        let now = calendar.date(byAdding: .minute, value: 1200, to: today)!
        func answer() -> TaskTimingGatherer.Answer {
            TaskTimingGatherer.suggest(for: call, among: everything, chosenDay: nil, now: now, store: store, fallbackWake: 420, fallbackSleep: 1380)
        }
        store.change { $0.setRoom(true, forEntryNamed: "Train to work") }
        #expect(answer().rideToAskAbout == nil)
        #expect(answer().options.first?.time.host == "Train to work")
        #expect(store.memory.learned.rooms == [T.Learned.RoomRow(id: "train to work", title: "Train to work", hasRoom: true)])

        store.change { $0.forgetRoom(named: "train to work") }
        #expect(store.memory.learned.rooms.isEmpty)
        #expect(answer().rideToAskAbout == "Train to work")
        #expect(answer().rated.allSatisfy { $0.host == nil })
    }

    @Test("Forgetting everything leaves nothing: suggestions start again from a task's name alone")
    func forgetEverything() {
        var memory = T.Memory()
        memory.correct([3, 0, 0], for: T.ActivityFacts(title: "Gym", minutes: 45))
        memory.setRoom(true, forEntryNamed: "Train to work")
        for episode in TimingRecord.eveningCalls(weeks: 100...109) { memory.record(episode) }
        memory.learn(through: 109)
        #expect(memory.person().patterns.isEmpty == false)
        memory.forgetEverything()
        #expect(memory == T.Memory())
        #expect(memory.learned.isEmpty)
        #expect(memory.person().patterns.isEmpty)
    }

    // MARK: Patterns, changed from the list

    @Test("A pattern is listed with what was counted, and can be confirmed, denied, set aside and taken back")
    func patternStandings() throws {
        var (memory, pattern) = try learned()
        func row() -> T.PatternRow? { (memory.learned.patterns + memory.learned.leanings).first { $0.found.pattern == pattern } }
        #expect(row()?.standing == .reliable)
        #expect(row().map(TaskTimingWords.patternNote)?.hasSuffix("Not confirmed.") == true)
        #expect(row()?.examples.isEmpty == false)

        // "That Is Right".
        memory.answer(.yes, to: pattern, week: 110)
        #expect(row()?.standing == .confirmed)
        #expect(row().map(TaskTimingWords.patternNote)?.hasSuffix("You said this is right.") == true)
        #expect(memory.question == nil)

        // "Not Right": it stays listed as their answer, and is never given as a reason.
        memory.answer(.no, to: pattern, week: 110)
        #expect(row()?.standing == .saidNo)
        #expect(row().map(TaskTimingWords.patternNote) == "Not how you plan, you said. It is never given as a reason.")
        #expect(memory.person().patterns.first { $0.pattern == pattern }?.maySay == false)

        // "Do Not Use This": out of use, and still listed so it can be taken back.
        memory.doNotUse(pattern)
        #expect(row()?.standing == .notUsed)
        #expect(memory.person().patterns.contains { $0.pattern == pattern } == false)
        #expect(row().map(TaskTimingWords.patternNote) == "Not used. You said so.")

        // "Use Again": it leaves the list until it is found again.
        memory.useAgain(pattern)
        #expect(row() == nil)
    }

    @Test("What is not sure enough to state is listed apart, and counts as nothing learned")
    func leanings() {
        var memory = T.Memory()
        for episode in TimingRecord.byLot(weeks: 100...111) { memory.record(episode) }
        memory.learn(through: 111)
        let learned = memory.learned
        #expect(learned.patterns.isEmpty)
        #expect(learned.count == 0)
        #expect(learned.leanings.allSatisfy { $0.standing == .unsure })
        #expect(learned.leanings.map(TaskTimingWords.patternNote).allSatisfy { $0.hasSuffix("May be chance.") })
        #expect(learned.looked > 100)
        #expect(memory.question == nil)
    }

    // MARK: Kept

    @Test("What was saved before names were kept as written still reads, and shows the name with a capital")
    func olderFile() throws {
        var memory = T.Memory()
        memory.correct([3, 0, 0], for: T.ActivityFacts(id: "a", title: "Problem set", minutes: 60))
        memory.setRoom(true, forEntryNamed: "Train to work")
        let data = try JSONEncoder().encode(memory)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var corrections = try #require(json["corrections"] as? [String: Any])
        #expect(corrections["titles"] != nil)
        corrections["titles"] = nil
        corrections["namesOfActivities"] = nil
        json["corrections"] = corrections
        #expect(json["roomTitles"] != nil)
        json["roomTitles"] = nil
        let older = try JSONSerialization.data(withJSONObject: json)
        let back = try JSONDecoder().decode(T.Memory.self, from: older)
        #expect(back.learned.efforts.map(\.title) == ["Problem set"])
        #expect(back.learned.rooms.map(\.title) == ["Train to work"])
        #expect(back.corrections.byName == memory.corrections.byName)
    }

    @Test("A change made through the store is kept, and a removal too")
    func storeKeepsRemovals() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("learned-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TaskTimingStore(url: url)
        store.change { $0.correct([3, 0, 0], for: T.ActivityFacts(title: "Gym", minutes: 45)) }
        store.change { $0.correct([0, 3, 0], for: T.ActivityFacts(title: "Essay", minutes: 60)) }
        store.change { $0.forgetEffort(named: "gym") }
        #expect(TaskTimingStore(url: url).memory.learned.efforts.map(\.title) == ["Essay"])
        store.change { $0.forgetEverything() }
        #expect(TaskTimingStore(url: url).memory == T.Memory())
    }

    // MARK: Words

    @Test("The list says how tiredness is counted, and what a ride is good for")
    func words() {
        #expect(TaskTimingWords.tiredness(usesOneNumber: false) == "By kind")
        #expect(TaskTimingWords.tiredness(usesOneNumber: true) == "As one thing")
        #expect(TaskTimingWords.room(true) == "Good for calls")
        #expect(TaskTimingWords.room(false) == "Not for calls")
        let one = T.Learned(efforts: [T.Learned.EffortRow(id: "gym", title: "Gym", levels: [3, 0, 0])])
        #expect(TaskTimingWords.learnedCount(one) == "1 thing")
    }
}
