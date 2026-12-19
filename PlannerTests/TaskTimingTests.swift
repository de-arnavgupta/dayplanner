import Foundation
import Testing
@testable import Planner

/// The worked cases of the design note (design-audit/scheduling/task-timing-algorithm.md, 6.8),
/// with their figures, and the rules that must hold on any day.
@Suite("Task timing: suggested times")
struct TaskTimingTests {
    typealias T = TaskTiming

    // MARK: The two made-up days

    private func block(_ title: String, _ start: Int, _ end: Int, _ feel: EnergyFeel = .neutral, room: T.Room = .none) -> T.Block {
        T.Block(title: title, start: start, end: end, feel: feel, room: room)
    }

    /// Example 1. Wake Up 07:00, Bedtime 23:00, Gym marked Tiring.
    private var ordinary: T.Day {
        T.Day(daysAway: 0, wake: 420, bedtime: 1380, blocks: [
            block("Lecture", 600, 660), block("Lunch", 780, 810), block("Lab", 840, 930), block("Gym", 1080, 1140, .tiring),
        ])
    }

    /// Example 2. Six and a half tiring hours, and a commute with room for calls.
    private var heavy: T.Day {
        T.Day(daysAway: 0, wake: 420, bedtime: 1380, blocks: [
            block("Study", 540, 720, .tiring), block("Commute", 780, 840, room: .callsAndListening),
            block("Lab", 870, 1080, .tiring), block("Dinner", 1200, 1260),
        ])
    }

    private var tomorrow: T.Day {
        T.Day(daysAway: 1, wake: 420, bedtime: 1380, blocks: [block("Breakfast", 420, 450), block("Lecture", 600, 720)])
    }

    /// A day with no room at all, so a week can be looked at without it offering anything.
    private func full(_ daysAway: Int) -> T.Day {
        T.Day(daysAway: daysAway, wake: 420, bedtime: 1380, blocks: [block("Away", 420, 1380)])
    }

    /// Today, tomorrow, and five days with no room: what the Inbox's Plan looks at.
    private func week(_ today: T.Day) -> [T.Day] {
        [today, tomorrow] + (2...6).map(full)
    }

    private let energyOn = T.Told(energyOn: true, limitHours: 4)
    private let plainHour = T.TaskFacts(length: 60)
    private let tiringHour = T.TaskFacts(length: 60, feel: .tiring)

    private func near(_ value: Double, _ expected: Double) -> Bool {
        abs(value - expected) < 0.0006
    }

    private func time(_ suggestion: T.Suggestion, _ start: Int, day: Int = 0, hosted: Bool = false) throws -> T.Candidate {
        try #require(suggestion.rated.first { $0.start == start && $0.daysAway == day && ($0.host != nil) == hosted })
    }

    // MARK: Example 1, an ordinary day

    @Test("Case A: with nothing told and nothing seen, the one option is the next free time")
    func nothingKnown() throws {
        let result = T.suggest(task: plainHour, allowed: [ordinary], personChoseDay: true, now: 580)
        #expect(result.rated.count == 25)
        #expect(result.options.map(\.label) == [.asNow])
        #expect(result.options.first?.time.start == 660)
        #expect(result.options.first?.reason == nil)
        try #expect(near(time(result, 660).mark, 1.500))
        try #expect(near(time(result, 720).mark, 1.417))
        try #expect(near(time(result, 930).mark, 1.125))
        try #expect(near(time(result, 1140).mark, 0.708))
        try #expect(near(time(result, 1170).mark, 0.604))

        // A due date three days off changes nothing: every time ends with room to spare.
        let dated = T.suggest(
            task: T.TaskFacts(length: 60, due: T.Due(daysAway: 3, minute: 1380)),
            allowed: [ordinary], personChoseDay: true, now: 580
        )
        #expect(dated.options.map(\.time.start) == [660])
        #expect(dated.options.first?.reason == nil)
        #expect(dated.rated.allSatisfy { $0.share(.dueRoom) == 0 && $0.minutesLate == nil })
        #expect(zip(dated.rated, result.rated).allSatisfy { near($0.mark, $1.mark) })
    }

