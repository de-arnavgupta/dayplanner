import Foundation
import Testing
@testable import Planner

/// Made-up records for the tests of what is learned.
enum TimingRecord {
    typealias T = TaskTiming

    static let study = T.Entry(name: "Study", start: 600, end: 720, levels: [0, 2, 0])

    /// One time a task was given a time: two days, with the half hours from 08:00 to 21:30 open
    /// around what is planned. The person put it at `start` on the first day, or the second.
    static func episode(
        week: Int, name: String, shares: [Double] = [0, 0, 1.0 / 3], weekday: Int = 3, at start: Int, onDay day: Int = 0,
        entries: [T.Entry] = [study], how: T.Episode.How = .byHand
    ) -> T.Episode {
        let days = (0..<2).map {
            T.DayShot(ahead: $0, weekday: (weekday + $0 - 1) % 7 + 1, wake: 420, bedtime: 1380, entries: entries)
        }
        var times: [T.OpenTime] = []
        for number in 0..<2 {
            for minute in stride(from: 480, through: 1290, by: 30) where !entries.contains(where: { $0.start < minute + 30 && $0.end > minute }) {
                let wait = Double(number * 1440 + minute - 480) / 60
                times.append(T.OpenTime(day: number, start: minute, carried: [0, 0, 0], one: 0, wait: wait, general: -T.Number.waitCost * wait, parts: [-T.Number.waitCost * wait, 0, 0, 0]))
            }
        }
        let chosen = times.firstIndex { $0.day == day && $0.start == start } ?? 0
        return T.Episode(week: week, name: name, shares: shares, length: 30, days: days, times: times, chosen: chosen, how: how)
    }

    /// Someone who puts calls between 19:00 and 20:00, three a week, on either day.
    static func eveningCalls(weeks: ClosedRange<Int>, how: T.Episode.How = .byHand) -> [T.Episode] {
        let names = ["Call mum", "Call dad", "Call the bank"]
        return weeks.flatMap { week in
            (0..<3).map { number in
                episode(
                    week: week, name: names[number], weekday: 2 + (week + number) % 5,
                    at: 1140 + 30 * ((week + number) % 3), onDay: (week + number) % 2, how: how
                )
            }
        }
    }

    /// Someone whose times follow nothing: each is drawn by lot from the times that were open.
    static func byLot(weeks: ClosedRange<Int>, aWeek: Int = 5, seed: UInt64 = 7) -> [T.Episode] {
        var state = seed
        func next(_ below: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(below))
        }
        let names = ["Call mum", "Essay draft", "Pay rent", "Gym", "Laundry", "Email Priya"]
        return weeks.flatMap { week in
            (0..<aWeek).map { number in
                var one = episode(week: week, name: names[next(names.count)], weekday: 2 + (week + number) % 5, at: 480)
                one.chosen = next(one.times.count)
                return one
            }
        }
    }

    /// Eight times half an hour apart on one day, with what is carried falling by 0.4 a step, of
    /// one kind or as one number. For the reading of tiredness.
    static func strained(week: Int, shares: [Double], carried kind: T.Kind?, one: Bool = false, chosen: Int) -> T.Episode {
        let times = (0..<8).map { step -> T.OpenTime in
            let left = max(0, 2.0 - 0.4 * Double(step))
            var carried = [0.0, 0.0, 0.0]
            if let kind { carried[kind.rawValue] = left }
            let wait = 0.5 * Double(step)
            return T.OpenTime(day: 0, start: 600 + 30 * step, carried: carried, one: one ? left : 0, wait: wait, general: -T.Number.waitCost * wait)
        }
        let day = T.DayShot(ahead: 0, weekday: 3, wake: 420, bedtime: 1380, entries: [])
        return T.Episode(week: week, name: "Essay", shares: shares, length: 30, days: [day], times: times, chosen: chosen)
    }
}

/// What the timing engine learns from the times a person gives their tasks.
@Suite("Task timing: learning")
struct TaskTimingLearningTests {
    typealias T = TaskTiming

    private let evening = T.Fact(family: .part, value: "evening")
    private let calls = T.Rung(level: .word, value: "call")

    private func week(_ blocks: [T.Block] = []) -> [T.Day] {
        [T.Day(daysAway: 0, wake: 420, bedtime: 1380, blocks: blocks, weekday: 3)]
            + (1..<7).map { T.Day(daysAway: $0, wake: 420, bedtime: 1380, blocks: [], weekday: (3 + $0 - 1) % 7 + 1) }
    }

    // MARK: Ladders and facts

