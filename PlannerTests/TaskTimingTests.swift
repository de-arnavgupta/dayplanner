import Foundation
import Testing
@testable import Planner

/// The timing engine by itself: plain values in, a short list out.
@Suite("Task timing: the engine")
struct TaskTimingTests {
    typealias T = TaskTiming

    // MARK: Helpers

    private func profile(_ body: Int, _ mind: Int, _ people: Int, sure confidence: Double = 1) -> T.Profile {
        T.Profile(levels: [body, mind, people], confidence: confidence, source: confidence >= 0.9 ? .thisActivity : .words)
    }

    private func block(_ title: String, _ start: Int, _ end: Int, _ profile: T.Profile = T.Profile(), room: T.Room = .none) -> T.Block {
        T.Block(title: title, start: start, end: end, profile: profile, room: room)
    }

    private func day(_ daysAway: Int, _ blocks: [T.Block] = []) -> T.Day {
        T.Day(daysAway: daysAway, wake: 420, bedtime: 1380, blocks: blocks)
    }

    private func week(_ first: [T.Block] = []) -> [T.Day] {
        [day(0, first)] + (1..<7).map { day($0) }
    }

    /// Someone whose own days are known: "a lot" is theirs, so a caution may be said.
    private var known: T.Person {
        var person = T.Person()
        person.high = [1.0, 1.7, 1.7]
        person.spentHigh = [2.0, 2.5, 2.5]
        person.highIsOwn = true
        return person
    }

    private var cricket: T.Block { block("Cricket", 840, 1020, profile(3, 0, 1)) }
    /// The same match ending an hour before bedtime: nothing left of the day is rested.
    private var lateCricket: T.Block { block("Cricket", 1140, 1320, profile(3, 0, 1)) }

    // MARK: Nothing known

    @Test("With nothing known the one option is the next free time, with nothing said about it")
    func nothingKnown() throws {
        let days = week([block("Lecture", 540, 720), block("Lab", 780, 900)])
        let suggestion = T.suggest(task: T.TaskFacts(length: 60), allowed: days, personChoseDay: false, now: 500)
        #expect(suggestion.options.count == 1)
        let option = try #require(suggestion.options.first)
        #expect(option.label == .asNow)
        #expect(option.time.daysAway == 0)
        #expect(option.time.start == 720)
        #expect(option.reason == nil)
    }