    @Test("Case B: a Packed morning gives the next free time its reason, and a tiring hour beside Gym is marked down")
    func packedMorning() throws {
        let told = T.Told(energyOn: true, limitHours: 4, pace: [.morning: .packed])
        let result = T.suggest(task: tiringHour, allowed: [ordinary], personChoseDay: true, now: 580, told: told)
        #expect(result.options.map(\.label) == [.asNow])
        #expect(result.options.first?.time.start == 660)
        #expect(result.options.first?.reason == .favours(.partPace))
        try #expect(near(time(result, 660).mark, 3.500))
        try #expect(near(time(result, 1020).share(.tiringRun), -1.5))
        try #expect(near(time(result, 1140).share(.tiringRun), -1.5))
        try #expect(time(result, 1170).share(.tiringRun) == 0)
    }

    @Test("Case C: a Packed evening puts 19:30 first, half an hour clear of Gym, with the next free time second")
    func packedEvening() throws {
        let told = T.Told(energyOn: true, limitHours: 4, pace: [.evening: .packed])
        let result = T.suggest(task: tiringHour, allowed: [ordinary], personChoseDay: true, now: 580, told: told)
        #expect(result.options.map(\.label) == [.suggested, .nextFreeTime])
        #expect(result.options.map(\.time.start) == [1170, 660])
        #expect(result.options.map(\.reason) == [.favours(.partPace), nil])
        #expect(near(result.lead, 2.0))
        try #expect(near(time(result, 660).mark, 1.500))
        try #expect(near(time(result, 1020).mark, 1.500))
        try #expect(near(time(result, 1140).mark, 1.208))
        try #expect(near(time(result, 1170).mark, 2.604))
        try #expect(near(time(result, 1200).mark, 2.562))
        // Gym leaves one tiring hour carried: under half the limit, so it says nothing.
        try #expect(near(time(result, 1140).carriedHours, 1.0))
        try #expect(time(result, 1140).share(.tiredByThen) == 0)
    }

    @Test("Cases D and E: ten tasks seen around 16:00 are enough to suggest it, and five are not")
    func usualHour() throws {
        let ten = T.UsualTime.make(starts: [930, 930, 960, 960, 960, 990, 990, 1200, 1200, 1230], wake: 420, bedtime: 1380)
        let result = T.suggest(task: plainHour, allowed: [ordinary], personChoseDay: true, now: 580, seen: T.Seen(usualTime: ten))
        #expect(result.options.map(\.label) == [.suggested, .nextFreeTime])
        #expect(result.options.map(\.time.start) == [960, 660])
        #expect(result.options.first?.reason == .favours(.usualTime))
        #expect(near(result.lead, 1.053))
        try #expect(near(time(result, 660).share(.usualTime), -0.219))
        try #expect(near(time(result, 930).share(.usualTime), 0.570))
        try #expect(near(time(result, 960).share(.usualTime), 0.833))
        try #expect(near(time(result, 1200).share(.usualTime), 0.307))
        try #expect(near(time(result, 960).mark, 1.917))
        try #expect(near(time(result, 660).mark, 1.281))

        let five = T.UsualTime.make(starts: [930, 960, 960, 990, 1200], wake: 420, bedtime: 1380)
        let unsure = T.suggest(task: plainHour, allowed: [ordinary], personChoseDay: true, now: 580, seen: T.Seen(usualTime: five))
        #expect(unsure.options.map(\.label) == [.asNow])
        #expect(unsure.options.first?.time.start == 660)
        #expect(near(unsure.lead, 0.702))
        try #expect(near(time(unsure, 960).mark, 1.660))
        try #expect(near(time(unsure, 660).mark, 1.375))

        // Four are under the least that counts at all.
        let four = T.UsualTime.make(starts: [960, 960, 960, 960], wake: 420, bedtime: 1380)
        let silent = T.suggest(task: plainHour, allowed: [ordinary], personChoseDay: true, now: 580, seen: T.Seen(usualTime: four))
        #expect(silent.rated.allSatisfy { $0.share(.usualTime) == 0 })
        // An hour never used is marked down by half at most.
        #expect(ten.valueByHour.values.allSatisfy { $0 >= -0.5 && $0 <= 1 })
    }

    private let packedMorningRelaxedEvening = T.Told(energyOn: true, limitHours: 4, pace: [.morning: .packed, .evening: .relaxed])

