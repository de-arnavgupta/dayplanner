import Foundation
import Testing
@testable import Planner

/// A trial run of the timing engine on made-up people, through the same path the Inbox's Plan
/// sheet uses: saved tasks in, `TaskTimingGatherer.suggest` out, the time picked told back.
///
/// It runs only when `TRIAL_PEOPLE` names a folder of people (one JSON file each, written by
/// `export.py` beside the design notes) and writes what happened to the folder `TRIAL_OUT`:
///
///     TEST_RUNNER_TRIAL_PEOPLE=… TEST_RUNNER_TRIAL_OUT=… xcodebuild test … -only-testing:PlannerTests/TaskTimingTrialTests
///
/// Each file holds a person's calendar, every time they sat down to give a task a time, the
/// time they chose, and for every quarter-hour that was truly open to them how well it suited
/// them and whether they would not have wanted it. The engine sees only what a planner would:
/// the calendar and the times chosen so far.
nonisolated enum Trial {
    static let environment = ProcessInfo.processInfo.environment
    static let folder = environment["TRIAL_PEOPLE"]
    static let out = environment["TRIAL_OUT"]
    static let weeks = Int(environment["TRIAL_WEEKS"] ?? "") ?? 4
    /// How often the made-up person simply takes a first suggestion they do not mind.
    static let takes = Double(environment["TRIAL_TAKES"] ?? "") ?? 0.6

    static var ids: [String] {
        guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        let only = environment["TRIAL_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        return names.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
            .filter { only?.contains($0) ?? true }.sorted()
    }

    nonisolated struct Entry: Decodable, Sendable {
        let name: String
        let start: Int
        let end: Int

        init(from decoder: Decoder) throws {
            var list = try decoder.unkeyedContainer()
            name = try list.decode(String.self)
            start = try list.decode(Int.self)
            end = try list.decode(Int.self)
        }
    }

    nonisolated struct Day: Decodable, Sendable {
        let index: Int
        let date: String
        let wake: Int
        let bed: Int
        let cal: [Entry]
    }

    nonisolated struct Placement: Decodable, Sendable {
        let id: Int
        let decided_day: Int
        let decided_at: Int
        let task: String
        let length: Int
        let chosen: [Int]
        let horizon: Int
        let outcome: String?
        let moved_to: [Int]?
        let snap: [String: [Entry]]
        /// Day, start, how well it truly suited them (0 to 1), and 1 when they would not want it.
        let grid: [[Double]]
    }

    nonisolated struct Person: Decodable, Sendable {
        let person: String
        let days: [Day]
        let placements: [Placement]
    }

    /// What became of one suggestion: 0 a time they did not mind, 1 a time they would not want,
    /// 2 a time that was not open to them at all, 3 nothing was suggested.
    nonisolated struct Verdict: Encodable, Sendable {
        var kind = 3
        var truth = 0.0
        var day = -1
        var start = -1
    }

    nonisolated struct ArmRow: Encodable, Sendable {
        var first = Verdict()
        /// How many times were listed, and whether any was one they did not mind.
        var listed = 0
        var anyFine = false
        /// The best truth among the times listed.
        var bestListed = 0.0
        /// A pattern was given as the reason for the first time.
        var saidPattern = false
        var saidCaution = false
        var asked = false
        /// How the pick went into the record: 0 not kept, 1 first suggestion, 2 another listed, 3 by hand.
        var kept = 0
    }

    nonisolated struct Row: Encodable, Sendable {
        var id: Int
        var week: Int
        var name: String
        /// The best any open time was, and what the time they chose was.
        var best = 0.0
        var chosen = 0.0
        var open = 0
        var unwantedOpen = 0
        /// The next free time: what the app offers today.
        var nextFree = Verdict()
        /// The engine with nothing learned.
        var plain = ArmRow()
        /// The engine learning from the times they chose.
        var learning = ArmRow()
        /// The same, for a person who often just takes the first suggestion when they do not mind it.
        var taking = ArmRow()
        /// Other ways of choosing the first time from the same record, scored beside the one in use:
        /// only the patterns sure enough to be said; and a time put ahead of the next free time
        /// only when something learned speaks for it, never only because less speaks against it.
        var sureOnly = Verdict()
        var backed = Verdict()
    }

    nonisolated struct WeekState: Encodable, Sendable {
        var week: Int
        var arm: String
        var episodes: Int
        var inUse: Int
        var reliable: Int
        var looked: Int
        var weights: [Double]
        var oneNumber: Bool
        var question: Bool
        var seconds: Double
        var patterns: [String]
    }

    nonisolated struct Result: Encodable, Sendable {
        var person: String
        var rows: [Row]
        var states: [WeekState]
    }

    /// A small repeatable source of chance, so a run can be made again exactly.
    nonisolated struct Chance {
        var state: UInt64
        init(_ seed: String) {
            state = seed.utf8.reduce(1_469_598_103_934_665_603) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        }
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }
    }

    /// One person's month as the app can load it with `-demoTimingFile`: days counted from today.
    nonisolated struct Month: Encodable, Sendable {
        nonisolated struct Entry: Encodable, Sendable {
            var title: String
            var daysAway: Int
            var start: Int
            var minutes: Int
            var anchor: Bool
        }
        nonisolated struct Waiting: Encodable, Sendable {
            var title: String
            var minutes: Int
        }
        var tasks: [Entry] = []
        var inbox: [Waiting] = []
        var memory = TaskTiming.Memory()
    }

    static func read(_ id: String) throws -> Person {
        let url = URL(fileURLWithPath: folder ?? "").appendingPathComponent(id + ".json")
        return try JSONDecoder().decode(Person.self, from: Data(contentsOf: url))
    }

    /// A figure worth keeping from a test that measures and does not only pass or fail.
    static func note(_ line: String) {
        guard let out else { return }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: out).appendingPathComponent("notes.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    static func write(_ result: Result, tag: String = "") {
        guard let out else { return }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: out).appendingPathComponent(result.person + tag + ".json")
        try? JSONEncoder().encode(result).write(to: url)
    }
}