    @Test("A task's ladder runs from its name, through the words in it, to any task")
    func ladder() {
        let rungs = T.rungs(name: "Call Mum!", shares: [0, 0, 1.0 / 3])
        #expect(rungs.first == T.Rung(level: .name, value: "call mum"))
        #expect(rungs.contains(T.Rung(level: .word, value: "call")))
        #expect(rungs.contains(T.Rung(level: .word, value: "mum")))
        #expect(rungs.contains(T.Rung(level: .takes, value: "little")))
        #expect(rungs.last == .any)
        // Short words are not rungs, and a heavy task says what it is heavy on.
        let essay = T.rungs(name: "Do an essay", shares: [0, 1, 0])
        #expect(essay.contains(T.Rung(level: .word, value: "do")) == false)
        #expect(essay.contains(T.Rung(level: .word, value: "essay")))
        #expect(essay.contains(T.Rung(level: .takes, value: "1")))
        // Two names share a rung only through a word they share.
        #expect(Set(rungs).intersection(T.rungs(name: "Call dad", shares: [0, 0, 1.0 / 3])).contains(calls))
    }

    @Test("A time is described by plain facts: the clock, the day, and what is around it")
    func facts() {
        let cricket = T.Entry(name: "Cricket", start: 840, end: 1020, levels: [3, 0, 1])
        let day = T.Prepared(T.DayShot(ahead: 1, weekday: 6, wake: 420, bedtime: 1380, entries: [cricket]))
        let after = T.facts(start: 1030, length: 30, host: nil, carried: [1.2, 0, 0], on: day)
        #expect(after.contains(T.Fact(family: .hour, value: "17")))
        #expect(after.contains(evening))
        #expect(after.contains(T.Fact(family: .weekday, value: "6")))
        #expect(after.contains(T.Fact(family: .dayKind, value: "working")))
        #expect(after.contains(T.Fact(family: .weekdayPart, value: "6 evening")))
        #expect(after.contains(T.Fact(family: .ahead, value: "1")))
        #expect(after.contains(T.Fact(family: .carrying, value: "0")))
        #expect(after.contains(T.Fact(family: .after, value: "straight", entry: T.Rung(level: .name, value: "cricket"))))
        #expect(after.contains(T.Fact(family: .after, value: "near", entry: T.Rung(level: .takes, value: "0"))))
        #expect(after.contains(T.Fact(family: .after, value: "near", entry: .any)))
        #expect(after.contains(T.Fact(family: .nothingAfter)))
        #expect(after.contains { $0.family == .before } == false)
        // Hours later it is not after Cricket any more, and the morning is before it.
        let later = T.facts(start: 1200, length: 30, host: nil, carried: [0.2, 0, 0], on: day)
        #expect(later.contains { $0.family == .after } == false)
        let morning = T.facts(start: 780, length: 30, host: nil, carried: [0, 0, 0], on: day)
        #expect(morning.contains(T.Fact(family: .before, value: "straight", entry: T.Rung(level: .name, value: "cricket"))))
        #expect(morning.contains(T.Fact(family: .nothingBefore)))
        // With no weekday known, nothing is said of the day.
        let unknown = T.facts(start: 600, length: 30, host: nil, carried: [0, 0, 0], on: T.Prepared(T.DayShot(ahead: 0, weekday: 0, wake: 420, bedtime: 1380, entries: [])))
        #expect(unknown.contains { $0.family == .weekday || $0.family == .dayKind } == false)
    }

    // MARK: Finding

    @Test("A pattern is found from the record alone: calls put in the evening, at the rung the calls share")
    func found() throws {
        let findings = T.findPatterns(in: TimingRecord.eveningCalls(weeks: 100...109), through: 109)
        let first = try #require(findings.found.first)
        #expect(first.reliable)
        #expect(first.amount > 0)
        #expect(first.pattern.fact.family.isAround == false)
        // All three names are on the rung, so it is not about one of them.
        #expect(first.pattern.rung.level != .name)
        #expect(first.open == 30)
        #expect(first.taken >= 20)
        #expect(Double(first.taken) > first.expected * 2)
        #expect(findings.looked > 50)
        // The same record gives the same answer every time.
        #expect(T.findPatterns(in: TimingRecord.eveningCalls(weeks: 100...109), through: 109) == findings)
    }

    @Test("A record with nothing in it gives nothing sure enough to state")
    func nothingToFind() {
        let findings = T.findPatterns(in: TimingRecord.byLot(weeks: 100...111), through: 111)
        #expect(findings.looked > 100)
        #expect(findings.found.contains(where: \.reliable) == false)
        #expect(findings.found.contains(where: \.maySay) == false)
    }

    @Test("A pattern needs six episodes of its own, and weeks not yet over are not learned from")
    func needsEvidence() {
        let few = Array(TimingRecord.eveningCalls(weeks: 100...101).prefix(5))
        #expect(T.findPatterns(in: few, through: 101).found.isEmpty)
        #expect(T.findPatterns(in: TimingRecord.eveningCalls(weeks: 100...109), through: 99).found.isEmpty)
    }