    @Test("Case F: with a Relaxed evening every evening time for a tiring task is against the grain, and none is shown")
    func relaxedEveningInTheMorning() throws {
        let result = T.suggest(task: tiringHour, allowed: [ordinary], personChoseDay: true, now: 580, told: packedMorningRelaxedEvening)
        #expect(result.options.map(\.label) == [.asNow])
        #expect(result.options.first?.time.start == 660)
        try #expect(near(time(result, 660).mark, 3.500))
        try #expect(near(time(result, 720).mark, 1.417))
        try #expect(near(time(result, 1020).mark, -2.500))
        try #expect(near(time(result, 1170).mark, -1.396))
        #expect(result.rated.filter { $0.start >= 1020 }.allSatisfy { $0.isAgainstTheGrain })
        // A time that ends by 17:00 is not. One that runs on into the evening can be: 16:45 is.
        #expect(result.rated.filter { $0.end <= 1020 }.allSatisfy { !$0.isAgainstTheGrain })
        try #expect(time(result, 1005).isAgainstTheGrain)
    }

    @Test("Case G: at 17:45 the free evening is no longer recommended for a tiring task, and is still there to take")
    func relaxedEveningAtNight() throws {
        let result = T.suggest(task: tiringHour, allowed: week(ordinary), personChoseDay: false, now: 1065, told: packedMorningRelaxedEvening)
        #expect(result.options.map(\.label) == [.suggested, .nextFreeTime])
        #expect(result.options.map(\.time.daysAway) == [1, 0])
        #expect(result.options.map(\.time.start) == [450, 1140])
        #expect(result.options.map(\.reason) == [.favours(.partPace), .caution(.partPace)])
        #expect(near(result.lead, 5.5))
        try #expect(near(time(result, 1140).mark, -2.125))
        try #expect(near(time(result, 1170).mark, -0.812))
        try #expect(near(time(result, 450, day: 1).mark, 3.500))
        try #expect(near(time(result, 720, day: 1).mark, 1.164))
        try #expect(near(time(result, 450, day: 1).dayPull, 1.0 / 7))

        // The person chose today themself: their day stays first, and another day goes last.
        let chosen = T.suggest(
            task: tiringHour, allowed: [ordinary], personChoseDay: true, further: [tomorrow],
            now: 1065, told: packedMorningRelaxedEvening
        )
        #expect(chosen.options.map(\.label) == [.suggested, .nextFreeTime, .anotherDay])
        #expect(chosen.options.map(\.time.daysAway) == [0, 0, 1])
        #expect(chosen.options.map(\.time.start) == [1170, 1140, 450])
        #expect(chosen.options.map(\.reason) == [.caution(.partPace), .caution(.partPace), .favours(.partPace)])
    }

    @Test("Where the app picks the day, the best time on a third day is shown when it is close to the best")
    func thirdDay() {
        let open = T.Day(daysAway: 2, wake: 420, bedtime: 1380, blocks: [])
        let days = [ordinary, tomorrow, open] + (3...6).map(full)
        let result = T.suggest(task: tiringHour, allowed: days, personChoseDay: false, now: 1065, told: packedMorningRelaxedEvening)
        #expect(result.options.map(\.label) == [.suggested, .nextFreeTime, .otherDay])
        #expect(result.options.map(\.time.daysAway) == [1, 0, 2])
        #expect(result.options.last?.time.start == 420)
    }