@Suite("Task timing: trial run on made-up people", .enabled(if: Trial.folder != nil))
@MainActor
struct TaskTimingTrialTests {
    typealias T = TaskTiming

    @Test("A person's first weeks, replayed through the Plan sheet's path", arguments: Trial.ids)
    func replay(id: String) async throws {
        let person = try Trial.read(id)
        let result = await Self.replay(person, weeks: Trial.weeks)
        Trial.write(result)
        #expect(!result.rows.isEmpty)
    }

    /// One person's first four weeks, moved so that their fifth Monday is this week's, and written
    /// out as the app would hold it that morning: to be looked at with `-demoTimingFile`.
    @Test("A person's first month, written out for the app to show", .enabled(if: Trial.environment["TRIAL_SHOW"] != nil))
    func show() async throws {
        let person = try Trial.read(Trial.environment["TRIAL_SHOW"] ?? "")
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        // Their day 0 is a Monday: the Monday four weeks before this week's.
        let back = (calendar.component(.weekday, from: today) + 5) % 7
        let origin = calendar.date(byAdding: .day, value: -back - 28, to: today)!
        var month = Trial.Month()
        _ = await Self.replay(person, weeks: 4, origin: origin, month: &month)
        let data = try JSONEncoder().encode(month)
        let out = URL(fileURLWithPath: Trial.out ?? NSTemporaryDirectory())
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try data.write(to: out.appendingPathComponent("month-\(person.person).json"))
        #expect(!month.tasks.isEmpty)
    }