    @Test("A first suggestion simply taken says a quarter as much: a habit must not feed itself")
    func takenSuggestionsCountLess() throws {
        let byHand = try #require(T.findPatterns(in: TimingRecord.eveningCalls(weeks: 100...103), through: 103).found.first)
        let taken = T.findPatterns(in: TimingRecord.eveningCalls(weeks: 100...103, how: .firstSuggestion), through: 103).found.first
        #expect((taken?.gain ?? 0) < byHand.gain / 2)
    }

    @Test("A pattern about what is around a time comes into use only past the higher bar")
    func aroundNeedsMore() {
        // Calls never go straight after Gym, and Gym moves about, so the clock does not explain it.
        var record: [T.Episode] = []
        for week in 100...111 {
            for number in 0..<4 {
                let gymEnds = 600 + 120 * ((week + number) % 5)
                let gym = T.Entry(name: "Gym", start: gymEnds - 60, end: gymEnds, levels: [3, 0, 0])
                var one = TimingRecord.episode(week: week, name: "Call mum", weekday: 2 + number, at: 480, entries: [gym])
                let open = one.times.indices.filter { one.times[$0].day == 0 && !(gymEnds...(gymEnds + 120)).contains(one.times[$0].start) }
                one.chosen = open[(week * 7 + number * 3) % open.count]
                record.append(one)
            }
        }
        let findings = T.findPatterns(in: record, through: 111)
        let bar = log(Double(findings.looked))
        #expect(findings.found.contains { $0.pattern.fact.family.isAround })
        #expect(findings.found.filter { $0.pattern.fact.family.isAround }.allSatisfy { $0.gain > bar && $0.amount < 0 })
    }

    // MARK: The general weights

    /// Four tasks a week, each put at the same time of the first day or the second.
    private func choosing(weeks: ClosedRange<Int>, at start: Int, onDay day: Int) -> [T.Episode] {
        weeks.flatMap { week in
            (0..<4).map { TimingRecord.episode(week: week, name: ["Essay draft", "Pay rent", "Gym", "Laundry"][$0], weekday: 2 + $0, at: start, onDay: day) }
        }
    }

    @Test("A general weight is fitted to the choices: for someone who never takes the soonest time, sooner stops counting")
    func weightFitted() {
        let findings = T.findPatterns(in: choosing(weeks: 100...107, at: 1290, onDay: 1), through: 107)
        #expect(findings.weights[0] < 0.5)
        // Nothing in this record says anything of the other three, so they stay where they started.
        #expect(Array(findings.weights.dropFirst()) == [1, 1, 1])
        #expect(findings.weights.allSatisfy { $0 >= 0 && $0 <= T.Finding.weightLimit })
        // It is kept, used for the person, and said in words.
        var memory = T.Memory()
        for episode in choosing(weeks: 100...107, at: 1290, onDay: 1) { memory.record(episode) }
        memory.learn(through: 107)
        #expect(memory.weights == findings.weights)
        #expect(memory.person().weights == findings.weights)
        #expect(TaskTimingWords.weights(memory.learned.weights) == "From Your Choices")
        #expect(TaskTimingWords.weightsNote(memory.learned.weights)?.contains("getting a task done sooner") == true)
    }

    @Test("A fit that does not hold from one stretch of weeks to the next is not used: the starting weights stand")
    func weightGuarded() {
        // The soonest time one week and the latest the next. Whatever is fitted on some weeks
        // predicts the others worse than the starting weights do.
        let record = (100...107).flatMap { choosing(weeks: $0...$0, at: $0 % 2 == 0 ? 480 : 1290, onDay: $0 % 2) }
        #expect(T.findPatterns(in: record, through: 107).weights == T.Person.startingWeights)
        // The same holds of four weeks one way and then four the other, taken as one record.
        // (Looked at with the last weeks in mind, that is a habit that changed, and the later
        // weeks are followed: see the edge cases of learning.)
        let turned = choosing(weeks: 100...103, at: 480, onDay: 0) + choosing(weeks: 104...107, at: 1290, onDay: 1)
        #expect(T.findPatterns(in: turned, through: 107, checksRecent: false).weights == T.Person.startingWeights)
        // One week is no test at all, and a record that kept no ratings has nothing to fit.
        #expect(T.findPatterns(in: choosing(weeks: 100...100, at: 1290, onDay: 1), through: 100).weights == T.Person.startingWeights)
        var bare = choosing(weeks: 100...107, at: 1290, onDay: 1)
        for index in bare.indices {
            for time in bare[index].times.indices { bare[index].times[time].parts = nil }
        }
        #expect(T.findPatterns(in: bare, through: 107).weights == T.Person.startingWeights)
        var memory = T.Memory()
        for episode in record { memory.record(episode) }
        memory.learn(through: 107)
        #expect(memory.weights == nil)
        #expect(TaskTimingWords.weights(memory.learned.weights) == "As at the Start")
        #expect(TaskTimingWords.weightsNote(memory.learned.weights) == nil)
    }

