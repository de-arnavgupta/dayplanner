import Foundation
import Testing
@testable import Planner

/// What the Plan sheet holds: the time put forward, the others, and "Not right?".
@Suite("Planning a task: the time put forward")
@MainActor
struct TaskPlanTests {
    typealias T = TaskTiming

    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: Date()) }

    private func at(_ minute: Int, daysAway: Int = 0) -> Date {
        calendar.date(byAdding: .minute, value: minute + daysAway * 1440, to: today)!
    }

    private func planned(_ title: String, _ daysAway: Int, _ start: Int, _ length: Int) -> PlannerTask {
        let key = DayKeyFormatter.string(from: calendar.date(byAdding: .day, value: daysAway, to: today)!)
        return PlannerTask(title: title, dayKey: key, startMinuteOfDay: start, durationMinutes: length)
    }

    private var bookends: [PlannerTask] {
        let key = DayKeyFormatter.string(from: calendar.date(byAdding: .day, value: -28, to: today)!)
        return [
            PlannerTask(title: "Wake Up", dayKey: key, startMinuteOfDay: 420, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
            PlannerTask(title: "Bedtime", dayKey: key, startMinuteOfDay: 1380, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
        ]
    }

    private func plan(_ title: String, _ minutes: Int = 30, among tasks: [PlannerTask] = [], now: Int = 420, store: TaskTimingStore = TaskTimingStore()) -> TaskPlan {
        let task = PlannerTask(title: title, durationMinutes: minutes)
        return TaskPlan(task: task, tasks: bookends + tasks + [task], store: store, now: { self.at(now) })
    }

    @Test("With nothing learned a shop is not suggested before it opens, and nothing else changes")
    func usualHours() throws {
        let shop = plan("Buy groceries")
        #expect(shop.daysAway == 0)
        #expect(shop.minute == 600)
        #expect(shop.note(at: 600).text == "When most shops are open")
        // The next free time is still there to take.
        #expect(shop.others.contains { $0.label == .nextFreeTime && $0.time.start < 540 })
        #expect(plan("Tidy desk").minute < 540)
        #expect(plan("Call mum").minute == 540)
        #expect(T.usualHours("Call the bank") == .office)
        #expect(T.usualHours("Marketing plan") == nil)
        // Late in the evening, tomorrow.
        let late = plan("Call mum", now: 1290)
        #expect(late.daysAway == 1)
        #expect(late.minute == 540)
    }

    @Test("The time put forward is never listed again beneath itself")
    func others() throws {
        let shop = plan("Buy groceries")
        #expect(!shop.others.contains { shop.isChosen($0) })
        #expect(shop.others.allSatisfy { shop.rowLine(for: $0) != shop.note(at: shop.minute).text })
        let before = shop.minute
        let other = try #require(shop.others.first)
        shop.choose(other)
        #expect(shop.minute == other.time.start)
        #expect(!shop.others.contains { shop.isChosen($0) })
        #expect(shop.others.contains { $0.time.start == before })
    }

    @Test("Earlier, later and a different day each find a time that is one")
    func notRight() {
        let task = plan("Tidy desk", now: 600)
        let start = task.minute
        #expect(!task.canChange(.earlier))
        task.change(.later)
        #expect(task.daysAway == 0)
        #expect(task.minute >= start + 60)
        let later = task.minute
        #expect(task.canChange(.earlier))
        task.change(.earlier)
        #expect(task.minute <= later - 60)
        // Turned down day after day, no day comes back.
        var seen: Set<Int> = [0]
        while task.canChange(.otherDay) {
            task.change(.otherDay)
            #expect(seen.insert(task.daysAway).inserted)
        }
        #expect(seen.count == 7)
    }

    @Test("How tiring goes to the kind the name speaks of, or the one the person says, and never to a guess")
    func tiring() {
        let store = TaskTimingStore()
        let gym = plan("Gym", 45, store: store)
        #expect(gym.kind == .body)
        #expect(gym.levels(tiring: 1, kind: nil)?.first == 1)
        let unknown = plan("Stuff", store: store)
        #expect(unknown.tiring == nil)
        #expect(unknown.levels(tiring: 3, kind: nil) == nil)
        #expect(unknown.levels(tiring: 3, kind: .mind) == [0, 3, 0])
        unknown.change(nil, levels: [0, 3, 0])
        #expect(unknown.tiring == 3)
        #expect(store.memory.corrections.byName["stuff"] == [0, 3, 0])
    }

    @Test("A time set by hand is kept to the quarter hour, inside the day, and says what it lands on")
    func byHand() {
        let task = plan("Tidy desk", 60, among: [planned("Cricket", 0, 840, 180)], now: 600)
        task.choose(minute: 904)
        #expect(task.minute % 15 == 0)
        #expect(task.note(at: task.minute).text == "Overlaps Cricket")
        #expect(task.note(at: task.minute).isCaution)
        #expect(task.note(at: 480).text == "This time has passed")
        task.choose(minute: 1439)
        #expect(task.minute + 60 <= 1440)
    }

    @Test("Each day has up to three times, one for each part of it, earliest first")
    func timesOnDay() {
        let task = plan("Tidy desk", now: 420)
        task.choose(day: at(0, daysAway: 2))
        let times = task.timesOnDay.map(\.time)
        #expect(times.count == 3)
        #expect(times.map(\.start) == times.map(\.start).sorted())
        #expect(times.allSatisfy { $0.daysAway == 2 })
        #expect(times.contains { $0.start == task.minute })
        // Past the week: no suggestions, and a free time all the same.
        task.choose(day: at(0, daysAway: 20))
        #expect(task.timesOnDay.isEmpty)
        #expect(task.minute >= 420)
    }

    @Test("A week with no room still opens, and says what the time lands on")
    func full() {
        let task = plan("Tidy desk", among: (0..<7).map { planned("Shift", $0, 0, 1440) })
        #expect(task.options.isEmpty)
        #expect(task.others.isEmpty)
        #expect(task.note(at: task.minute).isCaution)
    }

    @Test("Taking the time put forward counts as that, one found or shown as a suggestion, one of their own as theirs")
    func learning() throws {
        let store = TaskTimingStore()
        plan("Buy groceries", store: store).commit()
        let found = plan("Buy groceries", store: store)
        found.change(.later)
        found.commit()
        let shown = plan("Tidy desk", store: store)
        shown.didShow(shown.timesOnDay)
        shown.choose(try #require(shown.timesOnDay.last))
        shown.commit()
        let own = plan("Tidy desk", store: store)
        own.choose(minute: 1005)
        own.commit()
        #expect(store.memory.episodes.map(\.how) == [.firstSuggestion, .otherSuggestion, .otherSuggestion, .byHand])
    }

    @Test("A ride is asked about after a call is planned, and put away without an answer it is not asked again")
    func rideQuestion() {
        let store = TaskTimingStore()
        let ride = planned("Train to work", 1, 500, 40)
        let first = plan("Call mum", 20, among: [ride], now: 1200, store: store)
        #expect(first.advisor.question(after: first.answer) == .ride("Train to work"))
        first.advisor.answer(.ride("Train to work"), nil)
        let second = plan("Call mum", 20, among: [ride], now: 1200, store: store)
        #expect(second.advisor.question(after: second.answer) == nil)
        #expect(store.memory.rooms.isEmpty)
    }
}
