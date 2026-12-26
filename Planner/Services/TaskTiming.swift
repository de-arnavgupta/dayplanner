import Foundation

/// Suggested times for a task.
///
/// Six parts, one after the other. DESCRIBE guesses what an activity takes of the body, the mind
/// and company (TaskTimingEffort.swift). KNOW THE PERSON reads what "a lot" is from their own days
/// (TaskTimingLoad.swift). THE STATE AT A MOMENT is the load still carried of each kind, and
/// the strain it puts on the task (TaskTimingLoad.swift). CANDIDATES are the free times and the
/// shared ones. RATE AND CHOOSE is here. LEARN finds patterns in the times the person gives
/// tasks (TaskTimingPatterns.swift) and keeps them (TaskTimingLearning.swift).
///
/// Every time that could hold the task gets a mark: the general ratings, which are the same for
/// everyone (weight × confidence × value), plus what each pattern found in this person's own
/// record adds for the times it applies to. A rating with nothing behind it counts for nothing,
/// so with nothing known the answer is the time `FreeTime` gives now.
///
/// Plain values in, a short list out. It knows nothing of screens, the store or the clock.
nonisolated enum TaskTiming {

    // MARK: Numbers

    /// Every number the method uses, in one place. All are starting values, to be fitted.
    nonisolated enum Number {
        /// The grid of candidate times, in minutes: the step `FreeTime` uses.
        static let step = 15
        /// The lead a time needs over the next free time before it is put first.
        static let margin = 0.5
        /// How close another day's best must be to the best to be shown as well.
        static let range = 1.0
        /// How many days a suggestion looks at.
        static let daysAhead = 7
        /// Comparing sums of fractions.
        static let epsilon = 1e-9

        /// How long a load takes to fall to about a third, in hours: Body, Mind, People.
        static let fadingHours: [Double] = [6, 3, 3]
        /// The same, for the reading that treats effort as one number.
        static let fadingHoursOne = 4.0
        /// The share of the day's last load carried into the next day.
        static let keptOvernight: [Double] = [0.25, 0, 0]
        /// With no days of the person's own, "a lot" is this many hours of unbroken heavy effort.
        static let startingHighHours = 2.5
        static let startingHighConfidence = 0.3
        /// Days with something on them before the person's own spread is used.
        static let daysForOwnSpread = 10
        /// How many past days are read for the spread.
        static let historyDays = 28
        /// The carried level this share of their days stay under is their "high".
        static let highShare = 0.8
        /// A day's load starts to count against a time here in their spread, and counts fully here.
        static let heavyDayFrom = 0.75
        static let heavyDayTo = 0.95

        /// What is spent and not yet back counts against a task only above this share of the
        /// person's high.
        static let spentFloor = 0.25
        /// For what a task leaves for the entries after it: strain under this counts for nothing.
        /// At 1 it counts fully.
        static let strainStarts = 0.5
        /// A value at or under this, on strong evidence, is said as a caution.
        static let cautionValue = -0.5
        /// What counts as strong evidence: the person's own word, or a sure reading.
        static let cautionEvidence = 0.65
        /// What an hour of waiting costs. It is not fitted to the person: a pattern on how far
        /// ahead they plan does that, and has to pass the same checks as any other.
        static let waitCost = 0.03
        /// A profile under this may be asked about.
        static let askUnder = 0.5
        /// A shared time counts by this much when what the task needs was only read from its name.
        static let readNeedConfidence = 0.6
        /// A pattern the person said yes to may be said as a caution when times of its sort are
        /// taken less than half as often as others: an amount at or under minus the log of 2.
        static let cautionAmount = -0.693
        /// A pattern is given as the reason for a time only when times like it were taken at
        /// least this many times as often as chance would have had it.
        static let clearlyMore = 1.5
    }

    // MARK: Effort

    /// The three kinds of effort. What tires the legs does not tire the tongue.
    nonisolated enum Kind: Int, CaseIterable, Codable, Sendable {
        case body, mind, people
    }

    /// Where a level came from, weakest first.
    nonisolated enum EffortSource: Int, Codable, Sendable {
        case nothing, words, reader, fact, sameSort, samePerson, sameName, thisActivity

        /// The person's own word, here or on something like it.
        var isThePersonsWord: Bool { rawValue >= EffortSource.sameSort.rawValue }
    }

    /// One kind of an activity: a level from 0 (none) to 3 (heavy), and how sure the method is.
    /// Confidence 0 is unknown, which is not the same as none: it neither adds load nor counts as rest.
    nonisolated struct Effort: Equatable, Codable, Sendable {
        var level = 0
        var confidence = 0.0
        var source = EffortSource.nothing

        var isKnown: Bool { confidence > 0 }
        /// 0, ⅓, ⅔ or 1.
        var share: Double { isKnown ? Double(level) / 3 : 0 }

        static let unknown = Effort()
    }

    /// What an activity takes: one `Effort` for each kind.
    nonisolated struct Profile: Equatable, Codable, Sendable {
        var body = Effort.unknown
        var mind = Effort.unknown
        var people = Effort.unknown

        init() {}

        /// A profile the person set: all three kinds, at full confidence.
        init(levels: [Int], confidence: Double = 1, source: EffortSource = .thisActivity) {
            for kind in Kind.allCases {
                self[kind] = Effort(level: min(3, max(0, levels[kind.rawValue])), confidence: confidence, source: source)
            }
        }

        subscript(kind: Kind) -> Effort {
            get {
                switch kind {
                case .body: body
                case .mind: mind
                case .people: people
                }
            }
            set {
                switch kind {
                case .body: body = newValue
                case .mind: mind = newValue
                case .people: people = newValue
                }
            }
        }

        /// The three shares, unknown counting as 0.
        var shares: [Double] { Kind.allCases.map { self[$0].share } }
        var levels: [Int] { Kind.allCases.map { self[$0].level } }
        /// The highest share, for the reading that treats effort as one number.
        var top: Double { shares.max() ?? 0 }
        /// The kind it draws on most, and nil when it draws on none that is known.
        var topKind: Kind? {
            let best = Kind.allCases.max { self[$0].share < self[$1].share }
            return best.flatMap { self[$0].share > 0 ? $0 : nil }
        }
        /// The lowest confidence among the three.
        var leastSure: Double { Kind.allCases.map { self[$0].confidence }.min() ?? 0 }
        var isAllUnknown: Bool { Kind.allCases.allSatisfy { !self[$0].isKnown } }
    }

    // MARK: What goes in

    /// How much of the person a task needs.
    nonisolated enum Need: Int, Codable, Sendable {
        case voiceAndEars = 1, aLittleAttention, fullAttention
    }

    /// What a planned entry has room for while it runs. Counted only once the person confirmed it.
    nonisolated enum Room: Int, Codable, Sendable {
        case none = 0, callsAndListening, lightTasks, anything
    }

    /// Something planned on a day. Wake Up and Bedtime are not blocks: they are the day's ends.
    nonisolated struct Block: Equatable, Sendable {
        var title: String
        var start: Int
        var end: Int
        var profile = Profile()
        /// Room the person confirmed.
        var room: Room = .none
        /// Looks like a ride or a wait, and the person has not been asked about it yet.
        var mayHaveRoom = false
    }

    nonisolated struct Day: Equatable, Sendable {
        /// 0 for today, 1 for tomorrow, −1 for yesterday.
        var daysAway: Int
        var wake: Int
        var bedtime: Int
        var blocks: [Block]
        /// The day of the week as the calendar counts it, 1 for Sunday. 0 when not known.
        var weekday = 0
    }

    /// When the task should be finished by. A target unless it cannot be late.
    nonisolated struct Due: Equatable, Sendable {
        var daysAway: Int
        /// The minute of that day. A due day with no time is that day's Bedtime.
        var minute: Int
        var cannotBeLate = false
    }

    nonisolated struct TaskFacts: Equatable, Sendable {
        /// The name as written. Patterns are about tasks like this one, and "like" starts from the name.
        var name = ""
        var length: Int
        var profile = Profile()
        var need: Need? = nil
        /// The need was read from the name and not set by the person.
        var needWasRead = false
        var due: Due? = nil
        /// Hours a task like this usually needs, read from its name. Nil counts for nothing.
        var usualHours: UsualHours? = nil
    }

    /// Hours that suit a sort of task before anything is known of the person: a shop has to be
    /// open, an office has to answer, and people are not called at dawn. It only starts them off:
    /// what they choose themselves is learned on top of it, and can outweigh it.
    nonisolated enum UsualHours: Equatable, Sendable {
        case shops, office, calls

        /// The task should start and end inside these minutes of the day.
        var range: ClosedRange<Int> {
            switch self {
            case .shops: 600...1200
            case .office: 540...1020
            case .calls: 540...1260
            }
        }
    }

    /// The table of what follows what: `[carried kind][the kind the task draws on]`.
    nonisolated enum Table {
        /// The same kind needs rest after heavy use. Mind counts a little against Body. A small
        /// share of any load counts against everything.
        /// It is the same for everyone. What one person does differently is found as a pattern.
        static let start: [[Double]] = [[1.0, 0.1, 0.1], [0.2, 1.0, 0.1], [0.1, 0.1, 1.0]]
    }

    /// Load of one kind counting against a task that draws on a kind: what strained a time.
    nonisolated struct Cell: Hashable, Codable, Sendable {
        var carried: Kind
        var task: Kind
    }

    /// A day's load at which it starts to be heavy for this person, and at which it is as heavy as they go.
    nonisolated struct HeavyDay: Equatable, Sendable {
        var from: Double
        var to: Double
    }

    /// What is known of the person. With nothing known, the starting values.
    nonisolated struct Person: Equatable, Sendable {
        /// The table of what follows what.
        var table = Table.start
        /// The carried level that is a lot for them, for each kind, and for effort as one number.
        var high: [Double] = Number.fadingHours.map { TaskTiming.startingHigh(fadingHours: $0) }
        var highOne = TaskTiming.startingHigh(fadingHours: Number.fadingHoursOne)
        /// What is a lot for them of what is spent and not yet back, for each kind and as one
        /// number: one amount for each entry that has ended. The stand-in is the same hours of
        /// heavy effort.
        var spentHigh = [Double](repeating: Number.startingHighHours, count: 3)
        var spentHighOne = Number.startingHighHours
        /// The highs are from their own days and not the stand-in.
        var highIsOwn = false
        /// For each kind, where a day's load gets heavy in their own spread. Nil until there are days to go on.
        var heavyDay: [HeavyDay]? = nil
        /// One number has predicted their picks better than three kinds, four weeks running.
        var usesOneNumber = false
        /// The patterns found in their own record that are in use, each with what it adds.
        var patterns: [Found] = []
        /// How much each of the fitted general ratings counts for them, against the start.
        var weights = Person.startingWeights
        /// Planned entries they have put tasks inside by hand, by name. Times inside these are
        /// looked at, and one is suggested only when a pattern says tasks like this go inside it.
        var inside: Set<String> = []

        static let startingWeights = [Double](repeating: 1, count: Rating.fitted.count)

        var highConfidence: Double { highIsOwn ? 1 : Number.startingHighConfidence }
    }

    // MARK: What a rating is

    /// One row of the method: a factor that raises or lowers a time's mark.
    nonisolated enum Rating: String, CaseIterable, Sendable {
        /// The shape of the day. These settle ties and never start a suggestion or a caution.
        case sooner, keepsLongStretch, noSliver
        /// The person is still tired then for what the task needs: what earlier entries took is
        /// not back yet.
        case strain
        /// Placing it here strains something fixed that follows.
        case forward
        /// It makes the day heavy by this person's own measure.
        case dayLoad
        /// It rides along inside something with attention to spare.
        case alongside
        /// It ends with room before a date that matters.
        case dueRoom
        /// It falls outside the hours a task like this usually needs.
        case hours
        /// What the patterns found in this person's own record add for a time like this. The
        /// amounts are fitted, so its weight is 1.
        case learned

        var weight: Double {
            switch self {
            case .sooner: 1.0
            case .keepsLongStretch, .noSliver: 0.1
            case .strain, .forward: 3.0
            case .dayLoad, .dueRoom: 2.0
            case .alongside: 1.5
            case .learned, .hours: 1.0
            }
        }

        /// The general ratings whose weight may be fitted to a person's own choices: waiting,
        /// tiredness carried into the task, tiredness left for what follows, and riding along.
        /// A heavy day and room before a date stay as they are: those are not for learning away.
        static let fitted: [Rating] = [.sooner, .strain, .forward, .alongside]

        var isShape: Bool {
            switch self {
            case .sooner, .keepsLongStretch, .noSliver: true
            default: false
            }
        }

        var canSpeakFor: Bool { !isShape }
    }

    // MARK: What comes out

    /// What built the strain on a time, for the words: "After 3 hours of Cricket".
    nonisolated struct Cause: Equatable, Sendable {
        /// The entry that put most of the load there.
        var title: String
        var minutes: Int
        /// How long before the time it ended.
        var endedBefore: Int
        var carried: Kind
        var task: Kind
        /// The entry's level of that kind is a guess, so the words say what it rests on.
        var isGuessed: Bool
    }

    /// One time that could hold the task, with each rating's share of its mark.
    nonisolated struct Candidate: Equatable, Sendable {
        let daysAway: Int
        let start: Int
        let length: Int
        /// The planned entry this time is inside, when it is a shared time and not a free one.
        let host: String?
        /// It is inside an entry only because the person has put tasks inside that entry before:
        /// nobody said the entry has room. It is suggested only when a pattern in use says that
        /// tasks with this name, or a word of it, go inside an entry like that one.
        var byUse = false
        var learnedInside = false
        /// It is a time the person set themselves that was not among the open ones. It is kept
        /// for the record and never suggested.
        var theirOwn = false
        /// Where its free stretch ends, or its host.
        let freeUntil: Int
        var shares: [Rating: Double] = [:]
        /// The load carried at its start, of each kind, against the person's high. For learning.
        var carried: [Double] = [0, 0, 0]
        /// The same for effort as one number.
        var carriedOne = 0.0
        /// What is spent and not yet back at its start, of each kind, against the person's high:
        /// one amount for each entry that has ended, faded since. The tiredness rating goes by this.
        var spent: [Double] = [0, 0, 0]
        /// The same for effort as one number.
        var spentOne = 0.0
        /// Hours after the earliest time that could hold the task.
        var waitHours = 0.0
        /// Which carried kind counts most against which kind of the task, where any does.
        var strainedBy: Cell? = nil
        /// A caution may be said of this time, and what it is about.
        var caution: Rating? = nil
        /// What built the strain, worked out for the times that are shown.
        var cause: Cause? = nil
        /// The fixed entry after it that it would strain.
        var strains: String? = nil
        /// How many minutes after it is due this time would end, when it would.
        var minutesLate: Int? = nil
        /// The pattern that speaks most for this time, and the one that speaks most against it,
        /// among those sure enough to be said.
        var learnedFor: Found? = nil
        var learnedAgainst: Found? = nil
        /// What the fitted ratings gave it before the person's own weights, where those differ.
        var plain: [Double]? = nil

        var end: Int { start + length }

        func share(_ rating: Rating) -> Double { shares[rating] ?? 0 }

        var mark: Double {
            Rating.allCases.reduce(0) { $0 + share($1) }
        }

        /// The mark without the shape of the day.
        var personal: Double {
            Rating.allCases.reduce(0) { $1.isShape ? $0 : $0 + share($1) }
        }

        /// It may be shown as a suggestion.
        var maySuggest: Bool {
            !theirOwn && (!byUse || learnedInside)
        }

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
        /// A time past the day the person chose, because that day's best carries a caution.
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
        /// How far the best is ahead of the next free time, without the shape of the day.
        var lead: Double
        /// The next free time, shown or not.
        var first: Candidate?
        /// Every candidate on the allowed days, for learning and for checking.
        var rated: [Candidate]
    }

    // MARK: Suggesting

    /// The times to show for `task`.
    ///
    /// - Parameters:
    ///   - allowed: The days that may be offered, with what is planned on each.
    ///   - personChoseDay: Whether the person picked the day, or the app is picking among several.
    ///   - further: Days after the allowed ones. They are looked at only when the person chose the
    ///     day and its best time carries a caution.
    ///   - dayBefore: The day before the first allowed one, for what the body carries overnight.
    ///   - now: The minute of today. Nothing earlier is offered on the day that is today.
    static func suggest(
        task: TaskFacts,
        allowed: [Day],
        personChoseDay: Bool,
        further: [Day] = [],
        dayBefore: Day? = nil,
        now: Int,
        person: Person = Person()
    ) -> Suggestion {
        let days = allowed.sorted { $0.daysAway < $1.daysAway }
        let lastAllowed = days.last?.daysAway ?? 0
        let later = further
            .filter { $0.daysAway > lastAllowed && $0.daysAway < lastAllowed + Number.daysAhead }
            .sorted { $0.daysAway < $1.daysAway }
        let loads = dayLoads(for: days + later, dayBefore: dayBefore)

        var rated: [Candidate] = []
        for day in days {
            guard let load = loads[day.daysAway] else { continue }
            rated += rate(task: task, day: day, load: load, now: now, person: person)
        }
        setWaits(&rated)
        weigh(&rated, by: person.weights)
        relaxCautions(&rated, task: task)
        // A time inside an entry they have used before is a candidate only with something learned for it.
        guard let best = Self.best(of: rated.filter(\.maySuggest)) else {
            return Suggestion(options: [], lead: 0, first: nil, rated: rated)
        }
        var first = rated
            .filter { $0.host == nil }
            .min { ($0.daysAway, $0.start) < ($1.daysAway, $1.start) }

        var shown: [(label: Label, time: Candidate)]
        let lead: Double
        if let nextFree = first {
            lead = best.personal - nextFree.personal
            if best.isSameTime(as: nextFree) || lead < Number.margin - Number.epsilon {
                shown = [(.asNow, nextFree)]
            } else {
                shown = [(.suggested, best), (.nextFreeTime, nextFree)]
                if days.count > 1 {
                    let elsewhere = rated.filter { $0.maySuggest && $0.daysAway != best.daysAway && $0.daysAway != nextFree.daysAway }
                    if let other = Self.best(of: elsewhere), best.mark - other.mark <= Number.range + Number.epsilon {
                        shown.append((.otherDay, other))
                    }
                }
            }
        } else {
            // Nothing is free, and a planned entry has room: the shared time is all there is.
            lead = best.personal
            shown = [(.suggested, best)]
        }

        if personChoseDay, shown.count < 3, shown.first?.time.caution != nil {
            var beyond: [Candidate] = []
            for day in later {
                guard let load = loads[day.daysAway] else { continue }
                beyond += rate(task: task, day: day, load: load, now: now, person: person)
            }
            let origin = rated.map { $0.daysAway * 1440 + $0.start }.min() ?? 0
            for index in beyond.indices {
                let wait = Double(beyond[index].daysAway * 1440 + beyond[index].start - origin) / 60
                beyond[index].waitHours = wait
                beyond[index].shares[.sooner] = -Number.waitCost * wait
            }
            weigh(&beyond, by: person.weights)
            if let other = Self.best(of: beyond.filter { $0.caution == nil && $0.maySuggest }) {
                shown.append((.anotherDay, other))
            }
        }

        // What built the strain is worked out only for the times that are shown.
        let byDay = Dictionary((days + later).map { ($0.daysAway, $0) }) { one, _ in one }
        for index in shown.indices {
            let time = shown[index].time
            if let day = byDay[time.daysAway], let load = loads[time.daysAway] {
                shown[index].time.cause = cause(of: time, task: task, on: day, load: load, person: person)
            }
        }
        if let nextFree = first, let day = byDay[nextFree.daysAway], let load = loads[nextFree.daysAway] {
            first?.cause = cause(of: nextFree, task: task, on: day, load: load, person: person)
        }

        let options = shown.map { Option(label: $0.label, time: $0.time, reason: reason(for: $0.time, first: first)) }
        return Suggestion(options: options, lead: lead, first: first, rated: rated)
    }

    /// Waiting costs a little for each hour after the earliest time that could hold the task.
    static func setWaits(_ times: inout [Candidate]) {
        guard let origin = times.map({ $0.daysAway * 1440 + $0.start }).min() else { return }
        for index in times.indices {
            let wait = Double(times[index].daysAway * 1440 + times[index].start - origin) / 60
            times[index].waitHours = wait
            times[index].shares[.sooner] = -Number.waitCost * wait
        }
    }

    /// The person's own weights for the fitted general ratings. What each gave before is kept,
    /// so that the record holds the ratings as they are for everyone.
    static func weigh(_ times: inout [Candidate], by weights: [Double]) {
        guard weights.count == Rating.fitted.count, weights != Person.startingWeights else { return }
        for index in times.indices {
            times[index].plain = Rating.fitted.map { times[index].share($0) }
            for (number, rating) in Rating.fitted.enumerated() {
                if let share = times[index].shares[rating] { times[index].shares[rating] = share * weights[number] }
            }
        }
    }

    /// A deadline overrules every caution: when the task cannot be late and no time before the
    /// deadline is free of one, none is said.
    static func relaxCautions(_ times: inout [Candidate], task: TaskFacts) {
        guard task.due?.cannotBeLate == true, !times.isEmpty, times.allSatisfy({ $0.caution != nil }) else { return }
        for index in times.indices { times[index].caution = nil }
    }

    /// The highest mark. Of two that count the same, the earlier.
    static func best(of times: [Candidate]) -> Candidate? {
        var winner: Candidate?
        for time in times {
            guard let current = winner else {
                winner = time
                continue
            }
            let difference = time.mark - current.mark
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
        if let caution = time.caution {
            return .caution(caution)
        }
        // For the next free time itself, what favours it. For any other, what puts it ahead.
        let measuredAgainst = first.flatMap { time.isSameTime(as: $0) ? nil : $0 }
        var strongest: (rating: Rating, lead: Double)?
        for rating in Rating.allCases where rating.canSpeakFor {
            // Being less strained than the next free time is a reason. Not being strained,
            // measured against nothing, is not.
            if measuredAgainst == nil, rating == .strain || rating == .forward || rating == .dayLoad { continue }
            // A pattern is given as a reason only when one sure enough to be said speaks for
            // this very time, and its record is clear or the person said yes to it. That
            // something speaks against the next free time is not a reason for this one.
            if rating == .learned {
                guard let said = time.learnedFor,
                      said.confirmed || Double(said.taken) >= Number.clearlyMore * said.expected else { continue }
            }
            let lead = time.share(rating) - (measuredAgainst?.share(rating) ?? 0)
            if lead > Number.epsilon, lead > (strongest?.lead ?? 0) + Number.epsilon {
                strongest = (rating, lead)
            }
        }
        return strongest.map { .favours($0.rating) }
    }

    /// A rated time as a finished option: what built its tiredness is worked out and what is
    /// said of it is settled, exactly as for the options `suggest` returns. For a screen that
    /// lets the person look at times `suggest` did not list.
    ///
    /// - Parameters:
    ///   - time: One of the `rated` times of a suggestion.
    ///   - set: The times it was chosen among: one day's, or the week's.
    ///   - days: The days the suggestion looked at, and `dayBefore` the day before the first.
    ///   - first: The suggestion's next free time.
    /// - Returns: The option. Its label is `.nextFreeTime` for the next free time, `.suggested`
    ///   for the best of `set`, and `.otherDay` for any other.
    static func option(
        for time: Candidate, among set: [Candidate], task: TaskFacts, days: [Day], dayBefore: Day? = nil,
        first: Candidate?, person: Person
    ) -> Option {
        var time = time
        if time.strainedBy != nil, let day = days.first(where: { $0.daysAway == time.daysAway }) {
            // Only the days up to its own bear on what is carried into it.
            let through = days.filter { $0.daysAway <= time.daysAway }
            if let load = dayLoads(for: through, dayBefore: dayBefore)[time.daysAway] {
                time.cause = cause(of: time, task: task, on: day, load: load, person: person)
            }
        }
        let label: Label
        if first?.isSameTime(as: time) == true {
            label = .nextFreeTime
        } else if best(of: set.filter(\.maySuggest))?.isSameTime(as: time) == true {
            label = .suggested
        } else {
            label = .otherDay
        }
        return Option(label: label, time: time, reason: reason(for: time, first: first))
    }

    // MARK: Asking about a task

    /// Whether to ask what the task takes: its profile is unsure, and the answer would change the
    /// time put first. The caller adds what it alone knows: that suggestions are on, that this
    /// task was not asked about before, and that the last two questions were not waved away.
    static func shouldAsk(
        task: TaskFacts,
        allowed: [Day],
        personChoseDay: Bool,
        dayBefore: Day? = nil,
        now: Int,
        person: Person = Person()
    ) -> Bool {
        let unsure = Kind.allCases.filter { task.profile[$0].confidence < Number.askUnder }
        guard !unsure.isEmpty else { return false }
        func top(_ profile: Profile) -> Candidate? {
            var asked = task
            asked.profile = profile
            return suggest(
                task: asked, allowed: allowed, personChoseDay: personChoseDay, dayBefore: dayBefore,
                now: now, person: person
            ).options.first?.time
        }
        // The time put first if each unsure kind were none, and if it were heavy.
        var firsts: [Candidate?] = []
        for kind in unsure {
            for level in [0, 3] {
                var profile = task.profile
                profile[kind] = Effort(level: level, confidence: 1, source: .thisActivity)
                firsts.append(top(profile))
            }
        }
        guard let one = firsts.first else { return false }
        return firsts.contains { other in
            switch (one, other) {
            case (nil, nil): false
            case let (a?, b?): !a.isSameTime(as: b)
            default: true
            }
        }
    }
}