    @Test("A person's own weights change what is suggested, and the record still holds the ratings as they are for everyone")
    func weightsUsed() throws {
        let cricket = T.Block(title: "Cricket", start: 840, end: 1020, profile: T.Profile(levels: [3, 0, 0]))
        let days = week([cricket])
        let gym = T.TaskFacts(name: "Gym", length: 45, profile: T.Profile(levels: [3, 0, 0]))
        // By the starting weights, Gym straight after Cricket is put off.
        let usual = T.suggest(task: gym, allowed: days, personChoseDay: false, now: 1020)
        #expect(usual.options.first?.label == .suggested)
        // For someone whose choices never showed tiredness counting, it is not.
        var person = T.Person()
        person.weights = [1, 0, 1, 1]
        let theirs = T.suggest(task: gym, allowed: days, personChoseDay: false, now: 1020, person: person)
        #expect(theirs.options.first?.label == .asNow)
        let first = try #require(theirs.rated.first)
        #expect(first.share(.strain) == 0)
        #expect((first.plain?[1] ?? 0) < 0)
        // Recorded, the two are the same: the weights are the person's, the ratings are not.
        func recorded(_ suggestion: T.Suggestion) -> T.Episode? {
            T.episode(from: suggestion.rated, days: days, chosenDaysAway: 1, chosenStart: 420, task: gym, shown: [], how: .byHand, week: 7)
        }
        let plain = try #require(recorded(usual))
        #expect(recorded(theirs) == plain)
        #expect(plain.times[0].parts?.count == T.Rating.fitted.count)
        #expect(plain.times[0].mark(with: T.Person.startingWeights) == plain.times[0].general)
        #expect(plain.times[0].mark(with: [1, 0, 1, 1]) > plain.times[0].general)
    }

    @Test("The rehearsal's made-up record gives patterns sure enough to state, and one to ask about")
    func rehearsal() {
        var memory = T.Memory()
        memory.episodes = PlannerApp.rehearsalRecord(endingBefore: 200)
        memory.learn(through: 194)
        memory.learn(through: 199)
        #expect(memory.found.filter(\.reliable).count >= 2)
        #expect(memory.question != nil)
    }

    @Test("The weights are said in words only where they moved")
    func weightWords() {
        #expect(TaskTimingWords.weightsNote([1, 1, 1, 1]) == nil)
        #expect(TaskTimingWords.weights([1, 1, 1, 1]) == "As at the Start")
        // The smallest move is said too: what is in use is never called the start.
        #expect(TaskTimingWords.weights([0.97, 1, 1, 1]) == "From Your Choices")
        #expect(TaskTimingWords.weightsNote([0.97, 1.3, 1, 1])?.hasPrefix("In the times you choose, getting a task done sooner counts 3% less than at the start; tiredness carried into a task counts 30% more than at the start.") == true)
        let two = 2.0.formatted(.number.precision(.fractionLength(1)))
        #expect(TaskTimingWords.weightsNote([0, 2, 1, 1]) == "In the times you choose, getting a task done sooner does not count; tiredness carried into a task counts \(two) times as much as at the start. This is used only while it predicts weeks it was not worked out from better than the starting weights do.")
    }

    // MARK: Using what was found

    @Test("A pattern sure enough to state orders the times and is given as a reason, with its count")
    func saidWithItsCount() throws {
        var person = T.Person()
        person.patterns = [T.Found(pattern: T.Pattern(rung: calls, fact: evening), amount: 2, gain: 20, open: 11, taken: 9, expected: 2, reliable: true)]
        let task = T.TaskFacts(name: "Call grandma", length: 20, profile: T.Profile(levels: [0, 0, 1]))
        let suggestion = T.suggest(task: task, allowed: week(), personChoseDay: false, now: 540, person: person)
        let top = try #require(suggestion.options.first)
        #expect(top.label == .suggested)
        #expect(top.time.start == 1020)
        #expect(top.reason == .favours(.learned))
        #expect(top.time.learnedFor?.pattern.rung == calls)
        // A task that is not on the rung is not touched by it.
        let other = T.TaskFacts(name: "Essay draft", length: 20, profile: T.Profile(levels: [0, 2, 0]))
        #expect(T.suggest(task: other, allowed: week(), personChoseDay: false, now: 540, person: person).options.first?.label == .asNow)
    }