    @Test("Case H: with no pace set, where tiring tasks were put is counted against where there was room")
    func seenHabit() throws {
        let seen = T.Seen(partHabit: [
            .morning: T.PartHabit(picked: 8, expected: 3, timesWithRoom: 9),
            .afternoon: T.PartHabit(picked: 4, expected: 4.5, timesWithRoom: 12),
            .evening: T.PartHabit(picked: 0, expected: 4.5, timesWithRoom: 12),
        ])
        let morning = T.suggest(task: tiringHour, allowed: [ordinary], personChoseDay: true, now: 580, told: energyOn, seen: seen)
        #expect(morning.options.map(\.label) == [.asNow])
        #expect(morning.options.first?.reason == .favours(.partHabit))
        try #expect(near(time(morning, 660).share(.partHabit), 0.794))
        try #expect(near(time(morning, 720).share(.partHabit), -0.100))
        try #expect(near(time(morning, 1170).share(.partHabit), -0.900))
        try #expect(near(time(morning, 660).mark, 2.294))
        // One seen thing alone never raises a caution.
        try #expect(!time(morning, 1170).isAgainstTheGrain)

        let evening = T.suggest(task: tiringHour, allowed: week(ordinary), personChoseDay: false, now: 1065, told: energyOn, seen: seen)
        #expect(evening.options.map(\.label) == [.suggested, .nextFreeTime])
        #expect(evening.options.map(\.time.start) == [450, 1140])
        #expect(evening.options.map(\.reason) == [.favours(.partHabit), .caution(.tiringRun)])
        #expect(near(evening.lead, 3.194))
        try #expect(near(time(evening, 1140).mark, -1.025))
        try #expect(near(time(evening, 450, day: 1).mark, 2.294))

        // A pace that was told switches the seen one off.
        let told = T.suggest(task: tiringHour, allowed: [ordinary], personChoseDay: true, now: 580, told: packedMorningRelaxedEvening, seen: seen)
        #expect(told.rated.allSatisfy { $0.share(.partHabit) == 0 })
        // Fewer than five times with room says nothing.
        let thin = T.Seen(partHabit: [.evening: T.PartHabit(picked: 0, expected: 2, timesWithRoom: 4)])
        let quiet = T.suggest(task: tiringHour, allowed: [ordinary], personChoseDay: true, now: 580, told: energyOn, seen: thin)
        #expect(quiet.rated.allSatisfy { $0.share(.partHabit) == 0 })
    }

    @Test("Case I: with Energy off a pace counts by half, and the tiredness ratings not at all")
    func energyOff() throws {
        let told = T.Told(pace: [.morning: .packed, .evening: .relaxed])
        let morning = T.suggest(task: tiringHour, allowed: [ordinary], personChoseDay: true, now: 580, told: told)
        #expect(morning.options.map(\.label) == [.asNow])
        #expect(morning.options.first?.reason == .favours(.partPace))
        try #expect(near(time(morning, 660).mark, 2.500))
        #expect(morning.rated.allSatisfy { $0.share(.tiringLimit) == 0 && $0.share(.tiringRun) == 0 && $0.share(.tiredByThen) == 0 })

        let evening = T.suggest(task: plainHour, allowed: week(ordinary), personChoseDay: false, now: 1065, told: told)
        #expect(evening.options.map(\.label) == [.suggested, .nextFreeTime])
        #expect(evening.options.map(\.time.start) == [450, 1140])
        #expect(evening.options.map(\.reason) == [.favours(.partPace), nil])
        #expect(near(evening.lead, 2.0))
        try #expect(near(time(evening, 1140).mark, 0.375))
        try #expect(near(time(evening, 450, day: 1).mark, 2.500))
        try #expect(!time(evening, 1140).isAgainstTheGrain)
    }

    // MARK: Example 2, a heavy day

    @Test("Tiring hours are carried through the day: they build in tiring tasks and ease slowly in free time")
    func carriedTiredness() {
        let expected: [(minute: Int, hours: Double)] = [
            (540, 0), (720, 3.0), (780, 2.5), (840, 2.5), (870, 2.25), (1080, 5.75), (1140, 5.25), (1260, 4.75), (1320, 4.25),
        ]
        for point in expected {
            #expect(near(T.carried(on: heavy, at: point.minute), point.hours), "at \(point.minute)")
        }
        // A restful hour takes an hour away, and it never goes below zero.
        let day = T.Day(daysAway: 0, wake: 420, bedtime: 1380, blocks: [block("Run", 480, 540, .tiring), block("Nap", 540, 660, .restful)])
        #expect(near(T.carried(on: day, at: 540), 1.0))
        #expect(near(T.carried(on: day, at: 600), 0))
        #expect(T.carriedLevels(blocks: day.blocks, wake: 420, until: 1380).allSatisfy { $0 >= 0 })
        #expect(T.carriedLevels(blocks: heavy.blocks, wake: 420, until: 1380).first == 0)
    }

