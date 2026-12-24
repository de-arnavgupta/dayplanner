import Foundation

/// What a screen says about a time the timing engine offers. The engine gives keys (which rating
/// led, whether it speaks for or against, which entry built the strain); the words are here.
///
/// A reason is short and names things, not labels: "After 3 hours of Cricket", "During Train to
/// work", "You usually do this in the evening". Never a score, and never a judgement of the person.
nonisolated enum TaskTimingWords {
    typealias Answer = TaskTimingGatherer.Answer

    /// "Today, 18:00", "Tomorrow, 07:30", "Thursday, 09:00", and a date past the week.
    static func title(of time: TaskTiming.Candidate, in answer: Answer, calendar: Calendar = .current) -> String {
        "\(dayName(time.daysAway, in: answer, capitalised: true, calendar: calendar)), \(DayKeyFormatter.formatTime(minuteOfDay: time.start, calendar: calendar))"
    }

    static func label(_ label: TaskTiming.Label) -> String {
        switch label {
        case .asNow, .nextFreeTime: "Next free time"
        case .suggested: "Suggested"
        case .otherDay: "Also suggested"
        case .anotherDay: "Another day"
        }
    }

    /// Where the time sits: "Free until 13:00", "Free until Bedtime", or "During Train to work".
    static func place(of time: TaskTiming.Candidate, in answer: Answer, calendar: Calendar = .current) -> String {
        if let host = time.host {
            return "During \(host)"
        }
        if let day = answer.day(time.daysAway), time.freeUntil >= day.bedtime {
            return day.bedtime >= 1440 ? "Free until midnight" : "Free until Bedtime"
        }
        return "Free until \(DayKeyFormatter.formatTime(minuteOfDay: time.freeUntil, calendar: calendar))"
    }

    /// Whether what is said about the option speaks against it.
    static func isCaution(_ option: TaskTiming.Option) -> Bool {
        switch option.reason {
        case .caution, .late: true
        case .favours, nil: false
        }
    }

    /// What speaks for the option, or against it, in a few words. Nil when nothing is known either way.
    /// The counts behind a pattern are in Settings: here it only says what the person usually does.
    static func reason(for option: TaskTiming.Option, in answer: Answer, calendar: Calendar = .current) -> String? {
        let time = option.time
        switch option.reason {
        case nil:
            return nil
        case .late(let minutes):
            return late(minutes)
        case .caution(.learned):
            // A caution rests only on a pattern the person said yes to.
            return time.learnedAgainst.map { "You avoid this \(shortWhen($0.pattern.fact, calendar: calendar))" }
        case .favours(.learned):
            return time.learnedFor.map { usually($0, calendar: calendar) }
        case .caution(let rating):
            return against(rating, time)
        case .favours(let rating):
            return favouring(rating, time, in: answer, calendar: calendar)
        }
    }

    /// The line under the time put forward.
    static func line(for option: TaskTiming.Option, in answer: Answer, calendar: Calendar = .current) -> String {
        if let reason = reason(for: option, in: answer, calendar: calendar) { return reason }
        if option.time.host == nil, option.label == .asNow || option.label == .nextFreeTime { return "The soonest free time" }
        return place(of: option.time, in: answer, calendar: calendar)
    }

    /// The line under the same time in the list of other times, where the soonest one says so.
    static func rowLine(for option: TaskTiming.Option, in answer: Answer, calendar: Calendar = .current) -> String {
        let line = line(for: option, in: answer, calendar: calendar)
        guard option.label == .nextFreeTime, isCaution(option) else { return line }
        return "Soonest, but \(line.prefix(1).lowercased() + line.dropFirst())"
    }

    /// "You usually do this in the evening", or "often" when it is less than half the time.
    static func usually(_ found: TaskTiming.Found, calendar: Calendar = .current) -> String {
        let often = found.open > 0 && found.taken * 2 < found.open ? "often" : "usually"
        let what = found.pattern.rung.level == .name ? "do this" : "do tasks like this"
        return "You \(often) \(what) \(shortWhen(found.pattern.fact, calendar: calendar))"
    }

    /// The times a fact covers, with an hour said as one time: "around 19:00".
    static func shortWhen(_ fact: TaskTiming.Fact, calendar: Calendar = .current) -> String {
        guard fact.family == .hour, let hour = Int(fact.value) else { return when(fact, calendar: calendar) }
        return "around \(DayKeyFormatter.formatTime(minuteOfDay: hour * 60, calendar: calendar))"
    }

    // MARK: Against

    private static func against(_ rating: TaskTiming.Rating, _ time: TaskTiming.Candidate) -> String? {
        switch rating {
        case .strain:
            return time.cause.map(after) ?? "After a lot already"
        case .forward:
            return time.strains.map { "Little rest before \($0)" } ?? "Little rest before what follows"
        case .dayLoad:
            return "A heavy day already"
        case .dueRoom:
            return "Close to when it is due"
        case .sooner, .keepsLongStretch, .noSliver, .alongside, .hours, .learned:
            return nil
        }
    }

    // MARK: For

    private static func favouring(_ rating: TaskTiming.Rating, _ time: TaskTiming.Candidate, in answer: Answer, calendar: Calendar) -> String? {
        let first = answer.first
        switch rating {
        case .strain:
            // What the next free time follows is what this one leaves room after.
            return first?.cause.map { "Leaves a break after \($0.title)" } ?? "Leaves more rest first"
        case .forward:
            return first?.strains.map { "Leaves rest before \($0)" } ?? "Leaves rest before what follows"
        case .dayLoad:
            guard let first, first.daysAway != time.daysAway else { return "Keeps the day lighter" }
            let day = dayName(first.daysAway, in: answer, capitalised: true, calendar: calendar)
            // The entry that makes the day heavy says more than that it is.
            if let kind = answer.profile.topKind,
               let most = answer.day(first.daysAway)?.blocks
                   .filter({ $0.profile[kind].share > 0 && $0.end - $0.start >= 60 })
                   .max(by: { $0.profile[kind].share * Double($0.end - $0.start) < $1.profile[kind].share * Double($1.end - $1.start) }) {
                return "\(day) already has \(EnergyDay.hours(most.end - most.start)) of \(most.title)"
            }
            return "\(day) is a heavy day already"
        case .alongside:
            return time.host.map { "During \($0)" }
        case .dueRoom:
            return "Before it is due"
        case .hours:
            switch answer.facts.usualHours {
            case .shops: return "When most shops are open"
            case .office: return "During office hours"
            case .calls: return "A better hour to call"
            case nil: return nil
            }
        case .sooner, .keepsLongStretch, .noSliver, .learned:
            return nil
        }
    }

    /// "After 3 hours of Cricket", or "Straight after Cricket" for something short.
    static func after(_ cause: TaskTiming.Cause) -> String {
        if cause.minutes >= 60 {
            return "After \(EnergyDay.hours(cause.minutes)) of \(cause.title)"
        }
        return cause.endedBefore <= 30 ? "Straight after \(cause.title)" : "After \(cause.title)"
    }

    /// "20 min after it is due", "3 hours after it is due", "A day after it is due".
    static func late(_ minutes: Int) -> String {
        if minutes < 60 {
            return "\(minutes) min after it is due"
        }
        if minutes < 1440 {
            return "\(EnergyDay.hours(minutes)) after it is due"
        }
        let days = Int((Double(minutes) / 1440).rounded())
        return days <= 1 ? "A day after it is due" : "\(days) days after it is due"
    }

    // MARK: Effort

    static func name(_ kind: TaskTiming.Kind) -> String {
        switch kind {
        case .body: "Body"
        case .mind: "Mind"
        case .people: "People"
        }
    }

    static func name(ofLevel level: Int) -> String {
        switch level {
        case ..<1: "None"
        case 1: "Light"
        case 2: "Moderate"
        default: "Heavy"
        }
    }

    /// What a task is taken to take, in a few words: "Mind heavy, People light", "Nothing much",
    /// or "Not sure" when nothing is known.
    static func summary(of profile: TaskTiming.Profile) -> String {
        if profile.isAllUnknown { return "Not sure" }
        let parts = TaskTiming.Kind.allCases
            .filter { profile[$0].isKnown && profile[$0].level > 0 }
            .map { "\(name($0)) \(name(ofLevel: profile[$0].level).lowercased())" }
        return parts.isEmpty ? "Nothing much" : parts.joined(separator: ", ")
    }

    // MARK: Questions

    /// "Is Train to work a good time for calls?"
    static func rideQuestion(_ title: String) -> String {
        "Is \(title) a good time for calls?"
    }

    /// How many things were learned, for the row in Settings.
    static func learnedCount(_ learned: TaskTiming.Learned) -> String {
        switch learned.count {
        case 0: "Nothing yet"
        case 1: "1 thing"
        default: "\(learned.count) things"
        }
    }

    static func room(_ hasRoom: Bool) -> String {
        hasRoom ? "Good for calls" : "Not for calls"
    }

    static func tiredness(usesOneNumber: Bool) -> String {
        usesOneNumber ? "As one thing" : "By kind"
    }

    static func tirednessNote(usesOneNumber: Bool) -> String {
        usesOneNumber
            ? "The times you choose are explained better by how tired you are in all than by what tired you, so that is what counts for now. This is checked every week."
            : "Something physical counts most against the next physical task, thinking against thinking, and time with people against more of it. This is checked every week against the times you choose."
    }

    static func weights(_ weights: [Double]) -> String {
        weightsNote(weights) == nil ? "As at the Start" : "From Your Choices"
    }

    /// What the person's own weights say, in words. Nil while they are as they were at the start.
    static func weightsNote(_ weights: [Double]) -> String? {
        let names = [
            "getting a task done sooner", "tiredness carried into a task", "tiredness a task leaves for what follows",
            "doing a task during something else"
        ]
        var said: [String] = []
        for (name, weight) in zip(names, weights) where abs(weight - 1) >= 0.005 {
            if weight < 0.05 {
                said.append("\(name) does not count")
            } else if weight >= 1.5 {
                said.append("\(name) counts \(weight.formatted(.number.precision(.fractionLength(1)))) times as much as at the start")
            } else {
                let percent = Int((abs(weight - 1) * 100).rounded())
                said.append("\(name) counts \(percent)% \(weight < 1 ? "less" : "more") than at the start")
            }
        }
        guard !said.isEmpty else { return nil }
        return "In the times you choose, " + said.joined(separator: "; ")
            + ". This is used only while it predicts weeks it was not worked out from better than the starting weights do."
    }

    static func timesChosen(_ count: Int) -> String {
        times(count)
    }

    // MARK: Patterns

    /// The tasks a rung covers, as it reads after "You put": a name as they wrote it, "tasks with
    /// “call” in the name", "tasks like Call mum and Ring the bank", "tasks that take thought", "tasks".
    static func tasks(on rung: TaskTiming.Rung, examples: [String] = []) -> String {
        switch rung.level {
        case .name:
            return examples.first ?? rung.value.capitalizedFirst
        case .word:
            return "tasks with \u{201C}\(rung.value)\u{201D} in the name"
        case .sort:
            switch examples.count {
            case 0: return "tasks of one sort"
            case 1: return "tasks like \(examples[0])"
            default: return "tasks like \(examples[0]) and \(examples[1])"
            }
        case .takes:
            let kinds = rung.value.compactMap { $0.wholeNumberValue.flatMap(TaskTiming.Kind.init(rawValue:)) }
            if kinds.isEmpty { return "light tasks" }
            if kinds.count == 1 { return tasks(kinds[0]) }
            return "tasks heavy on " + kinds.map(part).joined(separator: " and ")
        case .any:
            return "tasks"
        }
    }

    /// The times a fact covers, as it reads after the tasks: "in the evening", "on a Friday",
    /// "straight after Cricket", "between 09:00 and 10:00".
    static func when(_ fact: TaskTiming.Fact, calendar: Calendar = .current) -> String {
        func number(_ text: String) -> Int { Int(text) ?? 0 }
        func pick(_ words: [String]) -> String { words[min(words.count - 1, max(0, number(fact.value)))] }
        func partOfDay(_ name: String) -> String {
            switch name {
            case "early": "early in the morning"
            case "morning": "in the morning"
            case "midday": "around midday"
            case "afternoon": "in the afternoon"
            case "evening": "in the evening"
            default: "late in the evening"
            }
        }
        func weekday(_ text: String) -> String {
            let names = calendar.weekdaySymbols
            let index = number(text) - 1
            return names.indices.contains(index) ? "on a \(names[index])" : "on one day of the week"
        }
        func kindOfDay(_ text: String) -> String { text == "free" ? "at the weekend" : "on a working day" }
        func entry(_ rung: TaskTiming.Rung?) -> String {
            guard let rung else { return "something planned" }
            switch rung.level {
            case .name: return rung.value.capitalizedFirst
            case .word: return "something with \u{201C}\(rung.value)\u{201D} in its name"
            case .takes: return TaskTiming.Kind(rawValue: number(rung.value)).map(something) ?? "something planned"
            case .sort, .any: return "something planned"
            }
        }
        switch fact.family {
        case .hour:
            let hour = number(fact.value)
            return "between \(DayKeyFormatter.formatTime(minuteOfDay: hour * 60, calendar: calendar)) and \(DayKeyFormatter.formatTime(minuteOfDay: (hour + 1) % 24 * 60, calendar: calendar))"
        case .part:
            return partOfDay(fact.value)
        case .half:
            return fact.value == "before" ? "before noon" : "after noon"
        case .weekday:
            return weekday(fact.value)
        case .dayKind:
            return kindOfDay(fact.value)
        case .weekdayPart, .dayKindPart:
            let pieces = fact.value.split(separator: " ").map(String.init)
            guard pieces.count == 2 else { return "at one time of the week" }
            return "\(partOfDay(pieces[1])) \(fact.family == .weekdayPart ? weekday(pieces[0]) : kindOfDay(pieces[0]))"
        case .sinceWaking:
            return pick(["within an hour of Wake Up", "1 to 3 hours after Wake Up", "3 to 6 hours after Wake Up", "6 to 10 hours after Wake Up", "more than 10 hours after Wake Up"])
        case .beforeBed:
            return pick(["in the last hour before Bedtime", "1 to 3 hours before Bedtime", "more than 3 hours before Bedtime"])
        case .ahead:
            return pick(["on the day you plan them", "for the next day", "two or more days ahead"])
        case .booked:
            return "on a day with " + pick(["under 2 hours", "2 to 5 hours", "5 to 8 hours", "over 8 hours"]) + " planned"
        case .carrying:
            return TaskTiming.Kind(rawValue: number(fact.value)).map { "after \(aLotOf($0))" } ?? "after a lot already"
        case .after:
            return "\(fact.value == "straight" ? "straight" : "within 2 hours") after \(entry(fact.entry))"
        case .before:
            return "\(fact.value == "straight" ? "straight" : "within 2 hours") before \(entry(fact.entry))"
        case .nothingBefore:
            return "before anything else planned that day"
        case .nothingAfter:
            return "after everything else planned that day"
        case .during:
            return "during \(entry(fact.entry))"
        case .freeStretch:
            return "in a free stretch of " + pick(["under 1 hour", "1 to 2 hours", "2 to 4 hours", "over 4 hours"])
        }
    }

    /// The question put once a task is planned, in a line.
    static func question(_ question: TimingQuestion, calendar: Calendar = .current) -> String {
        switch question {
        case .ride(let title):
            return rideQuestion(title)
        case .pattern(let asked):
            let rung = asked.found.pattern.rung
            let what = rung.level == .word
                ? "\u{201C}\(rung.value)\u{201D} tasks"
                : tasks(on: rung, examples: asked.example.map { [$0] } ?? [])
            let how = asked.again == true ? "Do you still plan" : asked.found.amount < 0 ? "Do you avoid planning" : "Do you usually plan"
            return "\(how) \(what) \(shortWhen(asked.found.pattern.fact, calendar: calendar))?"
        }
    }

    /// What the question rests on, or what a yes does.
    static func questionNote(_ question: TimingQuestion) -> String {
        switch question {
        case .ride:
            return "If so, calls can be suggested during it."
        case .pattern(let asked):
            if asked.again == true { return "Lately it has gone differently." }
            let found = asked.found
            guard found.open > 0 else { return "Your answer shapes the times suggested." }
            return "You chose that \(found.amount < 0 ? "only " : "")\(found.taken) of the \(times(found.open)) you could."
        }
    }

    /// "Also tasks that take thought", for the answer that moves a pattern up a rung.
    static func moreThanThat(_ rung: TaskTiming.Rung, examples: [String] = []) -> String {
        rung.level == .any ? "All Tasks" : "Also \(tasks(on: rung, examples: examples))"
    }

    /// A pattern as a heading in the list of what was learned: "Tasks with “call” in the name, in the evening".
    static func patternTitle(_ row: TaskTiming.PatternRow, calendar: Calendar = .current) -> String {
        "\(tasks(on: row.found.pattern.rung, examples: row.examples).capitalizedFirst), \(when(row.found.pattern.fact, calendar: calendar))"
    }

    /// What was counted and where the pattern stands.
    static func patternNote(_ row: TaskTiming.PatternRow) -> String {
        let found = row.found
        let count: String
        if found.open == 0 {
            count = ""
        } else if found.amount < 0 {
            count = "Chosen less than other times: \(found.taken) of the \(times(found.open)) you could. "
        } else {
            count = "Chosen more than other times: \(found.taken) of the \(times(found.open)) you could. "
        }
        switch row.standing {
        case .confirmed: return count + "You said this is right."
        case .reliable: return count + "Not confirmed."
        case .unsure: return count + "May be chance."
        case .saidNo: return "Not how you plan, you said. It is never given as a reason."
        case .notUsed: return "Not used. You said so."
        }
    }

    /// One time behind a pattern: "Put at 19:00, a time like this" or "Put at 10:30, another time".
    static func instance(_ instance: TaskTiming.Instance, calendar: Calendar = .current) -> String {
        let time = DayKeyFormatter.formatTime(minuteOfDay: instance.start, calendar: calendar)
        return instance.taken ? "Put at \(time), a time like this" : "Put at \(time), another time"
    }

    static func patternsLookedAt(_ count: Int) -> String {
        count == 1 ? "1 possible pattern" : "\(count.formatted()) possible patterns"
    }

    private static func times(_ count: Int) -> String {
        count == 1 ? "1 time" : "\(count) times"
    }

    private static func something(_ kind: TaskTiming.Kind) -> String {
        switch kind {
        case .body: "something physical"
        case .mind: "something that takes thought"
        case .people: "time with people"
        }
    }

    private static func aLotOf(_ kind: TaskTiming.Kind) -> String {
        switch kind {
        case .body: "a lot of physical effort"
        case .mind: "a lot of thinking"
        case .people: "a lot of time with people"
        }
    }

    private static func part(_ kind: TaskTiming.Kind) -> String {
        switch kind {
        case .body: "the body"
        case .mind: "the mind"
        case .people: "company"
        }
    }

    private static func tasks(_ kind: TaskTiming.Kind) -> String {
        switch kind {
        case .body: "physical tasks"
        case .mind: "tasks that take thought"
        case .people: "calls and meeting people"
        }
    }

    // MARK: Pieces

    /// "today", "tomorrow", the weekday inside the coming week, and the date past it.
    static func dayName(_ daysAway: Int, in answer: Answer, capitalised: Bool, calendar: Calendar = .current) -> String {
        switch daysAway {
        case 0: return capitalised ? "Today" : "today"
        case 1: return capitalised ? "Tomorrow" : "tomorrow"
        default:
            let date = calendar.date(byAdding: .day, value: daysAway, to: answer.today) ?? answer.today
            if daysAway < 7 {
                return date.formatted(.dateTime.weekday(.wide))
            }
            return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }
}

private extension String {
    nonisolated var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