    @Test("A pattern that is not sure moves the order and is never given as a reason")
    func unsureSaysNothing() throws {
        var person = T.Person()
        person.patterns = [T.Found(pattern: T.Pattern(rung: calls, fact: evening), amount: 2, gain: 1.5, open: 7, taken: 4, expected: 2)]
        let task = T.TaskFacts(name: "Call grandma", length: 20, profile: T.Profile(levels: [0, 0, 1]))
        let top = try #require(T.suggest(task: task, allowed: week(), personChoseDay: false, now: 540, person: person).options.first)
        #expect(top.time.start == 1020)
        #expect(top.reason != .favours(.learned))
        #expect(top.time.learnedFor == nil)
    }

    @Test("A caution rests on a pattern only once the person said yes to it")
    func cautionNeedsAYes() throws {
        let morning = T.Pattern(rung: calls, fact: T.Fact(family: .part, value: "morning"))
        var found = T.Found(pattern: morning, amount: -1.5, gain: 20, open: 12, taken: 1, expected: 4, reliable: true)
        let task = T.TaskFacts(name: "Call grandma", length: 20, profile: T.Profile(levels: [0, 0, 1]))
        var person = T.Person()
        person.patterns = [found]
        let unconfirmed = T.suggest(task: task, allowed: week(), personChoseDay: false, now: 540, person: person)
        #expect(unconfirmed.options.allSatisfy { $0.time.caution == nil })
        #expect(unconfirmed.options.first?.time.start == 720)
        found.confirmed = true
        person.patterns = [found]
        let confirmed = T.suggest(task: task, allowed: week(), personChoseDay: false, now: 540, person: person)
        let first = try #require(confirmed.options.first { $0.label == .nextFreeTime })
        #expect(first.reason == .caution(.learned))
    }

    // MARK: Saying and asking