    /// Learns from the weeks that are over, away from the main actor so people run side by side.
    static func learn(_ store: TaskTimingStore, through week: Int, arm: String, states: inout [Trial.WeekState], patterns: Bool) async {
        let record = store.memory
        guard !record.episodes.isEmpty, (record.learnedThrough ?? Int.min) < week else { return }
        let clock = ContinuousClock()
        let began = clock.now
        let lesson = await Task.detached(priority: .userInitiated) { record.lesson(through: week) }.value
        let took = clock.now - began
        guard let lesson else { return }
        store.change { $0.adopt(lesson) }
        let memory = store.memory
        states.append(Trial.WeekState(
            week: week, arm: arm, episodes: memory.episodes.count, inUse: memory.found.count,
            reliable: memory.found.filter(\.reliable).count, looked: memory.looked,
            weights: memory.weights ?? T.Person.startingWeights, oneNumber: memory.usesOneNumber,
            question: memory.question != nil,
            seconds: Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18,
            patterns: patterns ? memory.found.enumerated().map { number, found in
                let row = T.PatternRow(id: "\(number)", found: found, standing: memory.standing(of: found), examples: memory.examples(on: found.pattern.rung))
                return "\(found.reliable ? "sure" : "unsure") | \(TaskTimingWords.patternTitle(row, calendar: .current)) | \(found.taken) of \(found.open) | amount \((found.amount * 100).rounded() / 100)"
            } : []
        ))
    }

    /// The first time under another rule: a time is put ahead of the next free time only when what
    /// was learned speaks for it. Where nothing does, the general ratings alone decide, as they
    /// would with nothing learned.
    static func backed(_ answer: TaskTimingGatherer.Answer) -> T.Candidate? {
        guard let nextFree = answer.first else { return answer.options.first?.time }
        func ahead(_ best: T.Candidate?, by lead: (T.Candidate) -> Double) -> T.Candidate? {
            guard let best, !best.isSameTime(as: nextFree), lead(best) - lead(nextFree) >= T.Number.margin - T.Number.epsilon else { return nil }
            return best
        }
        let spokenFor = answer.rated.filter { $0.share(.learned) > T.Number.epsilon }
        if let best = ahead(T.best(of: spokenFor), by: { $0.personal }) { return best }
        func general(_ time: T.Candidate) -> Double { time.personal - time.share(.learned) }
        let plain = answer.rated.max { (general($0), -$0.daysAway, -$0.start) < (general($1), -$1.daysAway, -$1.start) }
        return ahead(plain, by: general) ?? nextFree
    }

    static func replay(_ person: Trial.Person, weeks: Int) async -> Trial.Result {
        var month = Trial.Month()
        return await replay(person, weeks: weeks, origin: nil, month: &month)
    }

