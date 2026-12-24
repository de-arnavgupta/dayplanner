import Foundation

/// LEARN: patterns found in the times the person gives tasks. See TaskTiming.swift.
///
/// Nothing here lists what a habit may be about. Each time a task is given a time is kept as an
/// episode: the time chosen, the other times that were open, and what each day held. A task is
/// put on a ladder from its very name up to any task, and each fact about a time (the hour, the
/// weekday, what comes just before it) is one of an open set. A pattern is one rung with one
/// fact, and whether times like that were taken more or less often than the rest of what is
/// known would expect.
///
/// A pattern comes into use only if weeks it was not fitted on are predicted better with it.
/// That bar orders times well and lets false patterns through, so there is a second, higher bar
/// (the gain must exceed the natural logarithm of the number of patterns looked at) before a
/// pattern may be said, asked about or shown as learned. Both were measured on people written
/// by someone who had not seen the method.
///
/// What is fixed in advance, and so is not learned: the families of facts below, where the parts
/// of the day begin and end, that Saturday and Sunday are free days, and the numbers in `Finding`.
nonisolated extension TaskTiming {

    /// The numbers of the search. The first five are those that were tested.
    nonisolated enum Finding {
        /// Episodes of its own a pattern needs before it is looked at.
        static let ownEpisodes = 6
        /// The pull of every amount towards nothing, and how much harder after the person said no.
        static let pull = 1.2
        static let pullAfterNo = 4.0
        /// The record is cut into this many stretches of weeks, each hidden in turn.
        static let folds = 8
        /// An episode this many weeks old counts half.
        static let halfLifeWeeks = 26.0
        /// How many patterns may be in use at once.
        static let limit = 24
        /// A pattern is not looked at closely unless times like it were taken this many standard
        /// deviations more or less often than expected.
        static let worthALook = 1.0
        /// Open times kept in an episode.
        static let timesKept = 48
        /// Entries this close before or after a time are "straight" before or after it, or "near" it.
        static let straight = 30
        static let near = 120
        /// The pull of each general weight towards its start, and how far from it one may go.
        static let weightPull = 3.0
        static let weightLimit = 4.0
        /// What a time counts that was chosen and then not kept, for a person who ticks all they plan.
        static let notKept = 0.1
        /// What came of their tasks is gone by once this many are known.
        static let outcomesNeeded = 8
        /// A task left unticked says as much as it can once they tick this share of what they plan.
        static let ticksInFull = 0.5
        /// The last weeks a pattern they were sure of is held against, and how often a time like
        /// it must have been open in them.
        static let recentWeeks = 3
        static let recentOpen = 5
        /// How much less likely those weeks' choices must be with the pattern than without it for
        /// the habit to count as changed.
        static let turned = 1.5
        /// What a time chosen before a habit changed counts.
        static let beforeTurn = 0.25
    }

    // MARK: Ladders

    /// One rung of a ladder, from a very name up to anything.
    nonisolated struct Rung: Hashable, Codable, Sendable {
        nonisolated enum Level: Int, Codable, Sendable {
            /// This name, however it is capitalised or punctuated.
            case name
            /// A word in the name, three letters or longer: the person's own vocabulary.
            case word
            /// The group the list of words puts it in.
            case sort
            /// The kinds it is heavy on, or "little".
            case takes
            case any
        }
        var level: Level
        var value = ""

        static let any = Rung(level: .any)
    }

    /// A task's ladder, narrowest first. With no reader of meanings on the device, the rungs
    /// between a name and "any task" are the words of the name itself.
    static func rungs(name: String, shares: [Double]) -> [Rung] {
        var rungs = nameRungs(name)
        let top = shares.max() ?? 0
        let heavy = Kind.allCases.filter { top >= 2.0 / 3 - Number.epsilon && shares[$0.rawValue] >= top - Number.epsilon }
        rungs.append(Rung(level: .takes, value: heavy.isEmpty ? "little" : heavy.map { String($0.rawValue) }.joined()))
        rungs.append(.any)
        return rungs
    }

    /// The rungs a name alone gives: the name, its words, and its group in the list of words.
    static func nameRungs(_ name: String) -> [Rung] {
        let key = nameKey(name)
        guard !key.isEmpty else { return [] }
        var rungs = [Rung(level: .name, value: key)]
        var seen = Set<String>()
        for word in key.split(separator: " ").map(String.init) where word.count >= 3 && seen.insert(word).inserted {
            rungs.append(Rung(level: .word, value: word))
        }
        if let sort = readWords(name).sort { rungs.append(Rung(level: .sort, value: sort)) }
        return rungs
    }

    // MARK: Facts about a time

    /// One plain fact about a time on a day. Each belongs to a family, and a family can be added
    /// without changing anything else.
    nonisolated struct Fact: Hashable, Codable, Sendable {
        nonisolated enum Family: String, Codable, Sendable {
            // The clock and the day.
            case hour, part, half, weekday, dayKind, weekdayPart, dayKindPart, sinceWaking, beforeBed, ahead
            // What is around the time.
            case booked, carrying, after, before, nothingBefore, nothingAfter, during, freeStretch

            /// Patterns about what is around a time were wrong more than twice as often as
            /// patterns about the clock, so they need the higher bar even to be used.
            var isAround: Bool {
                switch self {
                case .hour, .part, .half, .weekday, .dayKind, .weekdayPart, .dayKindPart, .sinceWaking, .beforeBed, .ahead: false
                case .booked, .carrying, .after, .before, .nothingBefore, .nothingAfter, .during, .freeStretch: true
                }
            }
        }
        var family: Family
        /// The hour, the part of the day, the weekday, a range: whatever the family counts in.
        var value = ""
        /// For what comes before, after or during: which entry, at a rung of its own ladder.
        var entry: Rung? = nil
    }

    /// The parts of a day, by the minute each starts at.
    static let dayParts: [(from: Int, name: String)] = [
        (0, "early"), (540, "morning"), (720, "midday"), (840, "afternoon"), (1020, "evening"), (1260, "late")
    ]

    static func dayPart(_ minute: Int) -> String {
        dayParts.last { $0.from <= minute }?.name ?? "early"
    }

    /// Something planned on a day, as an episode keeps it.
    nonisolated struct Entry: Equatable, Codable, Sendable {
        var name: String
        var start: Int
        var end: Int
        /// Its level of each kind, as it was read then.
        var levels: [Int]
    }

    /// A day as an episode keeps it.
    nonisolated struct DayShot: Equatable, Codable, Sendable {
        /// Days after the day the time was chosen on.
        var ahead: Int
        /// 1 for Sunday. 0 when not known.
        var weekday: Int
        var wake: Int
        var bedtime: Int
        var entries: [Entry]

        init(ahead: Int, weekday: Int, wake: Int, bedtime: Int, entries: [Entry]) {
            self.ahead = ahead
            self.weekday = weekday
            self.wake = wake
            self.bedtime = bedtime
            self.entries = entries
        }

        init(_ day: Day) {
            self.init(
                ahead: day.daysAway, weekday: day.weekday, wake: day.wake, bedtime: day.bedtime > day.wake ? day.bedtime : 1440,
                entries: day.blocks.filter { $0.end > $0.start }.map { block in
                    Entry(
                        name: block.title, start: block.start, end: block.end,
                        levels: Kind.allCases.map { block.profile[$0].isKnown ? block.profile[$0].level : 0 }
                    )
                }
            )
        }
    }

    /// A day with each entry's ladder worked out once, since every time on it asks for them.
    nonisolated struct Prepared: Sendable {
        let day: DayShot
        let ladders: [[Rung]]
        let booked: Int

        init(_ day: DayShot) {
            self.day = day
            ladders = day.entries.map { entry in
                // An entry's ladder is its name, its words, what it is heavy on, and anything.
                var rungs = TaskTiming.nameRungs(entry.name).filter { $0.level != .sort }
                for kind in Kind.allCases where entry.levels[kind.rawValue] >= 2 {
                    rungs.append(Rung(level: .takes, value: String(kind.rawValue)))
                }
                rungs.append(.any)
                return rungs
            }
            booked = day.entries.reduce(0) { $0 + $1.end - $1.start }
        }
    }

    private static func range(_ hours: Double, _ edges: [Double]) -> String {
        String(edges.firstIndex { hours < $0 } ?? edges.count)
    }

    /// Every fact about one time, in a fixed order.
    static func facts(start: Int, length: Int, host: String?, carried: [Double], on prepared: Prepared) -> [Fact] {
        let day = prepared.day
        let end = start + length
        let part = dayPart(start)
        var facts: [Fact] = [
            Fact(family: .hour, value: String(start / 60)),
            Fact(family: .part, value: part),
            Fact(family: .half, value: start < 720 ? "before" : "after")
        ]
        if (1...7).contains(day.weekday) {
            let kind = day.weekday == 1 || day.weekday == 7 ? "free" : "working"
            facts.append(Fact(family: .weekday, value: String(day.weekday)))
            facts.append(Fact(family: .dayKind, value: kind))
            facts.append(Fact(family: .weekdayPart, value: "\(day.weekday) \(part)"))
            facts.append(Fact(family: .dayKindPart, value: "\(kind) \(part)"))
        }
        facts.append(Fact(family: .sinceWaking, value: range(Double(start - day.wake) / 60, [1, 3, 6, 10])))
        facts.append(Fact(family: .beforeBed, value: range(Double(day.bedtime - end) / 60, [1, 3])))
        facts.append(Fact(family: .ahead, value: String(min(2, max(0, day.ahead)))))
        facts.append(Fact(family: .booked, value: range(Double(prepared.booked) / 60, [2, 5, 8])))
        for kind in Kind.allCases where kind.rawValue < carried.count && carried[kind.rawValue] >= 0.75 {
            facts.append(Fact(family: .carrying, value: String(kind.rawValue)))
        }

        var seen = Set<Fact>()
        func add(_ fact: Fact) {
            if seen.insert(fact).inserted { facts.append(fact) }
        }
        var anythingBefore = false
        var anythingAfter = false
        var inside = false
        var freeFrom = day.wake
        var freeUntil = day.bedtime
        let hostKey = host.map(nameKey)
        for (index, entry) in day.entries.enumerated() {
            let ladder = prepared.ladders[index]
            if entry.start < end, entry.end > start {
                // Only an entry the task shares its time with counts as "during".
                guard hostKey == nil || hostKey == nameKey(entry.name) else { continue }
                inside = true
                for rung in ladder where rung.level != .takes { add(Fact(family: .during, entry: rung)) }
            } else if entry.end <= start {
                anythingBefore = true
                freeFrom = max(freeFrom, entry.end)
                let gap = start - entry.end
                guard gap <= Finding.near else { continue }
                if gap <= Finding.straight, let name = ladder.first, name.level == .name {
                    add(Fact(family: .after, value: "straight", entry: name))
                }
                for rung in ladder { add(Fact(family: .after, value: "near", entry: rung)) }
            } else {
                anythingAfter = true
                freeUntil = min(freeUntil, entry.start)
                let gap = entry.start - end
                guard gap <= Finding.near else { continue }
                if gap <= Finding.straight, let name = ladder.first, name.level == .name {
                    add(Fact(family: .before, value: "straight", entry: name))
                }
                for rung in ladder { add(Fact(family: .before, value: "near", entry: rung)) }
            }
        }
        if !anythingBefore { facts.append(Fact(family: .nothingBefore)) }
        if !anythingAfter { facts.append(Fact(family: .nothingAfter)) }
        if !inside {
            facts.append(Fact(family: .freeStretch, value: range(Double(freeUntil - freeFrom) / 60, [1, 2, 4])))
        }
        return facts
    }

    // MARK: A pattern

    /// One rung of a task's ladder with one fact about a time.
    nonisolated struct Pattern: Hashable, Codable, Sendable {
        var rung: Rung
        var fact: Fact
    }

    /// A pattern in use, with what it rests on.
    nonisolated struct Found: Equatable, Codable, Sendable {
        var pattern: Pattern
        /// What it adds to the mark of a time it applies to. Under nothing, such times are taken less.
        var amount: Double
        /// How much better the hidden weeks were predicted with it.
        var gain: Double
        /// The times a time like this was open for a task like this, and others were open too.
        var open: Int
        /// How many of those times it was the one chosen.
        var taken: Int
        /// How many would have been expected without the pattern.
        var expected: Double
        /// How many of the times it was open the task was then done at the time chosen, and how
        /// many of those were times like this. Nil in a record from before that was kept.
        var kept: Int? = nil
        var keptHere: Int? = nil
        /// It passed the higher bar: it may be said, asked about and shown as learned.
        var reliable = false
        /// The person said yes to it.
        var confirmed = false

        /// It may be given as a reason.
        var maySay: Bool { reliable || confirmed }
    }

    nonisolated struct Findings: Equatable, Sendable {
        /// The patterns in use, in the order they came in.
        var found: [Found] = []
        /// How many patterns had enough episodes to be looked at.
        var looked = 0
        /// The weights of the fitted general ratings: their start, unless a fit predicted hidden weeks better.
        var weights = Person.startingWeights
        /// Where a habit they were sure of has changed: for each rung, the week from which the
        /// record counts in full again.
        var turns: [Rung: Int] = [:]
        /// Patterns the person said yes to that the last weeks go against.
        var doubted: [Pattern] = []
    }

    /// Adds what the patterns in use say of one time to its mark, and notes the ones sure enough
    /// to be said that speak most for it and most against it.
    static func apply(_ patterns: [Found], rungs: Set<Rung>, facts: [Fact], to time: inout Candidate) {
        let here = Set(facts)
        var total = 0.0
        for found in patterns where rungs.contains(found.pattern.rung) && here.contains(found.pattern.fact) {
            total += found.amount
            // That some of their tasks go inside an entry does not mean any task does: only a
            // pattern about this task's own name, or a word of it, opens the inside of one.
            if found.amount > Number.epsilon, found.pattern.fact.family == .during,
               found.pattern.rung.level == .name || found.pattern.rung.level == .word {
                time.learnedInside = true
            }
            guard found.maySay else { continue }
            if found.amount > (time.learnedFor?.amount ?? Number.epsilon) { time.learnedFor = found }
            if found.amount < (time.learnedAgainst?.amount ?? -Number.epsilon) { time.learnedAgainst = found }
        }
        if abs(total) > Number.epsilon { time.shares[.learned] = Rating.learned.weight * total }
        // A caution rests only on a pattern the person said yes to.
        if time.caution == nil, let against = time.learnedAgainst, against.confirmed, against.amount <= Number.cautionAmount {
            time.caution = .learned
        }
    }

    // MARK: The record

    /// One time that was open when the person chose.
    nonisolated struct OpenTime: Equatable, Codable, Sendable {
        /// Which of the episode's days it is on.
        var day: Int
        var start: Int
        /// The planned entry it shares, when it is not a free time.
        var host: String? = nil
        /// What was carried at its start, of each kind, against the person's high.
        var carried: [Double]
        /// The same for effort as one number.
        var one: Double
        /// Hours after the earliest open time.
        var wait: Double
        /// What the general ratings gave it then, with nothing learned and at their starting weights.
        var general: Double
        /// Of that, what each of the ratings whose weight may be fitted gave.
        var parts: [Double]? = nil
        /// What was spent and not yet back at its start, of each kind, against the person's high,
        /// and the same as one number. Nil in a record kept before tiredness was counted this way.
        var spent: [Double]? = nil
        var spentOne: Double? = nil

        /// Its mark with the person's own weights for those ratings.
        func mark(with weights: [Double]) -> Double {
            guard let parts, parts.count == weights.count else { return general }
            var mark = general
            for index in parts.indices { mark += (weights[index] - 1) * parts[index] }
            return mark
        }
    }

    /// One time a task was given a time: what was chosen, what else was open, and what each day
    /// held. Nothing in it is a conclusion, so everything learned can be worked out again from it.
    nonisolated struct Episode: Equatable, Codable, Sendable {
        /// How the time came to be chosen. A habit must not feed itself: the first suggestion
        /// simply taken says least.
        nonisolated enum How: Int, Codable, Sendable {
            case byHand, otherSuggestion, firstSuggestion

            var weight: Double {
                switch self {
                case .byHand: 1
                case .otherSuggestion: 0.75
                case .firstSuggestion: 0.25
                }
            }
        }
        /// What became of the task afterwards, as far as the app can tell.
        nonisolated enum Outcome: Int, Codable, Sendable {
            /// Ticked where it was put.
            case done
            /// Moved and ticked there: the time chosen is now that one.
            case doneElsewhere
            /// Moved to a time this record does not hold, given a time again, or put back without one.
            case moved
            /// Its time passed and it was never ticked.
            case undone

            var wasKept: Bool { self == .done || self == .doneElsewhere }
        }
        var week: Int
        /// When, in seconds since the reference date. Shown, and used to find the task again.
        var at = 0.0
        var name: String
        /// The task's share of each kind, as it was read then.
        var shares: [Double]
        var length: Int
        var days: [DayShot]
        var times: [OpenTime]
        var chosen: Int
        var how = How.byHand
        /// Which of the open times were shown as suggestions, in the order shown.
        var shown: [Int] = []
        /// The task, so that what became of it can be looked up. Nil for a record from before.
        var task: String? = nil
        var outcome: Outcome? = nil

        /// How much it counts. A time chosen and then not kept says less than one that was, the
        /// more so the more this person ticks what they plan (`ticks`, from 0 to 1): in full once
        /// they tick half of it. For someone who never ticks anything, a task left unticked says nothing.
        func weight(ticks: Double) -> Double {
            switch outcome {
            case .moved, .undone: how.weight * (1 - min(1, ticks / Finding.ticksInFull) * (1 - Finding.notKept))
            case .done, .doneElsewhere, nil: how.weight
            }
        }

        var rungs: [Rung] { TaskTiming.rungs(name: name, shares: shares) }
        var start: Int { times.indices.contains(chosen) ? times[chosen].start : 0 }

        /// It can be learned from: every list is as long as it should be and every figure is a
        /// number. A record read from a damaged file may hold some that are not.
        var isSound: Bool {
            guard shares.count == Kind.allCases.count, shares.allSatisfy({ $0.isFinite && $0 >= 0 }), length > 0,
                  !days.isEmpty, times.count > 1, times.indices.contains(chosen) else { return false }
            return times.allSatisfy { time in
                days.indices.contains(time.day) && (0..<1440).contains(time.start)
                    && time.carried.count == Kind.allCases.count && time.carried.allSatisfy(\.isFinite)
                    && time.one.isFinite && time.wait.isFinite && time.general.isFinite
                    && (time.parts.map { $0.count == Rating.fitted.count && $0.allSatisfy(\.isFinite) } ?? true)
                    && (time.spent.map { $0.count == Kind.allCases.count && $0.allSatisfy(\.isFinite) } ?? true)
                    && (time.spentOne?.isFinite ?? true)
            }
        }
    }

    /// An episode as it is kept: the time the person chose among the times that were open on the
    /// days looked at, every half hour. Nil when the chosen time is not near any that was open.
    static func episode(
        from rated: [Candidate], days: [Day], chosenDaysAway: Int, chosenStart: Int, task: TaskFacts,
        shown: [Candidate], how: Episode.How, week: Int, at: Double = 0, taskID: String? = nil
    ) -> Episode? {
        let near = rated
            .filter { $0.daysAway == chosenDaysAway && abs($0.start - chosenStart) <= 30 }
            .min { (abs($0.start - chosenStart), $0.host == nil ? 0 : 1) < (abs($1.start - chosenStart), $1.host == nil ? 0 : 1) }
        guard let near else { return nil }
        func isKept(_ time: Candidate) -> Bool {
            time.isSameTime(as: near) || shown.contains { $0.isSameTime(as: time) }
        }
        var open = rated.filter { isKept($0) || $0.start % 30 == 0 }
        // Too many to keep: of the rest, as many as fit stay, spread evenly from the first.
        let must = open.filter(isKept).count
        let rest = open.count - must
        let room = max(0, Finding.timesKept - must)
        if rest > room {
            let staying = Set((0..<room).map { $0 * rest / room })
            var number = -1
            open = open.filter { time in
                if isKept(time) { return true }
                number += 1
                return staying.contains(number)
            }
        }
        let shots = days.filter { day in open.contains { $0.daysAway == day.daysAway } }.sorted { $0.daysAway < $1.daysAway }
        guard open.count > 1, let chosen = open.firstIndex(where: { $0.isSameTime(as: near) }) else { return nil }
        func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
        var times: [OpenTime] = []
        for time in open {
            guard let day = shots.firstIndex(where: { $0.daysAway == time.daysAway }) else { return nil }
            // The ratings as they are for everyone: the person's own weights are taken out again.
            let weighed = Rating.fitted.map { time.share($0) }
            let parts = time.plain ?? weighed
            let general = time.mark - time.share(.learned) - weighed.reduce(0, +) + parts.reduce(0, +)
            times.append(OpenTime(
                day: day, start: time.start, host: time.host, carried: time.carried.map(rounded), one: rounded(time.carriedOne),
                wait: rounded(time.waitHours), general: rounded(general), parts: parts.map(rounded),
                spent: time.spent.map(rounded), spentOne: rounded(time.spentOne)
            ))
        }
        return Episode(
            week: week, at: at, name: task.name, shares: task.profile.shares, length: task.length, days: shots.map(DayShot.init),
            times: times, chosen: chosen, how: how,
            shown: shown.compactMap { one in open.firstIndex { $0.isSameTime(as: one) } }, task: taskID
        )
    }

    // MARK: Finding

    /// One observation of a pattern: an episode where times like it were open beside others.
    private struct Seen {
        /// A time like it was the one chosen.
        var taken: Double
        /// The chance such a time had of being chosen, by everything already believed.
        var chance: Double
        var weight: Double
        var fold: Int
    }

    /// One amount for one pattern, pulled towards `towards`. `hidden` leaves a stretch of weeks out.
    private static func amount(for seen: [Seen], hidden: Int? = nil, pull: Double, towards: Double = 0) -> Double {
        var amount = towards
        for _ in 0..<8 {
            var slope = -pull * (amount - towards)
            var curve = pull
            let grown = exp(amount)
            for one in seen where one.fold != hidden {
                let chance = one.chance * grown / (one.chance * grown + 1 - one.chance)
                slope += one.weight * (one.taken - chance)
                curve += one.weight * chance * (1 - chance)
            }
            let step = min(1.5, max(-1.5, slope / curve))
            amount += step
            if abs(step) < 1e-6 { break }
        }
        return amount
    }

    /// How much more likely the choices in one stretch of weeks (or in all) are with the amount.
    private static func likelihood(of seen: [Seen], amount: Double, only: Int? = nil) -> Double {
        let grown = exp(amount)
        var total = 0.0
        for one in seen where only == nil || one.fold == only {
            total += one.weight * (one.taken * amount - log(one.chance * grown + 1 - one.chance))
        }
        return total
    }

    /// The gain on hidden weeks: each stretch predicted with an amount fitted on the others.
    private static func hiddenGain(_ seen: [Seen], folds: [Int], pull: Double) -> Double {
        folds.reduce(0) { $0 + likelihood(of: seen, amount: amount(for: seen, hidden: $1, pull: pull), only: $1) }
    }

    private static func chances(_ marks: [Double]) -> [Double] {
        let top = marks.max() ?? 0
        let grown = marks.map { exp($0 - top) }
        let total = grown.reduce(0, +)
        return grown.map { $0 / total }
    }

    /// The weights of the fitted general ratings that make the chosen times most likely, each
    /// pulled towards its start and kept between nothing and a limit. `hidden` leaves a stretch
    /// of weeks out, and `added` is what the patterns in use add to each time.
    private static func weights(
        for record: [Episode], weight: [Double], fold: [Int], hidden: Int? = nil, added: [[Double]]? = nil,
        from start: [Double] = Person.startingWeights
    ) -> [Double] {
        let count = Rating.fitted.count
        let none = [Double](repeating: 0, count: count)
        var weights = start
        for _ in 0..<12 {
            var slope = (0..<count).map { -Finding.weightPull * (weights[$0] - 1) }
            var curve = (0..<count).map { row in (0..<count).map { $0 == row ? Finding.weightPull : 0 } }
            for (index, episode) in record.enumerated() where fold[index] != hidden {
                let rows = episode.times.map { $0.parts?.count == count ? $0.parts ?? none : none }
                let shares = chances(episode.times.indices.map { episode.times[$0].mark(with: weights) + (added?[index][$0] ?? 0) })
                var mean = none
                for time in rows.indices {
                    for column in 0..<count { mean[column] += shares[time] * rows[time][column] }
                }
                for one in 0..<count {
                    slope[one] += weight[index] * (rows[episode.chosen][one] - mean[one])
                    for other in one..<count {
                        var together = 0.0
                        for time in rows.indices { together += shares[time] * rows[time][one] * rows[time][other] }
                        let value = weight[index] * (together - mean[one] * mean[other])
                        curve[one][other] += value
                        if other != one { curve[other][one] += value }
                    }
                }
            }
            var step = solve(curve, slope)
            let biggest = step.map(abs).max() ?? 0
            if biggest > 2 { step = step.map { $0 * 2 / biggest } }
            for column in 0..<count { weights[column] += step[column] }
            if biggest < 1e-5 { break }
        }
        return weights.map { min(Finding.weightLimit, max(0, $0)) }
    }

    /// How likely the time chosen in an episode was, by the general ratings at these weights.
    private static func likelihood(of episode: Episode, weights: [Double]) -> Double {
        let marks = episode.times.map { $0.mark(with: weights) }
        let top = marks.max() ?? 0
        return marks[episode.chosen] - top - log(marks.reduce(0) { $0 + exp($1 - top) })
    }

    /// Looks for patterns in the record as it stood at the end of `week`.
    ///
    /// First the weights of the general ratings: they are fitted, and the fit is used only if
    /// weeks it was not made on are predicted better with it than with the starting weights.
    ///
    /// Every rung of each episode's task, with every fact that some of its open times had and
    /// others had not, is a pattern to look at. The one that most improves the hidden weeks comes
    /// into use, the expectations are worked out again with it, and the search goes on until none
    /// improves them or the limit is reached. So a pattern earns its place only by what it adds
    /// to the general ratings and to every pattern already in use.
    ///
    /// - Parameters:
    ///   - confirmed: Patterns the person said yes to, each with the amount it had then. They are
    ///     in use whatever the record says, pulled towards that amount: their word is evidence.
    ///   - denied: Patterns the person said no to. They are pulled harder towards nothing and are never reliable.
    ///   - held: Patterns the person said not to use. They are not looked at.
    static func findPatterns(
        in episodes: [Episode], through week: Int,
        confirmed: [Pattern: Double] = [:], denied: Set<Pattern> = [], held: Set<Pattern> = [], limit: Int = Finding.limit,
        turns: [Rung: Int] = [:], stands: Set<Pattern> = [], checksRecent: Bool = true
    ) -> Findings {
        let record = episodes.filter { $0.week <= week && $0.isSound }
        guard let first = record.map(\.week).min(), let last = record.map(\.week).max() else {
            return Findings(found: confirmed.keys.sorted(by: inOrder).map {
                Found(pattern: $0, amount: confirmed[$0] ?? 0, gain: 0, open: 0, taken: 0, expected: 0, confirmed: true)
            })
        }
        // Age is counted back from the last week they gave a task a time, and the weeks are shared
        // out over the weeks they used it: time away is not evidence that a habit has gone.
        let span = max(1, last - first + 1)
        let fold = record.map { min(Finding.folds - 1, ($0.week - first) * Finding.folds / span) }
        let folds = Array(Set(fold)).sorted()
        // What came of their tasks is gone by once enough is known: the share they tick.
        let settled = record.filter { $0.outcome != nil }
        let ticks = settled.count >= Finding.outcomesNeeded
            ? Double(settled.filter { $0.outcome?.wasKept == true }.count) / Double(settled.count) : 0
        // A time chosen before a habit of theirs changed, for a task that habit was about, counts less.
        func isBeforeATurn(_ episode: Episode) -> Bool {
            !turns.isEmpty && episode.rungs.contains { (turns[$0] ?? Int.min) > episode.week }
        }
        let weight = record.map {
            pow(0.5, Double(last - $0.week) / Finding.halfLifeWeeks) * $0.weight(ticks: ticks)
                * (isBeforeATurn($0) ? Finding.beforeTurn : 1)
        }

        // The general weights, held to the same check as a pattern: hidden weeks, or nothing.
        var weights = Person.startingWeights
        var fitsWeights = false
        if record.contains(where: { $0.times.contains { $0.parts != nil } }) {
            var gain = 0.0
            for hidden in folds {
                let fitted = Self.weights(for: record, weight: weight, fold: fold, hidden: hidden)
                for (index, episode) in record.enumerated() where fold[index] == hidden {
                    gain += weight[index] * (likelihood(of: episode, weights: fitted) - likelihood(of: episode, weights: weights))
                }
            }
            if gain > 0 {
                fitsWeights = true
                weights = Self.weights(for: record, weight: weight, fold: fold)
            }
        }
        var marks = record.map { $0.times.map { $0.mark(with: weights) } }

        // Every pattern, with the episodes it was open in and which of their times it covers.
        var numbers: [Pattern: Int] = [:]
        var patterns: [Pattern] = []
        var places: [[(episode: Int, times: [Int])]] = []
        for (index, episode) in record.enumerated() {
            let prepared = episode.days.map(Prepared.init)
            var order: [Fact] = []
            var covers: [Fact: [Int]] = [:]
            for (number, time) in episode.times.enumerated() where prepared.indices.contains(time.day) {
                for fact in facts(start: time.start, length: episode.length, host: time.host, carried: time.carried, on: prepared[time.day]) {
                    if covers[fact] == nil { order.append(fact) }
                    covers[fact, default: []].append(number)
                }
            }
            let rungs = episode.rungs
            for fact in order {
                guard let times = covers[fact], times.count < episode.times.count else { continue }
                for rung in rungs {
                    let pattern = Pattern(rung: rung, fact: fact)
                    if held.contains(pattern) { continue }
                    if let number = numbers[pattern] {
                        places[number].append((index, times))
                    } else {
                        numbers[pattern] = patterns.count
                        patterns.append(pattern)
                        places.append([(index, times)])
                    }
                }
            }
        }
        let candidates = patterns.indices.filter { places[$0].count >= Finding.ownEpisodes }
        let looked = candidates.count
        let bar = log(Double(max(2, looked)))

        func seen(_ number: Int, _ shares: [[Double]]) -> [Seen] {
            places[number].compactMap { place in
                var chance = 0.0
                for time in place.times { chance += shares[place.episode][time] }
                guard chance > 1e-6, chance < 1 - 1e-6 else { return nil }
                return Seen(
                    taken: place.times.contains(record[place.episode].chosen) ? 1 : 0,
                    chance: chance, weight: weight[place.episode], fold: fold[place.episode]
                )
            }
        }
        func use(_ number: Int, amount: Double) {
            for place in places[number] {
                for time in place.times { marks[place.episode][time] += amount }
            }
        }
        func counted(_ pattern: Pattern, _ seen: [Seen], amount: Double, gain: Double) -> Found {
            var found = Found(
                pattern: pattern, amount: amount, gain: gain, open: seen.count, taken: Int(seen.reduce(0) { $0 + $1.taken }),
                expected: (seen.reduce(0) { $0 + $1.chance } * 10).rounded() / 10
            )
            // Of the tasks then done where they were put, how many were at a time like this.
            if ticks > 0, let number = numbers[pattern] {
                var kept = 0
                var here = 0
                for place in places[number] where record[place.episode].outcome?.wasKept == true {
                    kept += 1
                    if place.times.contains(record[place.episode].chosen) { here += 1 }
                }
                found.kept = kept
                found.keptHere = here
            }
            return found
        }

        var found: [Found] = []
        var taken = Set<Int>()
        // What the person said yes to is in use first.
        for pattern in confirmed.keys.sorted(by: inOrder) {
            let said = confirmed[pattern] ?? 0
            guard let number = numbers[pattern] else {
                found.append(Found(pattern: pattern, amount: said, gain: 0, open: 0, taken: 0, expected: 0, confirmed: true))
                continue
            }
            let observed = seen(number, marks.map(chances))
            let fitted = amount(for: observed, pull: Finding.pull, towards: said)
            var one = counted(pattern, observed, amount: fitted, gain: 0)
            one.confirmed = true
            found.append(one)
            taken.insert(number)
            use(number, amount: fitted)
        }

        var searched: [Int] = []
        while searched.count < limit {
            let shares = marks.map(chances)
            var best: (gain: Double, number: Int, seen: [Seen])?
            for number in candidates where !taken.contains(number) {
                let observed = seen(number, shares)
                guard observed.count >= Finding.ownEpisodes else { continue }
                var took = 0.0
                var expected = 0.0
                var spread = 0.0
                for one in observed {
                    took += one.taken * one.weight
                    expected += one.chance * one.weight
                    spread += one.chance * (1 - one.chance) * one.weight
                }
                guard spread > 0, abs(took - expected) / spread.squareRoot() >= Finding.worthALook else { continue }
                let pull = denied.contains(patterns[number]) ? Finding.pull * Finding.pullAfterNo : Finding.pull
                let gain = hiddenGain(observed, folds: folds, pull: pull)
                if patterns[number].fact.family.isAround, gain <= bar { continue }
                if gain > (best?.gain ?? -Double.infinity) { best = (gain, number, observed) }
            }
            guard let best, best.gain > 0 else { break }
            let pattern = patterns[best.number]
            let pull = denied.contains(pattern) ? Finding.pull * Finding.pullAfterNo : Finding.pull
            let fitted = amount(for: best.seen, pull: pull)
            found.append(counted(pattern, best.seen, amount: fitted, gain: (best.gain * 100).rounded() / 100))
            searched.append(found.count - 1)
            taken.insert(best.number)
            use(best.number, amount: fitted)
        }

        // The higher bar: reliable up to the first pattern that falls short of it.
        for index in searched {
            guard found[index].gain > bar else { break }
            if !denied.contains(found[index].pattern) { found[index].reliable = true }
        }

        // All the amounts fitted together, each pulled towards nothing or towards the person's word.
        let numbersInUse = found.map { numbers[$0.pattern] }
        var amounts = found.map(\.amount)
        let pulls = found.map { denied.contains($0.pattern) ? Finding.pull * Finding.pullAfterNo : Finding.pull }
        let towards = found.map { $0.confirmed ? (confirmed[$0.pattern] ?? 0) : 0 }
        var active: [[[Int]]] = record.map { Array(repeating: [], count: $0.times.count) }
        for (column, number) in numbersInUse.enumerated() {
            guard let number else { continue }
            for place in places[number] {
                for time in place.times { active[place.episode][time].append(column) }
            }
        }
        let count = amounts.count
        var base = record.map { $0.times.map { $0.mark(with: weights) } }
        func refit() {
            for _ in 0..<8 {
                var slope = (0..<count).map { -pulls[$0] * (amounts[$0] - towards[$0]) }
                var curve = (0..<count).map { row in (0..<count).map { $0 == row ? pulls[row] : 0 } }
                for (index, episode) in record.enumerated() {
                    let shares = chances(episode.times.indices.map { time in
                        active[index][time].reduce(base[index][time]) { $0 + amounts[$1] }
                    })
                    var mean = [Double](repeating: 0, count: count)
                    var together = [[Double]](repeating: [Double](repeating: 0, count: count), count: count)
                    for time in episode.times.indices {
                        let columns = active[index][time]
                        for one in columns {
                            mean[one] += shares[time]
                            for other in columns { together[one][other] += shares[time] }
                        }
                    }
                    for one in active[index][episode.chosen] { slope[one] += weight[index] }
                    for one in 0..<count where mean[one] > 0 {
                        slope[one] -= weight[index] * mean[one]
                        for other in 0..<count where mean[other] > 0 {
                            curve[one][other] += weight[index] * (together[one][other] - mean[one] * mean[other])
                        }
                    }
                }
                var step = solve(curve, slope)
                let biggest = step.map(abs).max() ?? 0
                if biggest > 2 { step = step.map { $0 * 2 / biggest } }
                for index in 0..<count { amounts[index] += step[index] }
                if biggest < 1e-5 { break }
            }
        }
        if count > 0 {
            refit()
            if fitsWeights {
                // The weights once more beside the patterns, and the patterns beside those weights.
                let added = record.indices.map { index in
                    record[index].times.indices.map { time in active[index][time].reduce(0) { $0 + amounts[$1] } }
                }
                weights = Self.weights(for: record, weight: weight, fold: fold, added: added, from: weights)
                base = record.map { $0.times.map { $0.mark(with: weights) } }
                refit()
            }
            for index in 0..<count where numbersInUse[index] != nil {
                found[index].amount = (amounts[index] * 1000).rounded() / 1000
            }
        }

        // A habit they were sure of, or said yes to, that the last weeks go against has changed.
        // The times chosen before that, for the tasks it was about, then count for less, and the
        // record is looked at once more: so the new habit is not held back by the old one.
        if checksRecent, last - first + 1 > Finding.recentWeeks {
            let from = last - Finding.recentWeeks + 1
            var turnsNow = turns
            var doubted: [Pattern] = []
            for (column, number) in numbersInUse.enumerated() where found[column].maySay && !stands.contains(found[column].pattern) {
                guard let number else { continue }
                var observed: [Seen] = []
                for place in places[number] where record[place.episode].week >= from {
                    let episode = record[place.episode]
                    // The chance times like it had in that episode without the pattern.
                    var without = episode.times.indices.map { time in
                        active[place.episode][time].reduce(base[place.episode][time]) { $0 + amounts[$1] }
                    }
                    for time in place.times { without[time] -= amounts[column] }
                    let shares = chances(without)
                    let chance = place.times.reduce(0) { $0 + shares[$1] }
                    guard chance > 1e-6, chance < 1 - 1e-6 else { continue }
                    observed.append(Seen(
                        taken: place.times.contains(episode.chosen) ? 1 : 0, chance: chance,
                        weight: episode.weight(ticks: ticks), fold: 0
                    ))
                }
                guard observed.count >= Finding.recentOpen,
                      likelihood(of: observed, amount: amounts[column]) < -Finding.turned else { continue }
                let pattern = found[column].pattern
                if found[column].confirmed { doubted.append(pattern) }
                turnsNow[pattern.rung] = max(turnsNow[pattern.rung] ?? Int.min, from)
            }
            if turnsNow != turns {
                var again = findPatterns(
                    in: episodes, through: week, confirmed: confirmed.filter { !doubted.contains($0.key) },
                    denied: denied, held: held, limit: limit, turns: turnsNow, checksRecent: false
                )
                again.doubted = doubted
                return again
            }
        }
        return Findings(found: found, looked: looked, weights: weights.map { ($0 * 100).rounded() / 100 }, turns: turns)
    }

    /// A fixed order for patterns, so that the same record always gives the same answer.
    static func inOrder(_ one: Pattern, _ other: Pattern) -> Bool {
        func key(_ pattern: Pattern) -> String {
            "\(pattern.rung.level.rawValue)|\(pattern.rung.value)|\(pattern.fact.family.rawValue)|\(pattern.fact.value)|\(pattern.fact.entry?.level.rawValue ?? -1)|\(pattern.fact.entry?.value ?? "")"
        }
        return key(one) < key(other)
    }

    /// Solves a small set of linear equations.
    private static func solve(_ matrix: [[Double]], _ right: [Double]) -> [Double] {
        let count = right.count
        var rows = matrix.indices.map { matrix[$0] + [right[$0]] }
        for column in 0..<count {
            let pivot = (column..<count).max { abs(rows[$0][column]) < abs(rows[$1][column]) } ?? column
            rows.swapAt(column, pivot)
            if abs(rows[column][column]) < 1e-12 { rows[column][column] = 1e-12 }
            for row in (column + 1)..<max(column + 1, count) {
                let factor = rows[row][column] / rows[column][column]
                guard factor != 0 else { continue }
                for index in column...count { rows[row][index] -= factor * rows[column][index] }
            }
        }
        var answer = [Double](repeating: 0, count: count)
        for row in stride(from: count - 1, through: 0, by: -1) {
            var total = rows[row][count]
            for column in (row + 1)..<max(row + 1, count) { total -= rows[row][column] * answer[column] }
            answer[row] = total / rows[row][row]
        }
        return answer
    }
}