    @Test("Case J: after six and a half tiring hours a tiring task goes to tomorrow first, and tonight carries a caution")
    func heavyEvening() throws {
        let result = T.suggest(task: tiringHour, allowed: week(heavy), personChoseDay: false, now: 1070, told: energyOn)
        #expect(result.options.map(\.label) == [.suggested, .nextFreeTime])
        #expect(result.options.map(\.time.daysAway) == [1, 0])
        #expect(result.options.map(\.time.start) == [450, 1080])
        #expect(result.options.map(\.reason) == [.favours(.tiringLimit), .caution(.tiredByThen)])
        #expect(near(result.lead, 5.5))
        let six = try time(result, 1080)
        #expect(near(six.share(.tiringLimit), -2.0))
        #expect(near(six.share(.tiringRun), -1.5))
        #expect(near(six.share(.tiredByThen), -2.0))
        #expect(near(six.carriedHours, 5.75))
        #expect(near(six.mark, -4.000))
        try #expect(near(time(result, 1110).mark, -2.600))
        try #expect(near(time(result, 1260).mark, -3.100))
        try #expect(near(time(result, 450, day: 1).mark, 1.500))

        // The person chose today themself.
        let chosen = T.suggest(task: tiringHour, allowed: [heavy], personChoseDay: true, further: [tomorrow], now: 1070, told: energyOn)
        #expect(chosen.options.map(\.label) == [.suggested, .nextFreeTime, .anotherDay])
        #expect(chosen.options.map(\.time.start) == [1110, 1080, 450])
        #expect(chosen.options.map(\.reason) == [.caution(.tiredByThen), .caution(.tiredByThen), .favours(.tiringLimit)])

        // The day's limit marks every time alike; the hour's tiredness grows through the day.
        let early = T.suggest(task: tiringHour, allowed: [heavy], personChoseDay: true, now: 480, told: energyOn)
        #expect(early.rated.allSatisfy { near($0.share(.tiringLimit), -2.0) })
        try #expect(time(early, 480).share(.tiredByThen) == 0)
        try #expect(near(time(early, 720).share(.tiredByThen), -1.0))
        try #expect(near(time(early, 1080).share(.tiredByThen), -2.0))

        // A task not marked Tiring: nothing is known against 18:00, and nothing is said.
        let plain = T.suggest(task: plainHour, allowed: week(heavy), personChoseDay: false, now: 1070, told: energyOn)
        #expect(plain.options.map(\.label) == [.asNow])
        #expect(plain.options.first?.time.start == 1080)
        #expect(plain.options.first?.reason == nil)
    }

    @Test("The hour counts by itself: under the day's limit, a tiring task straight after Lab is still against the grain")
    func tiredHourUnderTheLimit() throws {
        var lighter = heavy
        lighter.blocks.removeAll { $0.title == "Study" }
        let halfHour = T.TaskFacts(length: 30, feel: .tiring)
        let result = T.suggest(task: halfHour, allowed: [lighter], personChoseDay: true, now: 1070, told: energyOn)
        let six = try time(result, 1080)
        #expect(six.share(.tiringLimit) == 0)
        #expect(near(six.share(.tiringRun), -1.5))
        #expect(near(six.share(.tiredByThen), -1.5))
        #expect(near(six.personal, -3.0))
        #expect(six.isAgainstTheGrain)
        try #expect(near(time(result, 1110).personal, -1.25))
        let ten = try time(result, 1320)
        #expect(near(ten.carriedHours, 2.0))
        #expect(ten.personal == 0)
    }

    private let call = T.TaskFacts(length: 30, need: .voiceAndEars)

    @Test("Case K: a call is suggested during a commute the person marked as having room for calls")
    func callOnTheCommute() throws {
        let result = T.suggest(task: call, allowed: [heavy], personChoseDay: true, now: 480, told: energyOn)
        #expect(result.rated.count == 22)
        #expect(result.rated.filter { $0.host != nil }.count == 1)
        #expect(result.options.map(\.label) == [.suggested, .nextFreeTime])
        #expect(result.options.map(\.time.start) == [780, 480])
        #expect(result.options.map(\.time.host) == ["Commute", nil])
        #expect(result.options.map(\.reason) == [.favours(.alongside), nil])
        #expect(near(result.lead, 1.5))
        try #expect(near(time(result, 480).mark, 1.500))
        try #expect(near(time(result, 720).mark, 1.233))
        try #expect(near(time(result, 780, hosted: true).mark, 2.667))
        try #expect(near(time(result, 1080).mark, 0.833))

        // What the call needs was only read from its title: it counts for less, and still leads.
        var read = call
        read.needWasRead = true
        let fromTitle = T.suggest(task: read, allowed: [heavy], personChoseDay: true, now: 480, told: energyOn)
        #expect(fromTitle.options.map(\.time.start) == [780, 480])
        #expect(near(fromTitle.lead, 0.9))
        try #expect(near(time(fromTitle, 780, hosted: true).mark, 2.067))

        // At 12:50 the shared time is the sooner one.
        let later = T.suggest(task: call, allowed: [heavy], personChoseDay: true, now: 770, told: energyOn)
        #expect(later.options.map(\.time.start) == [780, 840])
        try #expect(near(time(later, 780, hosted: true).mark, 3.000))
        try #expect(near(time(later, 840).mark, 1.400))
    }