    static func replay(_ person: Trial.Person, weeks: Int, origin moved: Date?, month: inout Trial.Month) async -> Trial.Result {
        let calendar = Calendar.current
        let parts = person.days[0].date.split(separator: "-").compactMap { Int($0) }
        let origin = moved ?? calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
        func date(_ day: Int) -> Date { calendar.date(byAdding: .day, value: day, to: origin)! }
        func key(_ day: Int) -> String { DayKeyFormatter.string(from: date(day)) }
        let wakes = person.days.map(\.wake).sorted()
        let beds = person.days.map(\.bed).sorted()
        let usualWake = wakes[wakes.count / 2]
        let usualBed = beds[beds.count / 2]

        func entry(_ entry: Trial.Entry, _ day: Int) -> PlannerTask {
            PlannerTask(title: entry.name, dayKey: key(day), startMinuteOfDay: entry.start, durationMinutes: max(1, entry.end - entry.start))
        }
        /// Wake Up and Bedtime as the app keeps them: one of each on the day.
        func ends(_ day: Int) -> [PlannerTask] {
            guard person.days.indices.contains(day) else { return [] }
            return [
                PlannerTask(title: "Wake Up", dayKey: key(day), startMinuteOfDay: person.days[day].wake, durationMinutes: 30, isBookendAnchor: true),
                PlannerTask(title: "Bedtime", dayKey: key(day), startMinuteOfDay: person.days[day].bed, durationMinutes: 30, isBookendAnchor: true),
            ]
        }
        var fixed: [Int: [PlannerTask]] = [:]
        func past(_ day: Int) -> [PlannerTask] {
            if let made = fixed[day] { return made }
            guard person.days.indices.contains(day) else { return [] }
            let made = ends(day) + person.days[day].cal.map { entry($0, day) }
            fixed[day] = made
            return made
        }

        let learning = TaskTimingStore()
        let taking = TaskTimingStore()
        var chance = Trial.Chance(person.person)
        var rows: [Trial.Row] = []
        var states: [Trial.WeekState] = []
        /// Where each task placed so far is now: its first place, or where it was moved to once that time had passed.
        var placed: [(day: Int, start: Int, firstDay: Int, firstStart: Int, moved: [Int]?, name: String, length: Int)] = []

        for placement in person.placements where placement.decided_day < weeks * 7 {
            let today = placement.decided_day
            let now = calendar.date(bySettingHour: placement.decided_at / 60, minute: placement.decided_at % 60, second: 0, of: date(today))!
            let week = T.week(of: now)

            var tasks: [PlannerTask] = []
            for day in (today - T.Number.historyDays)..<today where day >= 0 {
                tasks += past(day)
                for one in placed {
                    var place = (one.firstDay, one.firstStart)
                    if let moved = one.moved, (one.firstDay, one.firstStart) < (today, placement.decided_at) { place = (moved[0], moved[1]) }
                    if place.0 == day {
                        tasks.append(PlannerTask(title: one.name, dayKey: key(day), startMinuteOfDay: place.1, durationMinutes: one.length))
                    }
                }
            }
            for day in today...(today + 6) {
                tasks += ends(day)
                tasks += (placement.snap[String(day)] ?? []).map { entry($0, day) }
            }
            let task = PlannerTask(title: placement.task, durationMinutes: placement.length)
            tasks.append(task)

            var truth: [Int: (truth: Double, unwanted: Bool)] = [:]
            for cell in placement.grid where cell.count == 4 {
                truth[Int(cell[0]) * 1440 + Int(cell[1])] = (cell[2], cell[3] > 0.5)
            }
            func verdict(_ time: T.Candidate?) -> Trial.Verdict {
                guard let time else { return Trial.Verdict() }
                let day = today + time.daysAway
                guard let cell = truth[day * 1440 + time.start] else { return Trial.Verdict(kind: 2, truth: 0, day: day, start: time.start) }
                return Trial.Verdict(kind: cell.unwanted ? 1 : 0, truth: cell.truth, day: day, start: time.start)
            }

            var row = Trial.Row(id: placement.id, week: today / 7 + 1, name: placement.task)
            row.best = truth.values.map(\.truth).max() ?? 0
            row.chosen = truth[placement.chosen[0] * 1440 + placement.chosen[1]]?.truth ?? -1
            row.open = truth.count
            row.unwantedOpen = truth.values.filter(\.unwanted).count

            func ask(_ store: TaskTimingStore) -> TaskTimingGatherer.Answer {
                TaskTimingGatherer.suggest(for: task, among: tasks, now: now, store: store, fallbackWake: usualWake, fallbackSleep: usualBed, calendar: calendar)
            }
            func judge(_ answer: TaskTimingGatherer.Answer) -> Trial.ArmRow {
                var arm = Trial.ArmRow()
                arm.first = verdict(answer.options.first?.time)
                arm.listed = answer.options.count
                let all = answer.options.map { verdict($0.time) }
                arm.anyFine = all.contains { $0.kind == 0 }
                arm.bestListed = all.map(\.truth).max() ?? 0
                if let first = answer.options.first {
                    if case .favours(.learned) = first.reason { arm.saidPattern = true }
                    if case .caution = first.reason { arm.saidCaution = true }
                }
                arm.asked = answer.asks
                return arm
            }
            /// Tells the store what was picked, and says how it went into the record. The made-up
            /// person never says what a task takes: asked, they plan it without answering.
            func pick(_ day: Int, _ start: Int, in answer: TaskTimingGatherer.Answer, store: TaskTimingStore) -> Int {
                let before = store.memory.episodes.count
                let last = store.memory.episodes.last
                let advisor = TaskTimingAdvisor(task: task, store: store, now: { now }, everything: { tasks })
                if answer.asks { advisor.wavedAway() }
                advisor.picked(day: date(day), minute: start, in: answer, calendar: calendar)
                let memory = store.memory
                guard memory.episodes.count > before || memory.episodes.last != last, let episode = memory.episodes.last else { return 0 }
                switch episode.how {
                case .firstSuggestion: return 1
                case .otherSuggestion: return 2
                case .byHand: return 3
                }
            }

            // Nothing learned: a store with nothing in it.
            let plain = ask(TaskTimingStore())
            row.plain = judge(plain)
            row.nextFree = verdict(plain.first)

            // Learning from the times they chose.
            await learn(learning, through: week - 1, arm: "learning", states: &states, patterns: true)
            let learned = ask(learning)
            row.learning = judge(learned)
            let minute = DayKeyFormatter.minuteOfDay(from: now, calendar: calendar)
            var sure = learned.person
            sure.patterns = sure.patterns.filter(\.maySay)
            row.sureOnly = verdict(T.suggest(
                task: learned.facts, allowed: learned.days, personChoseDay: false, dayBefore: learned.dayBefore, now: minute, person: sure
            ).options.first?.time)
            row.backed = verdict(Self.backed(learned))
            row.learning.kept = pick(placement.chosen[0], placement.chosen[1], in: learned, store: learning)

            // The same person, when they often take a first suggestion they do not mind.
            await learn(taking, through: week - 1, arm: "taking", states: &states, patterns: false)
            let offered = ask(taking)
            row.taking = judge(offered)
            if row.taking.first.kind == 0, chance.next() < Trial.takes {
                row.taking.kept = pick(row.taking.first.day, row.taking.first.start, in: offered, store: taking)
            } else {
                row.taking.kept = pick(placement.chosen[0], placement.chosen[1], in: offered, store: taking)
            }

            rows.append(row)
            placed.append((placement.chosen[0], placement.chosen[1], placement.chosen[0], placement.chosen[1], placement.moved_to, placement.task, placement.length))
        }
        if moved != nil {
            // The morning after the last of those weeks: the weeks are learned from, the calendar
            // is as it stands, and the next tasks they will want to place wait in the Inbox.
            let first = weeks * 7
            let now = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: date(first))!
            await learn(learning, through: T.week(of: now) - 1, arm: "learning", states: &states, patterns: true)
            for day in (first - T.Number.historyDays)..<(first + 7) where person.days.indices.contains(day) {
                month.tasks.append(Trial.Month.Entry(title: "Wake Up", daysAway: day - first, start: person.days[day].wake, minutes: 30, anchor: true))
                month.tasks.append(Trial.Month.Entry(title: "Bedtime", daysAway: day - first, start: min(person.days[day].bed, 1410), minutes: 30, anchor: true))
                for entry in person.days[day].cal {
                    month.tasks.append(Trial.Month.Entry(title: entry.name, daysAway: day - first, start: entry.start, minutes: entry.end - entry.start, anchor: false))
                }
                for one in placed {
                    let place = one.moved.map { ($0[0], $0[1]) } ?? (one.firstDay, one.firstStart)
                    if place.0 == day {
                        month.tasks.append(Trial.Month.Entry(title: one.name, daysAway: day - first, start: place.1, minutes: one.length, anchor: false))
                    }
                }
            }
            var seen = Set<String>()
            for placement in person.placements where placement.decided_day >= first && seen.insert(placement.task).inserted && month.inbox.count < 8 {
                month.inbox.append(Trial.Month.Waiting(title: placement.task, minutes: placement.length))
            }
            month.memory = learning.memory
        }
        return Trial.Result(person: person.person, rows: rows, states: states)
    }
}