    /// Ten weeks of calls put in the evening, looked at after six weeks and again after ten, so
    /// that what was found has stayed reliable long enough to be asked about.
    private func learned() -> T.Memory {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...109) { memory.record(episode) }
        memory.learn(through: 105)
        memory.learn(through: 109)
        return memory
    }

    @Test("A pattern that has stayed reliable four weeks is asked about once, with its count, in their own names")
    func question() throws {
        var memory = T.Memory()
        for episode in TimingRecord.eveningCalls(weeks: 100...109) { memory.record(episode) }
        memory.learn(through: 105)
        let early = Set(memory.found.filter(\.reliable).map(\.pattern))
        #expect(early.isEmpty == false)
        #expect(early.allSatisfy { memory.since[$0] == 105 })
        #expect(memory.question == nil)
        memory.learn(through: 108)
        #expect(memory.question == nil)
        memory.learn(through: 109)
        let question = try #require(memory.question)
        #expect(early.contains(question.found.pattern))
        #expect(["Call mum", "Call dad", "Call the bank"].contains(question.example ?? ""))
        #expect(TaskTimingWords.question(.pattern(question)).hasPrefix("Do you usually plan "))
        #expect(TaskTimingWords.questionNote(.pattern(question)).contains("of the \(question.found.open) times you could"))
        // Learning the same week again asks nothing new.
        let before = memory
        memory.learn(through: 109)
        #expect(memory == before)
    }

    @Test("Yes: it may be given as a reason, and it stays in use whatever the record says later")
    func yes() throws {
        var memory = learned()
        let pattern = try #require(memory.question).found.pattern
        memory.answer(.yes, to: pattern, week: 110)
        #expect(memory.question == nil)
        #expect(memory.standing(of: try #require(memory.found.first { $0.pattern == pattern })) == .confirmed)
        #expect(memory.person().patterns.first { $0.pattern == pattern }?.maySay == true)
        // Twenty weeks of choices by lot later, it is still in use, and not asked about again.
        for episode in TimingRecord.byLot(weeks: 110...129) { memory.record(episode) }
        memory.learn(through: 129)
        let kept = try #require(memory.found.first { $0.pattern == pattern })
        #expect(kept.confirmed)
        #expect(kept.amount > 0)
        #expect(memory.question?.found.pattern != pattern)
    }

    @Test("No: never given as a reason, never asked about again, cut at once, and what they do next decides")
    func no() throws {
        var memory = learned()
        let asked = try #require(memory.question).found
        memory.answer(.no, to: asked.pattern, week: 110)
        let cut = try #require(memory.found.first { $0.pattern == asked.pattern })
        #expect(cut.maySay == false)
        #expect(abs(cut.amount) < abs(asked.amount) / 2)
        #expect(memory.standing(of: cut) == .saidNo)
        // They go on doing it: it can come back into the order, and is still never said or asked.
        for episode in TimingRecord.eveningCalls(weeks: 110...119) { memory.record(episode) }
        memory.learn(through: 119)
        #expect(memory.found.first { $0.pattern == asked.pattern }?.maySay != true)
        #expect(memory.question?.found.pattern != asked.pattern)
    }

    @Test("\"Do not use this\" takes it out of use and out of the search, until it is taken back")
    func doNotUse() throws {
        var memory = learned()
        let pattern = try #require(memory.question).found.pattern
        memory.doNotUse(pattern)
        #expect(memory.found.contains { $0.pattern == pattern } == false)
        #expect(memory.question == nil)
        #expect(memory.learned.patterns.contains { $0.found.pattern == pattern && $0.standing == .notUsed })
        for episode in TimingRecord.eveningCalls(weeks: 110...113) { memory.record(episode) }
        memory.learn(through: 113)
        #expect(memory.found.contains { $0.pattern == pattern } == false)
        memory.useAgain(pattern)
        for episode in TimingRecord.eveningCalls(weeks: 114...114) { memory.record(episode) }
        memory.learn(through: 114)
        #expect(memory.learned.patterns.contains { $0.standing == .notUsed } == false)
    }

    @Test("\"Only this one\" moves a pattern down to one task, and \"more than that\" moves it up a rung")
    func narrowAndWiden() throws {
        var memory = learned()
        let asked = try #require(memory.question)
        let pattern = asked.found.pattern
        let example = try #require(asked.example)
        var narrowed = memory
        narrowed.narrow(pattern, to: example, week: 110)
        let name = T.Pattern(rung: T.Rung(level: .name, value: T.nameKey(example)), fact: pattern.fact)
        #expect(narrowed.confirmed[name] != nil)
        #expect(narrowed.denied.contains(pattern))
        #expect(narrowed.found.first { $0.pattern == name }?.confirmed == true)
        #expect(narrowed.question == nil)

        let wider = try #require(memory.wider(than: pattern, example: example))
        #expect(wider.level.rawValue > pattern.rung.level.rawValue)
        memory.widen(pattern, example: example, week: 110)
        #expect(memory.confirmed[T.Pattern(rung: wider, fact: pattern.fact)] != nil)
        #expect(memory.question == nil)
        // Nothing is broader than any task.
        #expect(memory.wider(than: T.Pattern(rung: .any, fact: pattern.fact), example: example) == nil)
    }

    @Test("A question left unanswered is not put again for a season")
    func askingSparingly() throws {
        var memory = learned()
        let pattern = try #require(memory.question).found.pattern
        memory.answer(nil, to: pattern, week: 110)
        #expect(memory.question == nil)
        for episode in TimingRecord.eveningCalls(weeks: 110...124) { memory.record(episode) }
        memory.learn(through: 121)
        #expect(memory.question?.found.pattern != pattern)
        memory.learn(through: 124)
        #expect(memory.passedOver[pattern] == 110)
    }

    // MARK: One number beside the three kinds

    @Test("One number is used once it has predicted the choices better four weeks running, and three kinds come back the same way")
    func oneNumber() {
        var memory = T.Memory()
        for week in 100...103 {
            for _ in 0..<5 { memory.record(TimingRecord.strained(week: week, shares: [0, 1, 0], carried: nil, one: true, chosen: 4)) }
        }
        memory.learn(through: 102)
        #expect(memory.usesOneNumber == false)
        memory.learn(through: 103)
        #expect(memory.usesOneNumber)
        #expect(memory.person().usesOneNumber)
        // Then four weeks where the kind matters and the one number sees nothing.
        for week in 104...107 {
            for _ in 0..<5 { memory.record(TimingRecord.strained(week: week, shares: [0, 1, 0], carried: .mind, chosen: 4)) }
        }
        memory.learn(through: 106)
        #expect(memory.usesOneNumber)
        memory.learn(through: 107)
        #expect(memory.usesOneNumber == false)
    }

    @Test("Under one number, a heavy load of any kind counts against the task")
    func oneNumberStrain() {
        var person = T.Person()
        person.high = [1, 1, 1]
        person.highOne = 1
        person.spentHigh = [2, 2, 2]
        person.spentHighOne = 2
        person.highIsOwn = true
        let cricket = T.Block(title: "Cricket", start: 840, end: 1020, profile: T.Profile(levels: [3, 0, 0]))
        let essay = T.TaskFacts(length: 60, profile: T.Profile(levels: [0, 3, 0]))
        // With kinds, an essay after Cricket is fine.
        #expect(T.suggest(task: essay, allowed: week([cricket]), personChoseDay: false, now: 1020, person: person).options.count == 1)
        person.usesOneNumber = true
        let one = T.suggest(task: essay, allowed: week([cricket]), personChoseDay: false, now: 1020, person: person)
        #expect(one.options.first?.label == .suggested)
        #expect(one.first?.caution == .strain)
    }

    @Test("Choices are read by what was spent where the record holds it, and as before where it does not")
    func likelihoodBySpent() {
        let day = T.DayShot(ahead: 0, weekday: 3, wake: 420, bedtime: 1380, entries: [])
        func episode(spent: [Double]?, one: Double?) -> T.Episode {
            let tired = T.OpenTime(day: 0, start: 600, carried: [0.4, 0, 0], one: 0.4, wait: 0, general: 0, spent: spent, spentOne: one)
            let rested = T.OpenTime(day: 0, start: 900, carried: [0, 0, 0], one: 0, wait: 0, general: 0, spent: spent.map { _ in [0, 0, 0] }, spentOne: one.map { _ in 0 })
            return T.Episode(week: 1, name: "Gym", shares: [1, 0, 0], length: 30, days: [day], times: [tired, rested], chosen: 1)
        }
        // An older record: under half of the high carried said nothing, so the two times were even.
        let older = episode(spent: nil, one: nil)
        #expect(abs(T.likelihood(of: [older]) - log(0.5)) < 1e-9)
        #expect(abs(T.likelihoodOne(of: [older]) - log(0.5)) < 1e-9)
        // With what was spent: 0.15 over the floor at weight 3 makes the rested time the likelier.
        let newer = episode(spent: [0.4, 0, 0], one: 0.4)
        let expected = -log(1 + exp(-0.45))
        #expect(abs(T.likelihood(of: [newer]) - expected) < 1e-9)
        #expect(abs(T.likelihoodOne(of: [newer]) - expected) < 1e-9)
        #expect(newer.isSound)
        // A damaged figure makes the episode unfit to learn from.
        #expect(episode(spent: [0.4, 0], one: 0.4).isSound == false)
        #expect(episode(spent: [0.4, .nan, 0], one: 0.4).isSound == false)
    }

    // MARK: The record

    @Test("An episode keeps the time chosen among the times that were open, what each day held, and how it was chosen")
    func recordingAnEpisode() throws {
        let cricket = T.Block(title: "Cricket", start: 840, end: 1020, profile: T.Profile(levels: [3, 0, 0]))
        let days = week([cricket])
        let task = T.TaskFacts(name: "Gym", length: 45, profile: T.Profile(levels: [3, 0, 0]))
        let suggestion = T.suggest(task: task, allowed: days, personChoseDay: false, now: 1020)
        let shown = suggestion.options.map(\.time)
        let episode = try #require(T.episode(
            from: suggestion.rated, days: days, chosenDaysAway: 1, chosenStart: 425, task: task, shown: shown, how: .byHand, week: 7
        ))
        #expect(episode.start == 420)
        #expect(episode.name == "Gym")
        #expect(episode.shares == [1, 0, 0])
        #expect(episode.how.weight == 1)
        // Seven days were open, thinned to what is kept, with the time chosen and the ones shown among them.
        #expect(episode.times.count == T.Finding.timesKept)
        #expect(episode.days.count == 7)
        #expect(episode.days[0].entries.map(\.name) == ["Cricket"])
        #expect(episode.days[0].weekday == 3)
        #expect(episode.shown.count == shown.count)
        // The first open time is straight after Cricket, and carries most.
        #expect(episode.times[0].wait == 0)
        #expect(episode.times[0].carried[0] > 1)
        #expect(episode.times[episode.chosen].carried[0] < 0.1)
        // What was spent is kept beside it: three hours of Cricket against a stand-in high of two and a half.
        #expect(episode.times[0].spent?[0] == 1.2)
        #expect((episode.times[episode.chosen].spent?[0] ?? 1) < 0.1)
        #expect(episode.times[0].spentOne == 1.2)
        #expect(episode.times[episode.chosen].wait == 14)
        // What the general ratings gave each time is kept, without anything learned.
        #expect(episode.times[0].general < episode.times[episode.chosen].general)
        // A time that was not open teaches nothing.
        #expect(T.episode(from: suggestion.rated, days: days, chosenDaysAway: 0, chosenStart: 900, task: task, shown: [], how: .byHand, week: 7) == nil)
    }

    @Test("Anything said of a pattern can be opened: the times behind it, newest first")
    func instances() throws {
        let memory = learned()
        let found = try #require(memory.found.first { $0.reliable })
        let instances = memory.instances(of: found.pattern)
        #expect(instances.count == found.open)
        #expect(instances.filter(\.taken).count == found.taken)
        #expect(instances.first?.id == memory.episodes.count - 1)
        // A choice made since the last look is not listed until it has been counted.
        var later = memory
        later.record(TimingRecord.episode(week: 110, name: "Call mum", at: 1140))
        #expect(later.instances(of: found.pattern).count == found.open)
        #expect(TaskTimingWords.instance(T.Instance(id: 0, name: "Call mum", at: 0, start: 1140, taken: true)).hasSuffix("a time like this"))
    }

    @Test("What is learned survives being saved and read back")
    func savedAndReadBack() throws {
        var memory = learned()
        memory.correct([3, 0, 1], for: T.ActivityFacts(id: "a", title: "Cricket", minutes: 180))
        let pattern = try #require(memory.question).found.pattern
        memory.answer(.yes, to: pattern, week: 110)
        memory.doNotUse(T.Pattern(rung: .any, fact: T.Fact(family: .after, value: "near", entry: T.Rung(level: .name, value: "cricket"))))
        memory.rooms["train to work"] = T.Room.callsAndListening.rawValue
        memory.weights = [0.4, 1.6, 1, 1]
        let data = try JSONEncoder().encode(memory)
        let back = try JSONDecoder().decode(T.Memory.self, from: data)
        #expect(back == memory)
    }

    @Test("Only the last three hundred episodes are kept")
    func episodesKept() {
        var memory = T.Memory()
        for index in 0..<320 { memory.record(TimingRecord.strained(week: index, shares: [0, 0, 1], carried: .body, chosen: 0)) }
        #expect(memory.episodes.count == 300)
        #expect(memory.episodes.first?.week == 20)
    }

    // MARK: Words

    @Test("A pattern is asked about in a line, with its count beneath, and given as a reason in a few words")
    func words() {
        func asking(_ found: T.Found) -> [String] {
            let question = TimingQuestion.pattern(T.PatternQuestion(found: found, example: nil, week: 1))
            return [TaskTimingWords.question(question), TaskTimingWords.questionNote(question)]
        }
        let more = T.Found(pattern: T.Pattern(rung: calls, fact: evening), amount: 1.4, gain: 20, open: 11, taken: 9, expected: 2, reliable: true)
        #expect(TaskTimingWords.usually(more) == "You usually do tasks like this in the evening")
        #expect(asking(more) == ["Do you usually plan \u{201C}call\u{201D} tasks in the evening?", "You chose that 9 of the 11 times you could."])
        let after = T.Fact(family: .after, value: "straight", entry: T.Rung(level: .name, value: "cricket"))
        let never = T.Found(pattern: T.Pattern(rung: T.Rung(level: .takes, value: "2"), fact: after), amount: -1.2, gain: 9, open: 9, taken: 0, expected: 3)
        #expect(asking(never) == ["Do you avoid planning calls and meeting people straight after Cricket?", "You chose that only 0 of the 9 times you could."])
        let rarely = T.Found(pattern: T.Pattern(rung: T.Rung(level: .name, value: "call mum"), fact: T.Fact(family: .weekday, value: "6")), amount: -0.8, gain: 6, open: 12, taken: 1, expected: 4)
        #expect(asking(rarely)[0].hasPrefix("Do you avoid planning Call mum on a "))
        #expect(asking(rarely)[1] == "You chose that only 1 of the 12 times you could.")
        let half = T.Found(pattern: T.Pattern(rung: T.Rung(level: .name, value: "call mum"), fact: T.Fact(family: .hour, value: "19")), amount: 1, gain: 6, open: 12, taken: 4, expected: 1)
        #expect(TaskTimingWords.usually(half) == "You often do this around \(DayKeyFormatter.formatTime(minuteOfDay: 1140))")
        // Their own word, before anything was counted.
        let said = T.Found(pattern: T.Pattern(rung: .any, fact: T.Fact(family: .beforeBed, value: "0")), amount: -1, gain: 0, open: 0, taken: 0, expected: 0, confirmed: true)
        #expect(asking(said)[1] == "Your answer shapes the times suggested.")
        let row = T.PatternRow(id: "1", found: more, standing: .reliable, examples: [])
        #expect(TaskTimingWords.patternTitle(row) == "Tasks with \u{201C}call\u{201D} in the name, in the evening")
        #expect(TaskTimingWords.patternNote(row) == "Chosen more than other times: 9 of the 11 times you could. Not confirmed.")
        #expect(TaskTimingWords.when(T.Fact(family: .dayKindPart, value: "free morning")) == "in the morning at the weekend")
        #expect(TaskTimingWords.when(T.Fact(family: .during, entry: T.Rung(level: .word, value: "train"))) == "during something with \u{201C}train\u{201D} in its name")
        #expect(TaskTimingWords.tasks(on: T.Rung(level: .sort, value: "words-3"), examples: ["Call mum", "Ring the bank"]) == "tasks like Call mum and Ring the bank")
        #expect(TaskTimingWords.moreThanThat(.any) == "All Tasks")
    }
}