    @Test("Nothing is suggested inside a planned task unless the person said it has room, and room enough")
    func noRoomUnlessSaid() {
        var unmarked = heavy
        unmarked.blocks = unmarked.blocks.map { T.Block(title: $0.title, start: $0.start, end: $0.end, feel: $0.feel, room: .none) }
        let result = T.suggest(task: call, allowed: [unmarked], personChoseDay: true, now: 480, told: energyOn)
        #expect(result.options.map(\.label) == [.asNow])
        #expect(result.options.first?.time.start == 480)
        #expect(result.rated.allSatisfy { $0.host == nil })

        // A task that needs a little attention does not fit a commute that has room only for calls.
        let reading = T.TaskFacts(length: 30, need: .aLittleAttention)
        #expect(T.suggest(task: reading, allowed: [heavy], personChoseDay: true, now: 480).rated.allSatisfy { $0.host == nil })
        // A task with nothing said about what it needs is never shared.
        #expect(T.suggest(task: T.TaskFacts(length: 30), allowed: [heavy], personChoseDay: true, now: 480).rated.allSatisfy { $0.host == nil })
        // The planned task has to be longer than the one that goes inside it.
        let hourCall = T.TaskFacts(length: 60, need: .voiceAndEars)
        #expect(T.suggest(task: hourCall, allowed: [heavy], personChoseDay: true, now: 480).rated.allSatisfy { $0.host == nil })
    }

    @Test("Case L: a due date is a target, so tomorrow can go first and says it is late; a deadline ends the days")
    func dueAndDeadline() throws {
        // L1. Due today, a target.
        let target = T.TaskFacts(length: 60, feel: .tiring, due: T.Due(daysAway: 0, minute: 1380))
        let result = T.suggest(task: target, allowed: week(heavy), personChoseDay: false, now: 1070, told: energyOn)
        #expect(result.options.map(\.label) == [.suggested, .nextFreeTime])
        #expect(result.options.map(\.time.daysAway) == [1, 0])
        #expect(result.options.map(\.time.start) == [450, 1080])
        #expect(result.options.map(\.reason) == [.late(minutes: 570), .caution(.tiredByThen)])
        #expect(near(result.lead, 4.104))
        try #expect(time(result, 1080).share(.dueRoom) == 0)
        try #expect(near(time(result, 1320).share(.dueRoom), -1.000))
        try #expect(near(time(result, 1320).mark, -4.300))
        try #expect(near(time(result, 450, day: 1).share(.dueRoom), -1.396))
        try #expect(near(time(result, 450, day: 1).mark, 0.104))

        // L2. The same date, and it cannot be late: no other day is looked at.
        let deadline = T.TaskFacts(length: 60, feel: .tiring, due: T.Due(daysAway: 0, minute: 1380, cannotBeLate: true))
        let hard = T.suggest(task: deadline, allowed: week(heavy), personChoseDay: false, now: 1070, told: energyOn)
        #expect(hard.rated.allSatisfy { $0.daysAway == 0 && $0.end <= 1380 })
        #expect(hard.options.map(\.label) == [.suggested, .nextFreeTime])
        #expect(hard.options.map(\.time.start) == [1110, 1080])
        #expect(hard.options.map(\.reason) == [.caution(.tiredByThen), .caution(.tiredByThen)])
        // Even where the person chose the day, nothing past the deadline is added.
        let chosen = T.suggest(task: deadline, allowed: [heavy], personChoseDay: true, further: [tomorrow], now: 1070, told: energyOn)
        #expect(chosen.options.allSatisfy { $0.time.daysAway == 0 })

        // L3. Due in five days: every figure is as with no date at all.
        let far = T.TaskFacts(length: 60, feel: .tiring, due: T.Due(daysAway: 5, minute: 1380))
        let dated = T.suggest(task: far, allowed: week(heavy), personChoseDay: false, now: 1070, told: energyOn)
        let undated = T.suggest(task: tiringHour, allowed: week(heavy), personChoseDay: false, now: 1070, told: energyOn)
        #expect(dated.options.map(\.label) == undated.options.map(\.label))
        #expect(dated.options.map(\.time.start) == undated.options.map(\.time.start))
        #expect(dated.options.map(\.reason) == undated.options.map(\.reason))
        #expect(zip(dated.rated, undated.rated).allSatisfy { near($0.mark, $1.mark) })
    }

