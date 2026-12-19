import Foundation

/// Suggested times for a task. Every time that could hold it gets a mark: the sum of small
/// ratings, each from what the person told the app, what the app has seen them do, or the shape
/// of the day. A rating with nothing behind it counts for nothing, so with nothing told and
/// nothing seen the answer is the time `FreeTime` gives now.
///
/// Plain values in, a short list out. It knows nothing of screens, the store or the clock, and
/// no screen uses it yet. The ratings themselves are in TaskTimingRatings.swift.
nonisolated enum TaskTiming {

    // MARK: Numbers

    /// Every number the method uses, in one place. All are starting values, to be tuned.
    nonisolated enum Number {
        /// The grid of candidate times, in minutes: the step `FreeTime` uses.
        static let step = 15
        /// The lead a time needs over the next free time before it is put first.
        static let margin = 0.75
        /// How close another day's best must be to the best to be shown as well.
        static let range = 1.0
        /// At or under this, counting told and seen ratings only, a time is against the grain.
        static let floor = -1.5
        /// How much must be seen before it is half believed.
        static let standIn = 8.0
        /// How many days a suggestion looks at when looking past the day the person chose.
        static let daysAhead = 7
        /// How much a shared time counts when what the task needs was only read from its title.
        static let readNeedConfidence = 0.6
        /// Tasks of a kind placed by hand before their usual time counts.
        static let usualTimeMinimum = 5.0
        /// Times a part of the day had room before a habit there counts.
        static let partHabitMinimum = 5.0
        /// Tiring tasks this close together, in minutes, are one run, as in `EnergyDay`.
        static let runJoin = 15
        /// Comparing sums of fractions.
        static let epsilon = 1e-9
    }

    // MARK: What a rating is

    nonisolated enum Source: Sendable {
        /// The geometry of the day. It settles ties and never starts a suggestion or a caution.
        case shape
        /// Settings, and the task's own fields.
        case told
        /// The person's own record.
        case seen
    }

    /// One row of the method: a factor that raises or lowers a time's mark.
    nonisolated enum Rating: String, CaseIterable, Sendable {
        case sooner, keepsLongStretch, noSliver
        case partPace, tiringLimit, tiringRun, tiredByThen, alongside, dueRoom
        case usualTime, partHabit

        var weight: Double {
            switch self {
            case .sooner: 1.0
            case .keepsLongStretch, .noSliver: 0.5
            case .partPace, .tiringLimit, .tiredByThen, .dueRoom: 2.0
            case .tiringRun, .alongside, .usualTime, .partHabit: 1.5
            }
        }

        var source: Source {
            switch self {
            case .sooner, .keepsLongStretch, .noSliver: .shape
            case .partPace, .tiringLimit, .tiringRun, .tiredByThen, .alongside, .dueRoom: .told
            case .usualTime, .partHabit: .seen
            }
        }

        /// About the whole day and not the hour. When two ratings count the same, the one about
        /// the hour is the one that is said.
        var isAboutTheDay: Bool { self == .tiringLimit }

        /// Whether it has words in favour of a time.
        var canSpeakFor: Bool {
            switch self {
            case .partPace, .tiringLimit, .tiringRun, .alongside, .dueRoom, .usualTime, .partHabit: true
            case .sooner, .keepsLongStretch, .noSliver, .tiredByThen: false
            }
        }

        /// Whether it has words against a time.
        var canSpeakAgainst: Bool {
            switch self {
            case .partPace, .tiringLimit, .tiringRun, .tiredByThen, .dueRoom, .partHabit: true
            case .sooner, .keepsLongStretch, .noSliver, .alongside, .usualTime: false
            }
        }

        /// The order ratings are asked in when one has to be said: the hour before the day.
        static let spokenOrder: [Rating] = allCases.filter { !$0.isAboutTheDay } + allCases.filter(\.isAboutTheDay)
    }

    // MARK: What goes in

    /// The parts of a day, by the clock, as the day's list has them.
    nonisolated enum DayPart: CaseIterable, Sendable {
        case morning, afternoon, evening

        var minutes: Range<Int> {
            switch self {
            case .morning: 0..<720
            case .afternoon: 720..<1020
            case .evening: 1020..<1440
            }
        }

        static func of(_ minute: Int) -> DayPart {
            minute < 720 ? .morning : (minute < 1020 ? .afternoon : .evening)
        }
    }

    /// What the person said a part of the day is for. Nothing said is no preference.
    nonisolated enum Pace: Sendable {
        case packed, relaxed
    }

    /// How much of the person a task needs.
    nonisolated enum Need: Int, Sendable {
        case voiceAndEars = 1, aLittleAttention, fullAttention
    }

    /// What a planned task has room for while it runs. Only the person can say so.
    nonisolated enum Room: Int, Sendable {
        case none = 0, callsAndListening, lightTasks, anything
    }

    /// Something planned on a day. Wake Up and Bedtime are not blocks: they are the day's ends.
    nonisolated struct Block: Equatable, Sendable {
        var title: String
        var start: Int
        var end: Int
        var feel: EnergyFeel = .neutral
        var room: Room = .none
    }

    nonisolated struct Day: Equatable, Sendable {
        /// 0 for today, 1 for tomorrow.
        var daysAway: Int
        var wake: Int
        var bedtime: Int
        var blocks: [Block]
    }

    /// When the task should be finished by. A target unless it cannot be late.
    nonisolated struct Due: Equatable, Sendable {
        var daysAway: Int
        /// The minute of that day. A due day with no time is that day's Bedtime.
        var minute: Int
        var cannotBeLate = false
    }

    nonisolated struct TaskFacts: Equatable, Sendable {
        var length: Int
        /// How the person marked it. Counted only when Energy is on.
        var feel: EnergyFeel? = nil
        var need: Need? = nil
        /// The need was read from the title and not set by the person.
        var needWasRead = false
        var due: Due? = nil
    }

    nonisolated struct Told: Equatable, Sendable {
        var energyOn = false
        var limitHours = 4
        var pace: [DayPart: Pace] = [:]
    }

    /// How tasks of this kind have been spread over the hours when placed by hand.
    nonisolated struct UsualTime: Equatable, Sendable {
        /// From +1 at the favourite hour down to −½ at an hour never used.
        var valueByHour: [Int: Double]
        var count: Double

        /// Each start counts for its own hour and half as much for the hour either side. An
        /// hour's value is its share against an even spread over the waking day.
        static func make(starts: [Int], wake: Int, bedtime: Int) -> UsualTime {
            var raw: [Int: Double] = [:]
            for start in starts {
                let hour = start / 60
                raw[hour, default: 0] += 1
                raw[hour - 1, default: 0] += 0.5
                raw[hour + 1, default: 0] += 0.5
            }
            let hours = Array((wake / 60)..<max(wake / 60 + 1, bedtime / 60))
            let total = raw.values.reduce(0, +)
            guard total > 0 else { return UsualTime(valueByHour: [:], count: 0) }
            let even = 1 / Double(hours.count)
            let top = (raw.values.max() ?? 0) / total
            guard top - even > Number.epsilon else { return UsualTime(valueByHour: [:], count: Double(starts.count)) }
            var values: [Int: Double] = [:]
            for hour in hours {
                let share = (raw[hour] ?? 0) / total
                values[hour] = min(1, max(-0.5, (share - even) / (top - even)))
            }
            return UsualTime(valueByHour: values, count: Double(starts.count))
        }
    }

    /// How often a part of the day was picked for tasks of this feel, against how often an even
    /// hand would have picked it among the parts that had room.
    nonisolated struct PartHabit: Equatable, Sendable {
        var picked: Double
        var expected: Double
        var timesWithRoom: Double

        var value: Double {
            expected > 0 ? min(1, max(-1, (picked - expected) / expected)) : 0
        }
    }

    nonisolated struct Seen: Equatable, Sendable {
        var usualTime: UsualTime? = nil
        var partHabit: [DayPart: PartHabit] = [:]
    }

    // MARK: What comes out

    /// One time that could hold the task, with each rating's share of its mark.
    nonisolated struct Candidate: Equatable, Sendable {
        let daysAway: Int
        let start: Int
        let length: Int
        /// The planned task this time is inside, when it is a shared time and not a free one.
        let host: String?
        /// Where its free stretch ends, or its host.
        let freeUntil: Int
        var shares: [Rating: Double] = [:]
        /// Tiring hours still being carried at its start. Worked out only for a tiring task.
        var carriedHours = 0.0
        /// How many minutes after it is due this time would end, when it would.
        var minutesLate: Int? = nil
        /// What the day costs for being later than the first one allowed.
        var dayPull = 0.0

        var end: Int { start + length }

        func share(_ rating: Rating) -> Double { shares[rating] ?? 0 }

        var mark: Double {
            Rating.allCases.reduce(0) { $0 + share($1) }
        }

        /// The mark counting only what was told or seen.
        var personal: Double {
            Rating.allCases.reduce(0) { $1.source == .shape ? $0 : $0 + share($1) }
        }

        var dayMark: Double { mark - dayPull }

        /// The person's own settings and habits speak against this time.
        var isAgainstTheGrain: Bool { personal <= Number.floor + Number.epsilon }

        func isSameTime(as other: Candidate) -> Bool {
            daysAway == other.daysAway && start == other.start && host == other.host
        }
    }

    nonisolated enum Label: Sendable {
        /// The next free time, shown alone, as the app does now.
        case asNow
        case suggested
        case nextFreeTime
        /// The best time on a day neither of the others is on.
        case otherDay
        /// A time past the day the person chose, because that day's best is against the grain.
        case anotherDay
    }

    /// Why a time is shown as it is. The words stay with the screens.
    nonisolated enum Reason: Equatable, Sendable {
        case favours(Rating)
        case caution(Rating)
        case late(minutes: Int)
    }

    nonisolated struct Option: Equatable, Sendable {
        let label: Label
        let time: Candidate
        let reason: Reason?
    }

    nonisolated struct Suggestion: Equatable, Sendable {
        /// Three at most. Empty when nothing fits, and the caller falls back to `FreeTime`.
        var options: [Option]
        /// How far the best is ahead of the next free time, counting told and seen ratings only.
        var lead: Double
        /// Every candidate on the allowed days, for checking.
        var rated: [Candidate]
    }

    // MARK: Suggesting

    /// The times to show for `task`.
    ///
    /// - Parameters:
    ///   - allowed: The days that may be offered, with what is planned on each.
    ///   - personChoseDay: Whether the person picked the day, or the app is picking among several.
    ///   - further: Days after the allowed ones. They are looked at only when the person chose the
    ///     day and its best time is against the grain.
    ///   - now: The minute of today. Nothing earlier is offered on the day that is today.
    static func suggest(
        task: TaskFacts,
        allowed: [Day],
        personChoseDay: Bool,
        further: [Day] = [],
        now: Int,
        told: Told = Told(),
        seen: Seen = Seen()
    ) -> Suggestion {
        let days = allowed.sorted { $0.daysAway < $1.daysAway }
        let firstDay = days.first?.daysAway ?? 0
        var rated: [Candidate] = []
        for day in days {
            let pull = Double(day.daysAway - firstDay) / Double(max(days.count, 1))
            rated += rate(task: task, day: day, now: now, told: told, seen: seen).map {
                var time = $0
                time.dayPull = pull
                return time
            }
        }
        guard let best = Self.best(of: rated, by: \.dayMark) else {
            return Suggestion(options: [], lead: 0, rated: [])
        }
        let first = rated
            .filter { $0.host == nil }
            .min { ($0.daysAway, $0.start) < ($1.daysAway, $1.start) }

        var shown: [(label: Label, time: Candidate)]
        let lead: Double
        if let first {
            lead = best.personal - first.personal
            if best.isSameTime(as: first) || lead < Number.margin - Number.epsilon {
                shown = [(.asNow, first)]
            } else {
                shown = [(.suggested, best), (.nextFreeTime, first)]
                if days.count > 1 {
                    let elsewhere = rated.filter { $0.daysAway != best.daysAway && $0.daysAway != first.daysAway }
                    if let other = Self.best(of: elsewhere, by: \.dayMark),
                       best.dayMark - other.dayMark <= Number.range + Number.epsilon {
                        shown.append((.otherDay, other))
                    }
                }
            }
        } else {
            // Nothing is free, and a planned task has room: the shared time is all there is.
            lead = best.personal
            shown = [(.suggested, best)]
        }

        if personChoseDay, shown.count < 3, let top = shown.first?.time, top.isAgainstTheGrain {
            let lastAllowed = days.last?.daysAway ?? 0
            var later: [Candidate] = []
            for day in further where day.daysAway > lastAllowed && day.daysAway < lastAllowed + Number.daysAhead {
                later += rate(task: task, day: day, now: now, told: told, seen: seen).map {
                    var time = $0
                    time.dayPull = Double(day.daysAway - firstDay) / Double(Number.daysAhead)
                    return time
                }
            }
            if let other = Self.best(of: later.filter { !$0.isAgainstTheGrain }, by: \.dayMark) {
                shown.append((.anotherDay, other))
            }
        }

        let options = shown.map { Option(label: $0.label, time: $0.time, reason: reason(for: $0.time, first: first)) }
        return Suggestion(options: options, lead: lead, rated: rated)
    }

    /// The highest by `key`. Of two that count the same, the earlier.
    private static func best(of times: [Candidate], by key: KeyPath<Candidate, Double>) -> Candidate? {
        var winner: Candidate?
        for time in times {
            guard let current = winner else {
                winner = time
                continue
            }
            let difference = time[keyPath: key] - current[keyPath: key]
            if difference > Number.epsilon {
                winner = time
            } else if abs(difference) <= Number.epsilon,
                      (time.daysAway, time.start) < (current.daysAway, current.start) {
                winner = time
            }
        }
        return winner
    }

    /// What is said about a time: that it is late, or what speaks against it, or what speaks for it.
    static func reason(for time: Candidate, first: Candidate?) -> Reason? {
        if let late = time.minutesLate {
            return .late(minutes: late)
        }
        if time.isAgainstTheGrain {
            var lowest: (rating: Rating, share: Double)?
            for rating in Rating.spokenOrder where rating.canSpeakAgainst && rating.source != .shape {
                let share = time.share(rating)
                if share < -Number.epsilon, share < (lowest?.share ?? 0) - Number.epsilon {
                    lowest = (rating, share)
                }
            }
            return lowest.map { .caution($0.rating) }
        }
        // For the next free time itself, what favours it. For any other, what puts it ahead.
        let measuredAgainst = first.flatMap { time.isSameTime(as: $0) ? nil : $0 }
        var strongest: (rating: Rating, lead: Double)?
        for rating in Rating.spokenOrder where rating.canSpeakFor && rating.source != .shape {
            let lead = time.share(rating) - (measuredAgainst?.share(rating) ?? 0)
            if lead > Number.epsilon, lead > (strongest?.lead ?? 0) + Number.epsilon {
                strongest = (rating, lead)
            }
        }
        return strongest.map { .favours($0.rating) }
    }
}