    @Test("On any day, with nothing known, the one option is the earliest time the task fits")
    func dayOneEqualsEarliest() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<60 {
            var blocks: [T.Block] = []
            var cursor = 420
            while cursor < 1300 {
                let gap = Int.random(in: 0...6, using: &generator) * 15
                let length = Int.random(in: 1...8, using: &generator) * 15
                let start = cursor + gap
                guard start + length <= 1380 else { break }
                blocks.append(block("Entry \(blocks.count)", start, start + length))
                cursor = start + length
            }
            let length = Int.random(in: 1...6, using: &generator) * 15
            let now = Int.random(in: 400...1200, using: &generator)
            let days = week(blocks)
            let suggestion = T.suggest(task: T.TaskFacts(length: length), allowed: days, personChoseDay: false, now: now)
            let earliest = suggestion.rated.min { ($0.daysAway, $0.start) < ($1.daysAway, $1.start) }
            #expect(suggestion.options.count == 1)
            #expect(suggestion.options.first?.time.start == earliest?.start)
            #expect(suggestion.options.first?.time.daysAway == earliest?.daysAway)
            #expect(suggestion.options.first?.reason == nil)
        }
    }

    // MARK: Load carried

    @Test("An hour at heavy adds about one, it fades to about a third over its fading time, and other kinds are untouched")
    func carriedLoad() {
        let load = T.dayLoad(day(0, [block("Run", 600, 660, profile(3, 0, 0))]))
        let body = load.kinds[T.Kind.body.rawValue]
        #expect(body[600] == 0)
        #expect(abs(body[660] - 0.921) < 0.01)
        // Six hours later about a third of it is left.
        #expect(abs(body[1020] / body[660] - exp(-1)) < 0.01)
        #expect(load.kinds[T.Kind.mind.rawValue].allSatisfy { $0 == 0 })
        #expect(abs(load.totals[T.Kind.body.rawValue] - 1) < 1e-9)
        // Mind fades twice as fast.
        let study = T.dayLoad(day(0, [block("Study", 600, 660, profile(0, 3, 0))]))
        let mind = study.kinds[T.Kind.mind.rawValue]
        #expect(abs(mind[840] / mind[660] - exp(-1)) < 0.01)
    }

    @Test("Unknown is not none: an entry nothing is known of adds no load, and a moderate one adds two thirds")
    func unknownAddsNothing() {
        let load = T.dayLoad(day(0, [block("Stuff", 600, 720), block("Cricket", 780, 840, profile(2, 0, 0))]))
        #expect(load.kinds.allSatisfy { $0[720] == 0 })
        #expect(abs(load.totals[T.Kind.body.rawValue] - 2.0 / 3) < 1e-9)
    }

    @Test("A quarter of what the body carries at the day's end goes into the next day, and nothing of the mind")
    func overnight() throws {
        let heavy = profile(3, 3, 0)
        let loads = T.dayLoads(for: [day(0, [block("Shift", 1200, 1380, heavy)]), day(1)])
        let first = try #require(loads[0])
        let second = try #require(loads[1])
        #expect(abs(second.kinds[0][0] - first.kinds[0][1440] * 0.25) < 1e-9)
        #expect(second.kinds[1][0] == 0)
        // A day that does not follow the one before starts from nothing.
        let apart = T.dayLoads(for: [day(0, [block("Shift", 1200, 1380, heavy)]), day(2)])
        #expect(apart[2]?.kinds[0][0] == 0)
    }

    @Test("The stand-in for \"a lot\" is two and a half hours of unbroken heavy effort")
    func startingHigh() {
        let body = T.startingHigh(fadingHours: 6)
        #expect(abs(body - 2.045) < 0.01)
        let load = T.dayLoad(day(0, [block("Heavy", 600, 750, profile(3, 0, 0))]))
        #expect(abs(load.kinds[0][750] - body) < 0.01)
        #expect(T.Person().high[0] == body)
        #expect(T.Person().highIsOwn == false)
    }

    @Test("How sure the method is of what is carried follows how sure it is of what built it")
    func carriedConfidence() {
        let load = T.dayLoad(day(0, [block("Gym", 600, 660, profile(3, 0, 0, sure: 0.4))]))
        #expect(abs(load.confidence(.body, at: 700) - 0.4) < 1e-6)
        #expect(load.confidence(.mind, at: 700) == 1)
    }

    // MARK: What is spent

    @Test("An entry takes its level times its hours once it has ended, that fades to about a third over its fading time, and other kinds are untouched")
    func spentByEndedEntries() {
        let load = T.dayLoad(day(0, [block("Run", 600, 660, profile(3, 0, 0))]))
        let body = load.spent[T.Kind.body.rawValue]
        // Nothing while it runs, the whole hour as it ends.
        #expect(body[659] == 0)
        #expect(abs(body[660] - 1) < 1e-9)
        #expect(abs(body[1020] / body[660] - exp(-1)) < 0.01)
        #expect(load.spent[T.Kind.mind.rawValue].allSatisfy { $0 == 0 })
        // Three hours take three times as much: a later hour counts as much as the first.
        let long = T.dayLoad(day(0, [block("Cricket", 840, 1020, profile(3, 0, 0))]))
        #expect(abs(long.spent[0][1020] - 3) < 1e-9)
        // A moderate hour takes two thirds, and two entries add up.
        let two = T.dayLoad(day(0, [block("Walk", 600, 660, profile(2, 0, 0)), block("Swim", 660, 720, profile(3, 0, 0))]))
        #expect(abs(two.spent[0][660] - 2.0 / 3) < 1e-9)
        #expect(abs(two.spent[0][720] - (2.0 / 3 * exp(-1.0 / 6) + 1)) < 0.001)
        #expect(abs(two.spentPeaks[0] - two.spent[0][720]) < 1e-9)
        // The mind comes back twice as fast.
        let study = T.dayLoad(day(0, [block("Study", 600, 660, profile(0, 3, 0))]))
        #expect(abs(study.spent[1][840] / study.spent[1][660] - exp(-1)) < 0.01)
        // An entry nothing is known of takes nothing, and how sure the count is follows what built it.
        let unsure = T.dayLoad(day(0, [block("Stuff", 540, 600), block("Gym", 600, 660, profile(3, 0, 0, sure: 0.4))]))
        #expect(unsure.spent[0][600] == 0)
        #expect(abs(unsure.spentConfidence(.body, at: 700) - 0.4) < 1e-6)
        #expect(unsure.spentConfidence(.mind, at: 700) == 1)
    }

    @Test("A quarter of what the body has not got back by the day's end goes into the next day, and nothing of the mind")
    func spentOvernight() throws {
        let loads = T.dayLoads(for: [day(0, [block("Shift", 1200, 1380, profile(3, 3, 0))]), day(1)])
        let first = try #require(loads[0])
        let second = try #require(loads[1])
        #expect(first.spent[0][1440] > 2)
        #expect(abs(second.spent[0][0] - first.spent[0][1440] * 0.25) < 1e-9)
        #expect(second.spent[1][0] == 0)
        let apart = T.dayLoads(for: [day(0, [block("Shift", 1200, 1380, profile(3, 3, 0))]), day(2)])
        #expect(apart[2]?.spent[0][0] == 0)
    }

    @Test("The stand-in for a lot spent is two and a half hours of heavy effort, for every kind")
    func startingSpentHigh() {
        #expect(T.Person().spentHigh == [2.5, 2.5, 2.5])
        #expect(T.Person().spentHighOne == 2.5)
    }

    // MARK: Tiredness

    @Test("What is spent counts against a task above a quarter of the person's high, the same kind most, and the kinds add up")
    func tiredness() {
        // At or under a quarter of their high: nothing.
        #expect(T.tiredness(shares: [1, 0, 0], spent: [0.25, 0, 0], table: T.Table.start).value == 0)
        #expect(T.tiredness(shares: [1, 0, 0], spent: [0.1, 0.2, 0.2], table: T.Table.start).by == nil)
        // A small amount counts, where half was needed before.
        let small = T.tiredness(shares: [1, 0, 0], spent: [0.4, 0, 0], table: T.Table.start)
        #expect(abs(small.value + 0.15) < 1e-9)
        #expect(T.strainValue(T.strain(shares: [1, 0, 0], carried: [0.4, 0, 0], table: T.Table.start).strain) == 0)
        // At their high, a heavy task of the same kind, and a third as much for a light one.
        let heavy = T.tiredness(shares: [1, 0, 0], spent: [1, 0, 0], table: T.Table.start)
        #expect(abs(heavy.value + 0.75) < 1e-9)
        #expect(heavy.by == T.Cell(carried: .body, task: .body))
        #expect(abs(T.tiredness(shares: [1.0 / 3, 0, 0], spent: [1, 0, 0], table: T.Table.start).value + 0.25) < 1e-9)
        // The same counts for a tenth against a task that takes thought.
        #expect(abs(T.tiredness(shares: [0, 1, 0], spent: [1, 0, 0], table: T.Table.start).value + 0.075) < 1e-9)
        // Body and mind both spent, for a task that takes both: every part is added, not only the worst.
        let both = T.tiredness(shares: [1, 1, 0], spent: [1, 1, 0], table: T.Table.start)
        #expect(abs(both.value + (0.75 + 0.15 + 0.075 + 0.75)) < 1e-9)
        #expect(abs(both.most - 0.75) < 1e-9)
        // It does not stop at one: twice as far over counts twice.
        #expect(abs(T.tiredness(shares: [1, 0, 0], spent: [3.25, 0, 0], table: T.Table.start).value + 3) < 1e-9)
        // A task that draws on nothing known is not tired by anything.
        #expect(T.tiredness(shares: [0, 0, 0], spent: [3, 3, 3], table: T.Table.start).value == 0)
        // Each part counts by how far it is trusted.
        let unsure = T.tiredness(shares: [1, 0, 0], spent: [1, 0, 0], table: T.Table.start) { _ in 0.4 }
        #expect(abs(unsure.value + 0.3) < 1e-9)
        #expect(abs(unsure.most - 0.75) < 1e-9)
        // As one number: the task's level times what is spent above the floor.
        #expect(T.tirednessOne(top: 1, spent: 0.2) == 0)
        #expect(abs(T.tirednessOne(top: 2.0 / 3, spent: 1) + 0.5) < 1e-9)
    }

    @Test("A time is rated by what ended before it: an hour's run lowers the hour after it a little, and an entry still going does not count")
    func ratedByWhatEnded() throws {
        let run = block("Run", 600, 660, profile(3, 0, 0))
        let task = T.TaskFacts(length: 30, profile: profile(3, 0, 0))
        let rated = T.suggest(task: task, allowed: [day(0, [run])], personChoseDay: false, now: 420, person: known).rated
        let before = try #require(rated.first { $0.start == 540 })
        let after = try #require(rated.first { $0.start == 660 })
        let evening = try #require(rated.first { $0.start == 1200 })
        #expect(before.share(.strain) == 0)
        #expect(before.spent == [0, 0, 0])
        // Half of their high is spent: a quarter over the floor, at weight 3.
        #expect(abs(after.spent[0] - 0.5) < 1e-9)
        #expect(abs(after.share(.strain) + 0.75) < 1e-9)
        #expect(after.strainedBy == T.Cell(carried: .body, task: .body))
        // Too little for a caution, and by the evening it is back.
        #expect(after.caution == nil)
        #expect(evening.share(.strain) == 0)
    }

    // MARK: Strain on what follows

    @Test("Strain under a half counts for nothing, and from a half to one the value falls evenly to minus one")
    func strainValue() {
        #expect(T.strainValue(0.3) == 0)
        #expect(T.strainValue(0.5) == 0)
        #expect(abs(T.strainValue(0.75) + 0.5) < 1e-9)
        #expect(T.strainValue(1) == -1)
        #expect(T.strainValue(4) == -1)
    }

    @Test("Strain is the task's own level times what is carried against it, for the kind strained most")
    func strain() {
        // Body carried at its high counts fully against a heavy physical task, and a third as much against a light one.
        let heavy = T.strain(shares: [1, 0, 0], carried: [1, 0, 0], table: T.Table.start)
        #expect(abs(heavy.strain - 1) < 1e-9)
        #expect(heavy.by == T.Cell(carried: .body, task: .body))
        let light = T.strain(shares: [1.0 / 3, 0, 0], carried: [1, 0, 0], table: T.Table.start)
        #expect(abs(light.strain - 1.0 / 3) < 1e-9)
        // The same load counts for a tenth against a task that takes thought.
        let other = T.strain(shares: [0, 1, 0], carried: [1, 0, 0], table: T.Table.start)
        #expect(abs(other.strain - 0.1) < 1e-9)
        // A task that draws on nothing known is strained by nothing.
        #expect(T.strain(shares: [0, 0, 0], carried: [3, 3, 3], table: T.Table.start).strain == 0)
    }

    // MARK: The same kind needs rest

    @Test("Straight after three hours of Cricket a workout goes to tomorrow morning, and tonight says what it follows")
    func sameKindNeedsRest() throws {
        let task = T.TaskFacts(length: 45, profile: profile(3, 0, 0))
        let suggestion = T.suggest(task: task, allowed: week([cricket]), personChoseDay: false, now: 1020, person: known)
        #expect(suggestion.options.count >= 2)
        let best = try #require(suggestion.options.first)
        #expect(best.label == .suggested)
        #expect(best.time.daysAway == 1)
        #expect(best.time.start == 420)
        #expect(best.reason == .favours(.strain))
        let first = suggestion.options[1]
        #expect(first.label == .nextFreeTime)
        #expect(first.time.daysAway == 0)
        #expect(first.time.start == 1020)
        #expect(first.reason == .caution(.strain))
        let cause = try #require(first.time.cause)
        #expect(cause.title == "Cricket")
        #expect(cause.minutes == 180)
        #expect(cause.endedBefore == 0)
        #expect(cause.carried == .body)
        #expect(cause.isGuessed == false)
        // The next free time knows what it follows, so the better time can say what it leaves room after.
        #expect(suggestion.first?.cause?.title == "Cricket")
    }

    // MARK: Any rated time as a row

    @Test("Any rated time can be finished as a row the way the engine finishes its own: the same cause, the same reason")
    func finishedRow() throws {
        let task = T.TaskFacts(length: 45, profile: profile(3, 0, 0))
        let days = week([cricket])
        let suggestion = T.suggest(task: task, allowed: days, personChoseDay: false, now: 1020, person: known)
        #expect(suggestion.options.count >= 2)
        for option in suggestion.options {
            // As it is among the rated times: what built its tiredness is not worked out yet.
            let plain = try #require(suggestion.rated.first { $0.isSameTime(as: option.time) })
            #expect(plain.cause == nil)
            let made = T.option(for: plain, among: suggestion.rated, task: task, days: days, first: suggestion.first, person: known)
            #expect(made.time == option.time)
            #expect(made.reason == option.reason)
        }
        // The best of the week and the next free time are named as such.
        let best = try #require(T.best(of: suggestion.rated))
        #expect(T.option(for: best, among: suggestion.rated, task: task, days: days, first: suggestion.first, person: known).label == .suggested)
        let next = try #require(suggestion.first)
        #expect(T.option(for: next, among: suggestion.rated, task: task, days: days, first: suggestion.first, person: known).label == .nextFreeTime)

        // A time the engine did not list, looked at among today's times only: 19:00, two hours after Cricket.
        let today = suggestion.rated.filter { $0.daysAway == 0 }
        let seven = try #require(today.first { $0.start == 1140 })
        let row = T.option(for: seven, among: today, task: task, days: days, first: suggestion.first, person: known)
        #expect(row.label == .otherDay)
        #expect(row.reason == .caution(.strain))
        #expect(row.time.cause?.title == "Cricket")
        #expect(row.time.cause?.endedBefore == 120)
        // Of today's times the last has most rest behind it, and is the best of that set.
        let last = try #require(T.best(of: today))
        #expect(last.start == 1335)
        #expect(T.option(for: last, among: today, task: task, days: days, first: suggestion.first, person: known).label == .suggested)
        // A time with nothing against it has no cause, and nothing is made up for it.
        let morning = try #require(suggestion.rated.first { $0.daysAway == 3 && $0.start == 600 })
        #expect(T.option(for: morning, among: suggestion.rated, task: task, days: days, first: suggestion.first, person: known).time.cause == nil)
    }

    @Test("Every open time of the week stays among the rated times, each with whether it may be suggested and its caution: the screens search them")
    func ratedKeepsEveryOpenTime() {
        let task = T.TaskFacts(length: 45, profile: profile(3, 0, 0))
        let rated = T.suggest(task: task, allowed: week([cricket]), personChoseDay: false, now: 1020, person: known).rated
        // Today from 17:00 to the last quarter hour that fits before Bedtime, and six whole days.
        let today = (1335 - 1020) / 15 + 1
        let whole = (1335 - 420) / 15 + 1
        #expect(rated.count == today + 6 * whole)
        for daysAway in 0..<7 {
            #expect(rated.filter { $0.daysAway == daysAway }.count == (daysAway == 0 ? today : whole))
        }
        #expect(Set(rated.map { $0.daysAway * 1440 + $0.start }).count == rated.count)
        #expect(rated.allSatisfy { $0.maySuggest })
        // A time with a caution is kept, not dropped: straight after Cricket, and for a while after.
        let cautioned = rated.filter { $0.caution == .strain }
        #expect(cautioned.contains { $0.daysAway == 0 && $0.start == 1020 })
        #expect(cautioned.count > 1)
        #expect(cautioned.allSatisfy { $0.daysAway == 0 })
        // The winners are among them, not apart from them.
        #expect(rated.contains { $0.daysAway == 1 && $0.start == 420 && $0.caution == nil })
    }

    @Test("After Cricket a task that takes thought is offered at once: tiredness has kinds")
    func kindsDiffer() throws {
        let task = T.TaskFacts(length: 60, profile: profile(0, 3, 0))
        let suggestion = T.suggest(task: task, allowed: week([cricket]), personChoseDay: false, now: 1020, person: known)
        #expect(suggestion.options.count == 1)
        let option = try #require(suggestion.options.first)
        #expect(option.label == .asNow)
        #expect(option.time.start == 1020)
        #expect(option.reason == nil)
    }

    @Test("A weak guess reorders and does not warn: with words only and no days of their own, no caution is said")
    func weakGuess() throws {
        let guessed = block("Cricket", 840, 1020, profile(3, 0, 0, sure: 0.4))
        let task = T.TaskFacts(length: 45, profile: profile(3, 0, 0, sure: 0.4))
        let suggestion = T.suggest(task: task, allowed: week([guessed]), personChoseDay: false, now: 1020)
        #expect(suggestion.options.allSatisfy { $0.time.caution == nil })
        let best = try #require(suggestion.options.first)
        #expect(best.label == .suggested)
        #expect(best.reason == .favours(.strain))
        #expect(best.time.daysAway > 0 || best.time.start > 1020)
        // What the reason rests on is a guess, and is marked as one.
        #expect(suggestion.first?.cause?.isGuessed == true)
    }

    @Test("With their own days known but the entry only guessed, the time is reordered and still no caution is said")
    func guessedEntryDoesNotWarn() {
        let guessed = block("Cricket", 840, 1020, profile(3, 0, 0, sure: 0.4))
        let task = T.TaskFacts(length: 45, profile: profile(3, 0, 0))
        let suggestion = T.suggest(task: task, allowed: week([guessed]), personChoseDay: false, now: 1020, person: known)
        #expect(suggestion.options.first?.label == .suggested)
        #expect(suggestion.options.allSatisfy { $0.time.caution == nil })
    }

    // MARK: What follows what

    @Test("The table of what follows what decides which load counts against a task, and how much")
    func tableAcrossKinds() throws {
        let task = T.TaskFacts(length: 30, profile: profile(0, 0, 3))
        // A match with no company in it, so only the body is carried.
        let cricket = block("Cricket", 840, 1020, profile(3, 0, 0))
        // At the start, Body carried counts a tenth against company: nothing is said.
        let start = T.suggest(task: task, allowed: week([cricket]), personChoseDay: false, now: 1020, person: known)
        #expect(start.options.count == 1)
        #expect(start.options.first?.reason == nil)

        var learned = known
        learned.table[T.Kind.body.rawValue][T.Kind.people.rawValue] = 1
        let warned = T.suggest(task: task, allowed: week([cricket]), personChoseDay: false, now: 1020, person: learned)
        #expect(warned.options.first?.label == .suggested)
        let first = try #require(warned.options.first { $0.label == .nextFreeTime })
        #expect(first.reason == .caution(.strain))
        #expect(first.time.cause?.carried == .body)
        #expect(first.time.cause?.task == .people)
    }

    @Test("A light call is strained less than a heavy conversation at the same moment")
    func lightTaskStrainedLess() {
        var learned = known
        learned.table[T.Kind.body.rawValue][T.Kind.people.rawValue] = 1
        let light = T.suggest(task: T.TaskFacts(length: 30, profile: profile(0, 0, 1)), allowed: week([cricket]), personChoseDay: false, now: 1020, person: learned)
        let heavy = T.suggest(task: T.TaskFacts(length: 30, profile: profile(0, 0, 3)), allowed: week([cricket]), personChoseDay: false, now: 1020, person: learned)
        let lightShare = light.first?.share(.strain) ?? 0
        let heavyShare = heavy.first?.share(.strain) ?? 0
        #expect(heavyShare < lightShare)
        #expect(heavy.first?.caution == .strain)
    }

    // MARK: Forward

    @Test("A workout placed just before Cricket strains the Cricket: a later day is put first, and says why")
    func forward() throws {
        let task = T.TaskFacts(length: 45, profile: profile(3, 0, 0))
        let suggestion = T.suggest(task: task, allowed: week([cricket]), personChoseDay: false, now: 780, person: known)
        let first = try #require(suggestion.first)
        #expect(first.start == 780)
        #expect(first.share(.forward) < 0)
        #expect(first.strains == "Cricket")
        let best = try #require(suggestion.options.first)
        #expect(best.label == .suggested)
        #expect(best.time.daysAway == 1)
        #expect(best.reason == .favours(.forward))
        // A longer one, ending as Cricket starts, is strong enough to be said as a caution.
        let long = T.TaskFacts(length: 90, profile: profile(3, 0, 0))
        let warned = T.suggest(task: long, allowed: week([cricket]), personChoseDay: false, now: 750, person: known)
        #expect(warned.first?.caution == .forward)
    }

    // MARK: The day as a whole

    @Test("A day already heavy by the person's own spread sends a demanding task to a lighter day")
    func heavyDay() throws {
        var person = known
        person.high = [5, 5, 5]
        person.spentHigh = [20, 20, 20]
        person.heavyDay = [T.HeavyDay(from: 2, to: 3), T.HeavyDay(from: 2, to: 3), T.HeavyDay(from: 2, to: 3)]
        let study = block("Study", 540, 780, profile(0, 3, 0))
        let task = T.TaskFacts(length: 60, profile: profile(0, 3, 0))
        let suggestion = T.suggest(task: task, allowed: week([study]), personChoseDay: false, now: 780, person: person)
        let best = try #require(suggestion.options.first)
        #expect(best.label == .suggested)
        #expect(best.time.daysAway == 1)
        #expect(best.reason == .favours(.dayLoad))
        #expect(suggestion.options[1].reason == .caution(.dayLoad))
        // Without their own spread of days there is no measure of a heavy day, and nothing is said.
        person.heavyDay = nil
        let unknown = T.suggest(task: task, allowed: week([study]), personChoseDay: false, now: 780, person: person)
        #expect(unknown.options.count == 1)
    }

    @Test("A day the person chose is never overruled: its time stays first with its caution, and one time on another day is added")
    func chosenDay() throws {
        let task = T.TaskFacts(length: 45, profile: profile(3, 0, 0))
        let days = week([lateCricket])
        let suggestion = T.suggest(
            task: task, allowed: [days[0]], personChoseDay: true, further: Array(days.dropFirst()), now: 1320, person: known
        )
        #expect(suggestion.options.allSatisfy { $0.label == .anotherDay || $0.time.daysAway == 0 })
        #expect(suggestion.options.first?.time.daysAway == 0)
        #expect(suggestion.options.first?.time.start == 1320)
        #expect(suggestion.options.first?.reason == .caution(.strain))
        let other = try #require(suggestion.options.last)
        #expect(other.label == .anotherDay)
        #expect(other.time.daysAway == 1)
        #expect(other.time.caution == nil)
    }

    @Test("On a day the person chose, the time with most rest behind it is put first: hours after Cricket and not straight after")
    func chosenDayMostRested() throws {
        let task = T.TaskFacts(length: 45, profile: profile(3, 0, 0))
        let days = week([cricket])
        let suggestion = T.suggest(
            task: task, allowed: [days[0]], personChoseDay: true, further: Array(days.dropFirst()), now: 1020, person: known
        )
        let best = try #require(suggestion.options.first)
        #expect(best.label == .suggested)
        #expect(best.time.daysAway == 0)
        #expect(best.time.start == 1335)
        #expect(best.reason == .favours(.strain))
        // Tiredness is not all or nothing: the late time is rated well above the one at 17:00.
        let first = try #require(suggestion.options.first { $0.label == .nextFreeTime })
        #expect(first.time.start == 1020)
        #expect(first.reason == .caution(.strain))
        #expect(best.time.share(.strain) > first.time.share(.strain) + 2)
        #expect(best.time.share(.strain) < 0)
    }

    // MARK: Shared times

    @Test("A call is suggested during a ride the person said has room for calls, and not during one they were not asked about")
    func callOnTheRide() throws {
        let call = T.TaskFacts(length: 20, profile: profile(0, 0, 1, sure: 0.4), need: .voiceAndEars, needWasRead: true)
        let confirmed = week([block("Train to work", 500, 540, room: .callsAndListening)])
        let suggestion = T.suggest(task: call, allowed: confirmed, personChoseDay: false, now: 480)
        let best = try #require(suggestion.options.first)
        #expect(best.label == .suggested)
        #expect(best.time.host == "Train to work")
        #expect(best.time.start == 510)
        #expect(best.reason == .favours(.alongside))
        #expect(suggestion.options[1].label == .nextFreeTime)

        var ride = block("Train to work", 500, 540)
        ride.mayHaveRoom = true
        let unasked = T.suggest(task: call, allowed: week([ride]), personChoseDay: false, now: 480)
        #expect(unasked.options.count == 1)
        #expect(unasked.options.first?.time.host == nil)

        // A task that needs full attention never rides along.
        let essay = T.TaskFacts(length: 20, need: .fullAttention)
        let none = T.suggest(task: essay, allowed: confirmed, personChoseDay: false, now: 480)
        #expect(none.rated.allSatisfy { $0.host == nil })
    }

    @Test("On a day with no free time, a shared time is all there is, and it is shown")
    func noFreeTime() throws {
        let call = T.TaskFacts(length: 20, need: .voiceAndEars)
        let full = T.Day(daysAway: 0, wake: 420, bedtime: 1380, blocks: [
            block("Train to work", 420, 480, room: .callsAndListening), block("Work", 480, 1380),
        ])
        let suggestion = T.suggest(task: call, allowed: [full], personChoseDay: true, now: 400)
        #expect(suggestion.options.count == 1)
        #expect(suggestion.options.first?.time.host == "Train to work")
        #expect(suggestion.first == nil)
    }

    // MARK: Dates

    @Test("A due date is a target, so a later time is offered and says it is late; a deadline removes what is after it")
    func dueAndDeadline() throws {
        let busy = [block("Work", 420, 1350)]
        let due = T.Due(daysAway: 0, minute: 1200)
        let target = T.suggest(task: T.TaskFacts(length: 30, due: due), allowed: week(busy), personChoseDay: false, now: 600)
        let first = try #require(target.options.first)
        #expect(first.time.start == 1350)
        #expect(first.reason == .late(minutes: 180))

        let hard = T.Due(daysAway: 0, minute: 1200, cannotBeLate: true)
        let deadline = T.suggest(task: T.TaskFacts(length: 30, due: hard), allowed: week(busy), personChoseDay: false, now: 600)
        #expect(deadline.options.isEmpty)

        // A deadline overrules every caution: with no time before it free of one, none is said.
        let tonight = T.Due(daysAway: 0, minute: 1380, cannotBeLate: true)
        let workout = T.TaskFacts(length: 45, profile: profile(3, 0, 0), due: tonight)
        let forced = T.suggest(task: workout, allowed: week([lateCricket]), personChoseDay: false, now: 1320, person: known)
        #expect(forced.rated.count == 2)
        #expect(!forced.options.isEmpty)
        #expect(forced.rated.allSatisfy { $0.caution == nil && $0.daysAway == 0 })
    }

    @Test("Room before a due date: nothing with room to spare, half at the due moment, all of it a day after")
    func dueValue() {
        #expect(T.dueValue(endsAt: 500, dueAt: 600, room: 60) == 0)
        #expect(abs(T.dueValue(endsAt: 570, dueAt: 600, room: 60) + 0.25) < 1e-9)
        #expect(abs(T.dueValue(endsAt: 600, dueAt: 600, room: 60) + 0.5) < 1e-9)
        #expect(abs(T.dueValue(endsAt: 600 + 720, dueAt: 600, room: 60) + 0.75) < 1e-9)
        #expect(T.dueValue(endsAt: 600 + 2880, dueAt: 600, room: 60) == -1)
    }

    // MARK: Asking about a task

    @Test("The method asks what a task takes only when the answer would change the time put first")
    func shouldAsk() {
        let unknown = T.TaskFacts(length: 45)
        // After Cricket, a task that might be physical would go elsewhere: worth asking.
        #expect(T.shouldAsk(task: unknown, allowed: week([cricket]), personChoseDay: false, now: 1020, person: known))
        // On an empty week the same time wins whatever the answer.
        #expect(!T.shouldAsk(task: unknown, allowed: week(), personChoseDay: false, now: 1020, person: known))
        // A task the person described is never asked about.
        let described = T.TaskFacts(length: 45, profile: profile(0, 2, 0))
        #expect(!T.shouldAsk(task: described, allowed: week([cricket]), personChoseDay: false, now: 1020, person: known))
    }

    // MARK: Describing

    @Test("A list of words gives a level to the kinds it speaks to, none to the others, and nothing to a name it does not know")
    func words() {
        let gym = T.describe(T.ActivityFacts(title: "Gym 6am", minutes: 60))
        #expect(gym.body.level == 3)
        #expect(gym.body.confidence == 0.4)
        #expect(gym.mind.level == 0)
        #expect(gym.mind.confidence == 0.3)
        #expect(gym.mind.isKnown)
        let call = T.describe(T.ActivityFacts(title: "Call mum", minutes: 20))
        #expect(call.people.level == 1)
        #expect(T.need(forTitle: "Call mum") == .voiceAndEars)
        let stuff = T.describe(T.ActivityFacts(title: "Stuff", minutes: 30))
        #expect(stuff.isAllUnknown)
        #expect(T.describe(T.ActivityFacts(title: "Thesis chapter 3", minutes: 120)).mind.level == 3)
        #expect(T.looksLikeARide("Train to work"))
        #expect(!T.looksLikeARide("Training"))
    }

    @Test("The person's own word comes first: on this activity, then on its name, then on its sort, each a little less sure")
    func corrections() {
        var said = T.Corrections()
        let match = T.ActivityFacts(id: "a", title: "Cricket", minutes: 180)
        said.set([3, 0, 1], for: match)
        let same = T.describe(match, corrections: said)
        #expect(same.levels == [3, 0, 1])
        #expect(same.body.confidence == 1)
        #expect(same.body.source == .thisActivity)
        let named = T.describe(T.ActivityFacts(id: "b", title: "cricket", minutes: 120), corrections: said)
        #expect(named.levels == [3, 0, 1])
        #expect(named.body.confidence == 0.9)

        // Three differently named activities of one sort, each set to light on the body.
        var sort = T.Corrections()
        for name in ["Football", "Rugby", "Hockey"] {
            sort.set([1, 0, 0], for: T.ActivityFacts(title: name, minutes: 60))
        }
        let netball = T.describe(T.ActivityFacts(title: "Netball", minutes: 60), corrections: sort)
        #expect(netball.body.level == 1)
        #expect(netball.body.source == .sameSort)
        #expect(abs(netball.body.confidence - 3.0 / 7) < 1e-9)
        // Two are not often enough.
        var two = T.Corrections()
        for name in ["Football", "Rugby"] {
            two.set([1, 0, 0], for: T.ActivityFacts(title: name, minutes: 60))
        }
        #expect(T.describe(T.ActivityFacts(title: "Netball", minutes: 60), corrections: two).body.source == .words)

        // Taking it back.
        said.remove(for: match)
        #expect(T.describe(match, corrections: said).body.source == .words)
    }

    @Test("People is learned for each person: what was said of a call to mum carries to lunch with mum, for People only")
    func people() {
        var said = T.Corrections()
        said.set([0, 0, 0], for: T.ActivityFacts(title: "Call mum", minutes: 20))
        let lunch = T.describe(T.ActivityFacts(title: "Lunch with mum", minutes: 60), corrections: said)
        #expect(lunch.people.level == 0)
        #expect(lunch.people.source == .samePerson)
        #expect(abs(lunch.people.confidence - 0.2) < 1e-9)
        // Someone else is read as before.
        let raj = T.describe(T.ActivityFacts(title: "Lunch with Raj", minutes: 60), corrections: said)
        #expect(raj.people.level == 2)
        #expect(raj.people.source == .words)
        #expect(T.person(inTitle: "Call mum") == "mum")
        #expect(T.person(inTitle: "Catch up") == nil)
    }

    @Test("Facts on the entry: a calendar entry has people in it, a long stay in one place is not rest for the body, and a mark counts")
    func factsOnTheEntry() {
        let entry = T.describe(T.ActivityFacts(title: "Quarterly numbers", minutes: 60, isCalendarEntry: true))
        #expect(entry.people.level == 1)
        #expect(entry.people.confidence == 0.5)
        #expect(entry.people.source == .fact)

        let flight = T.describe(T.ActivityFacts(title: "Flight to Delhi", minutes: 180))
        #expect(flight.body.level == 1)
        #expect(flight.body.confidence == 0.3)
        let hop = T.describe(T.ActivityFacts(title: "Flight to Delhi", minutes: 60))
        #expect(hop.body.level == 0)
        // Two hours at one's own desk is not such an occasion.
        #expect(T.describe(T.ActivityFacts(title: "Problem set", minutes: 120)).body.level == 0)

        let marked = T.describe(T.ActivityFacts(title: "Cricket", minutes: 180, marked: .tiring))
        #expect(marked.body.level == 2)
        #expect(marked.body.confidence == 0.8)
        let restful = T.describe(T.ActivityFacts(title: "Yoga", minutes: 60, marked: .restful))
        #expect(restful.body.level == 1)
        let tiringStuff = T.describe(T.ActivityFacts(title: "Stuff", minutes: 60, marked: .tiring))
        #expect(tiringStuff.levels == [2, 2, 2])
        #expect(tiringStuff.leastSure == 0.3)
    }

    @Test("A reader that understands the words is used over the list of words, where there is one")
    func reader() {
        let reader: T.Reader = { title, _ in
            title == "Sprint planning" ? T.Profile(levels: [0, 2, 2], confidence: 0.5, source: .reader) : nil
        }
        // The list reads it as a run.
        #expect(T.describe(T.ActivityFacts(title: "Sprint planning", minutes: 60)).body.level == 3)
        let read = T.describe(T.ActivityFacts(title: "Sprint planning", minutes: 60), reader: reader)
        #expect(read.levels == [0, 2, 2])
        #expect(read.mind.source == .reader)
    }

    // MARK: The person's own spread

    @Test("\"A lot\" is read from the person's own days once there are ten, and never from fewer")
    func spread() throws {
        let gym = block("Gym", 1080, 1140, profile(3, 0, 0))
        let few = (1...9).map { day(-$0, [gym]) }
        #expect(T.spread(of: few) == nil)
        // Twenty days: a workout on most, three hours of Cricket on five.
        let days = (1...20).map { day(-$0, [$0 % 4 == 0 ? block("Cricket", 840, 1020, profile(3, 0, 0)) : gym]) }
        let spread = try #require(T.spread(of: days))
        // Four in five of their days stay under the Cricket days' peak.
        #expect(spread.high[0] > 1)
        #expect(spread.high[0] < 3)
        // Nothing of the mind on record: the high is held at half the stand-in, not at nothing.
        #expect(abs(spread.high[1] - 0.5 * T.startingHigh(fadingHours: 3)) < 1e-9)
        #expect(spread.heavyDay[0].to >= spread.heavyDay[0].from)
        // What is spent has its own high by the same rule: the three hours of Cricket, and half
        // the stand-in where nothing is on record.
        // (A little over three: a quarter of what the body had not got back the evening before is still there.)
        #expect(spread.spentHigh[0] >= 3)
        #expect(spread.spentHigh[0] < 3.02)
        #expect(spread.spentHigh[1] == 1.25)
        #expect(spread.spentHighOne >= 1.25)
        let person = T.Memory().person(history: days)
        #expect(person.highIsOwn)
        #expect(person.high == spread.high)
        #expect(person.spentHigh == spread.spentHigh)
        #expect(person.spentHighOne == spread.spentHighOne)
        #expect(T.Memory().person(history: few).highIsOwn == false)
    }
}