    @Test("Room before a due date: nothing with room to spare, half at the due moment, all of it a day after")
    func dueValue() {
        let due = 1380
        let ends = [1200, 1320, 1350, 1380, 1380 + 720, 1380 + 1440, 1380 + 2880]
        let expected = [0, 0, -0.25, -0.5, -0.75, -1, -1]
        for (end, value) in zip(ends, expected) {
            #expect(near(T.dueValue(endsAt: end, dueAt: due, room: 60), value), "ending at \(end)")
        }
    }

    // MARK: Rules that hold on any day

    /// A small repeatable source of made-up days.
    private struct Dice {
        var state: UInt64

        mutating func roll(_ sides: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(max(1, sides)))
        }
    }

    private func madeUpDay(_ dice: inout Dice, daysAway: Int) -> T.Day {
        let feels: [EnergyFeel] = [.neutral, .tiring, .restful]
        let rooms: [T.Room] = [.none, .callsAndListening, .lightTasks, .anything]
        let blocks = (0..<dice.roll(7)).map { index in
            let start = 300 + 5 * dice.roll(210)
            let end = min(1440, start + 5 * (1 + dice.roll(36)))
            return T.Block(title: "Block \(daysAway)-\(index)", start: start, end: end, feel: feels[dice.roll(3)], room: rooms[dice.roll(4)])
        }
        return T.Day(daysAway: daysAway, wake: 360 + 15 * dice.roll(13), bedtime: 1260 + 15 * dice.roll(11), blocks: blocks)
    }

    private let lengths = [5, 15, 30, 45, 60, 90, 120]

    @Test("On any day, with nothing told and nothing seen, the one option is exactly the time the app gives now")
    func dayOneEqualsToday() {
        var dice = Dice(state: 2026)
        for round in 0..<400 {
            let today = madeUpDay(&dice, daysAway: 0)
            let next = madeUpDay(&dice, daysAway: 1)
            let now = dice.roll(1440)
            let length = lengths[dice.roll(lengths.count)]

            func busy(_ day: T.Day) -> [(start: Int, end: Int)] { day.blocks.map { (start: $0.start, end: $0.end) } }
            let onToday = FreeTime.firstStart(length: length, busy: busy(today), notBefore: max(now, today.wake), notAfter: today.bedtime)
            let onNext = FreeTime.firstStart(length: length, busy: busy(next), notBefore: next.wake, notAfter: next.bedtime)

            let result = T.suggest(task: T.TaskFacts(length: length), allowed: [today, next], personChoseDay: false, now: now)
            if let start = onToday {
                #expect(result.options.map(\.label) == [.asNow], "round \(round)")
                #expect(result.options.first?.time.daysAway == 0, "round \(round)")
                #expect(result.options.first?.time.start == start, "round \(round)")
            } else if let start = onNext {
                #expect(result.options.map(\.label) == [.asNow], "round \(round)")
                #expect(result.options.first?.time.daysAway == 1, "round \(round)")
                #expect(result.options.first?.time.start == start, "round \(round)")
            } else {
                #expect(result.options.isEmpty, "round \(round)")
            }
            #expect(result.options.allSatisfy { $0.reason == nil }, "round \(round)")
        }
    }

    @Test("On any day, whatever is told: free or inside a task with room, never past a deadline, three options at most, cautions said")
    func rulesOnAnyDay() {
        var dice = Dice(state: 19_122_026)
        let feels: [EnergyFeel?] = [nil, .tiring, .restful, .neutral]
        let needs: [T.Need?] = [nil, .voiceAndEars, .aLittleAttention, .fullAttention]
        let paces: [T.Pace?] = [nil, .packed, .relaxed]
        var shared = 0
        var cautioned = 0

        for round in 0..<400 {
            let today = madeUpDay(&dice, daysAway: 0)
            let next = madeUpDay(&dice, daysAway: 1)
            let now = dice.roll(1440)

            var task = T.TaskFacts(length: lengths[dice.roll(lengths.count)], feel: feels[dice.roll(4)], need: needs[dice.roll(4)])
            task.needWasRead = dice.roll(2) == 0
            let dueKind = dice.roll(3)
            if dueKind > 0 {
                task.due = T.Due(daysAway: dice.roll(3), minute: 600 + dice.roll(780), cannotBeLate: dueKind == 2)
            }
            var told = T.Told(energyOn: dice.roll(4) > 0, limitHours: 1 + dice.roll(6))
            for part in T.DayPart.allCases {
                told.pace[part] = paces[dice.roll(3)]
            }
            var seen = T.Seen()
            if dice.roll(2) == 0 {
                for part in T.DayPart.allCases {
                    seen.partHabit[part] = T.PartHabit(picked: Double(dice.roll(10)), expected: 1 + Double(dice.roll(6)), timesWithRoom: Double(dice.roll(20)))
                }
            }
            let chose = dice.roll(2) == 0
            let allowed = chose ? [today] : [today, next]
            let further = chose ? [next] : []

            let result = T.suggest(task: task, allowed: allowed, personChoseDay: chose, further: further, now: now, told: told, seen: seen)
            let again = T.suggest(task: task, allowed: allowed, personChoseDay: chose, further: further, now: now, told: told, seen: seen)
            #expect(result == again, "round \(round): the same inputs give the same options")
            #expect(result.options.count <= 3, "round \(round)")
            // The next free time is always among them, whatever it is labelled.
            let nextFree = result.rated.filter { $0.host == nil }.min { ($0.daysAway, $0.start) < ($1.daysAway, $1.start) }
            if let nextFree, !result.options.isEmpty {
                #expect(result.options.contains { $0.time.isSameTime(as: nextFree) && ($0.label == .nextFreeTime || $0.label == .asNow) }, "round \(round)")
            }
            let dueAt = task.due.map { $0.daysAway * 1440 + $0.minute }

            for option in result.options {
                let time = option.time
                let day = time.daysAway == 0 ? today : next
                #expect(time.start >= (time.daysAway == 0 ? max(now, day.wake) : day.wake), "round \(round): not in the past, not before Wake Up")
                #expect(time.end <= day.bedtime, "round \(round): not after Bedtime")
                #expect(time.start % 15 == 0, "round \(round)")

                if let hostTitle = time.host {
                    shared += 1
                    let host = day.blocks.first { $0.title == hostTitle }
                    #expect(host != nil, "round \(round)")
                    if let host, let need = task.need {
                        #expect(host.start <= time.start && time.end <= host.end, "round \(round): wholly inside its host")
                        #expect(host.end - host.start > time.length, "round \(round): the host is longer")
                        #expect(need.rawValue <= host.room.rawValue, "round \(round): the host has room for it")
                    } else {
                        Issue.record("round \(round): a shared time for a task with nothing said about what it needs")
                    }
                } else {
                    #expect(!day.blocks.contains { $0.start < time.end && time.start < $0.end }, "round \(round): a free time is clear of everything")
                }

                if let due = task.due, let dueAt, due.cannotBeLate {
                    #expect(time.daysAway * 1440 + time.end <= dueAt, "round \(round): nothing after a deadline")
                }
                if let dueAt, time.daysAway * 1440 + time.end > dueAt {
                    #expect(option.reason == .late(minutes: time.daysAway * 1440 + time.end - dueAt), "round \(round): a late time says so")
                } else if time.isAgainstTheGrain {
                    cautioned += 1
                    if case .caution = option.reason {} else {
                        Issue.record("round \(round): a time against the grain was shown without its caution")
                    }
                }
                if option.label == .anotherDay {
                    #expect(!time.isAgainstTheGrain, "round \(round)")
                    #expect(time.daysAway == 1, "round \(round)")
                }
            }
            if !told.energyOn {
                #expect(result.rated.allSatisfy { $0.share(.tiringLimit) == 0 && $0.share(.tiringRun) == 0 && $0.share(.tiredByThen) == 0 }, "round \(round)")
            }
        }
        // The made-up days did reach the cases these rules are about.
        #expect(shared > 0)
        #expect(cautioned > 0)
    }
}
