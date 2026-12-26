import Foundation

/// What is kept of the person between one suggestion and the next. See TaskTiming.swift.
///
/// The record is the episodes: each time a task was given a time, with what else was open. Once a
/// week the patterns are found again from the whole record (TaskTimingPatterns.swift). What the
/// person said outranks what was found: a yes keeps a pattern in use, a no pulls it towards
/// nothing, and "do not use this" removes it from the search.
nonisolated extension TaskTiming {

    nonisolated enum PatternAnswer: String, Codable, Sendable {
        case yes, no
    }

    /// The one question the method may put about a pattern. It states what was counted and asks
    /// whether that sounds right. It never asks what the person likes.
    nonisolated struct PatternQuestion: Equatable, Codable, Sendable {
        var found: Found
        /// A task of theirs on the pattern's rung, as they wrote it.
        var example: String?
        var week: Int
        /// They said yes to it once, and the last weeks go against it: the question is whether
        /// it still holds.
        var again: Bool? = nil
    }

    /// One time a pattern was open: for the list a person can open behind anything said.
    nonisolated struct Instance: Equatable, Identifiable, Sendable {
        var id: Int
        var name: String
        var at: Double
        /// The minute of the day the task was put at.
        var start: Int
        /// It was put at a time like the pattern's.
        var taken: Bool
    }

    /// A pattern as the person may see it, and change it.
    nonisolated struct PatternRow: Equatable, Identifiable, Sendable {
        nonisolated enum Standing: Sendable {
            /// The person said yes: it may be given as a reason, and a caution may rest on it.
            case confirmed
            /// It passed the higher bar. It may be given as a reason, with its count.
            case reliable
            /// It only nudges the order of times. It may be chance.
            case unsure
            /// The person said no: never said, never asked about again, pulled towards nothing.
            case saidNo
            /// The person said not to use it.
            case notUsed
        }
        var id: String
        var found: Found
        var standing: Standing
        /// Tasks of theirs on its rung, most frequent first.
        var examples: [String]
    }

    /// Everything learned of the person, as the list in Settings shows it.
    nonisolated struct Learned: Equatable, Sendable {
        /// What the person said activities with one name take.
        nonisolated struct EffortRow: Equatable, Identifiable, Sendable {
            /// The name's key.
            var id: String
            /// The name as they wrote it.
            var title: String
            var levels: [Int]
        }
        /// What the person said of an entry as a place for calls.
        nonisolated struct RoomRow: Equatable, Identifiable, Sendable {
            var id: String
            var title: String
            var hasRoom: Bool
        }
        var efforts: [EffortRow] = []
        var rooms: [RoomRow] = []
        /// Patterns sure enough to state, and those the person answered about.
        var patterns: [PatternRow] = []
        /// Patterns that only nudge the order of times.
        var leanings: [PatternRow] = []
        /// How many patterns had enough episodes to be looked at in the last search.
        var looked = 0
        /// How much each fitted general rating counts for them, against the start.
        var weights = Person.startingWeights
        /// Tiredness is counted as one thing for them, and not by kind.
        var usesOneNumber = false
        /// How many times they gave a task are kept to learn from.
        var episodes = 0

        /// How many things the person can read and remove.
        var count: Int { efforts.count + rooms.count + patterns.count }
        var isEmpty: Bool { count == 0 && leanings.isEmpty && episodes == 0 && !usesOneNumber }
    }

    /// What one weekly look at the record found. Working it out is slow and changes nothing, so
    /// it can be done away from the screen and adopted afterwards.
    nonisolated struct Lesson: Equatable, Sendable {
        var through: Int
        var findings = Findings()
        var usesOneNumber: Bool
        var numberAheadWeeks: Int
        var kindsAheadWeeks: Int
    }

    nonisolated struct Memory: Equatable, Codable, Sendable {
        var corrections = Corrections()
        /// The record. Everything below it that was found can be worked out again from it.
        var episodes: [Episode] = []
        /// The patterns in use, in the order they came in.
        var found: [Found] = []
        var looked = 0
        /// The weights of the fitted general ratings, where a fit earned its place. Nil at their start.
        var weights: [Double]? = nil
        /// One number has predicted the choices better for four weeks running.
        var usesOneNumber = false
        var numberAheadWeeks = 0
        var kindsAheadWeeks = 0
        /// The week each reliable pattern was first found reliable, while it has stayed so.
        var since: [Pattern: Int] = [:]
        /// Patterns the person said yes to, each with the amount it had then.
        var confirmed: [Pattern: Double] = [:]
        /// Patterns the person said no to.
        var denied: Set<Pattern> = []
        /// Patterns the person said not to use.
        var held: Set<Pattern> = []
        var question: PatternQuestion? = nil
        var lastQuestionWeek: Int? = nil
        /// The week a question was left without an answer. It is not put again for a season.
        var passedOver: [Pattern: Int] = [:]
        var learnedThrough: Int? = nil
        /// Entries the person was asked about as a place for calls, by name: a `Room`, 0 for no.
        var rooms: [String: Int] = [:]
        /// Rides the person put the question about away without an answer.
        var ridesLeft: Set<String>? = nil
        /// Each of those names as it is written on the entry, for the list of what was learned.
        var roomTitles: [String: String]? = nil
        /// Tasks already asked about, by name, and how many such questions were waved away in a row.
        var askedTasks: Set<String> = []
        var wavedAway = 0
        /// Where a habit they were sure of changed: for each rung, the week from which the record
        /// counts in full again.
        var turns: [Rung: Int]? = nil
        /// Patterns they said yes to that the last weeks go against. Their word is set aside
        /// until they are asked again.
        var doubted: Set<Pattern>? = nil
        /// Patterns they said still hold, with the week they said so. They are not doubted again for a season.
        var stands: [Pattern: Int]? = nil

        nonisolated enum Limit {
            static let episodesKept = 300
            /// A pattern must stay reliable this many weeks before it is asked about.
            static let weeksReliable = 4
            /// One pattern question a fortnight at most.
            static let weeksBetweenQuestions = 2
            /// A question left unanswered is not put again for a season.
            static let weeksBeforeAskingAgain = 13
            /// One reading must be ahead this many weeks running to be the one used.
            static let weeksAhead = 4
            /// Tasks put inside a planned entry by hand this many times: times inside it are looked at.
            static let timesInside = 2
        }

        // MARK: What the person is, as the engine uses it

        /// The person as known now. `history` is their own past days, for what "a lot" is.
        func person(history: [Day] = []) -> Person {
            var person = Person()
            person.usesOneNumber = usesOneNumber
            person.patterns = found
            person.weights = weights ?? Person.startingWeights
            person.inside = usedInside
            if let spread = TaskTiming.spread(of: history) {
                person.high = spread.high
                person.highOne = spread.highOne
                person.spentHigh = spread.spentHigh
                person.spentHighOne = spread.spentHighOne
                person.heavyDay = spread.heavyDay
                person.highIsOwn = true
            }
            return person
        }

        func ridesPassedOver(_ name: String) -> Bool { ridesLeft?.contains(name) == true }

        mutating func passOverRide(named title: String) {
            ridesLeft = (ridesLeft ?? []).union([TaskTiming.nameKey(title)])
        }

        /// Where a pattern stands with the person.
        func standing(of found: Found) -> PatternRow.Standing {
            if held.contains(found.pattern) { return .notUsed }
            if denied.contains(found.pattern) { return .saidNo }
            if found.confirmed || confirmed[found.pattern] != nil { return .confirmed }
            return found.reliable ? .reliable : .unsure
        }

        /// Tasks of theirs on a rung, as they wrote them, most frequent first.
        func examples(on rung: Rung, limit: Int = 3) -> [String] {
            var counts: [String: (count: Int, title: String)] = [:]
            for episode in episodes where episode.rungs.contains(rung) {
                let key = TaskTiming.nameKey(episode.name)
                counts[key] = ((counts[key]?.count ?? 0) + 1, episode.name.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return counts.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(limit).map(\.value.title)
        }

        /// The times a pattern was open, newest first: what anything said of it rests on.
        func instances(of pattern: Pattern) -> [Instance] {
            var instances: [Instance] = []
            // Only the weeks already learned from, so the list agrees with the count beside it.
            let through = learnedThrough ?? Int.max
            for (index, episode) in episodes.enumerated().reversed() where episode.week <= through && episode.isSound && episode.rungs.contains(pattern.rung) {
                let prepared = episode.days.map(Prepared.init)
                var open = 0
                var taken = false
                for (number, time) in episode.times.enumerated() where prepared.indices.contains(time.day) {
                    let facts = TaskTiming.facts(start: time.start, length: episode.length, host: time.host, carried: time.carried, on: prepared[time.day])
                    guard facts.contains(pattern.fact) else { continue }
                    open += 1
                    if number == episode.chosen { taken = true }
                }
                guard open > 0, open < episode.times.count else { continue }
                instances.append(Instance(id: index, name: episode.name, at: episode.at, start: episode.start, taken: taken))
            }
            return instances
        }

        /// Everything learned, for the person to read and remove.
        var learned: Learned {
            func title(_ key: String, in titles: [String: String]?) -> String {
                if let title = titles?[key], !title.isEmpty { return title }
                return key.prefix(1).uppercased() + key.dropFirst()
            }
            func row(_ found: Found, _ number: Int) -> PatternRow {
                PatternRow(id: "\(number)", found: found, standing: standing(of: found), examples: examples(on: found.pattern.rung))
            }
            var learned = Learned()
            learned.efforts = corrections.byName
                .map { Learned.EffortRow(id: $0.key, title: title($0.key, in: corrections.titles), levels: $0.value) }
                .sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
            learned.rooms = rooms
                .map { Learned.RoomRow(id: $0.key, title: title($0.key, in: roomTitles), hasRoom: $0.value != Room.none.rawValue) }
                .sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
            var number = 0
            for one in found {
                number += 1
                let made = row(one, number)
                if made.standing == .unsure { learned.leanings.append(made) } else { learned.patterns.append(made) }
            }
            // What the person said no to, or said not to use, stays listed so it can be taken back.
            let inUse = Set(found.map(\.pattern))
            for pattern in (Array(denied) + Array(held)).filter({ !inUse.contains($0) }).sorted(by: TaskTiming.inOrder) {
                number += 1
                learned.patterns.append(row(Found(pattern: pattern, amount: 0, gain: 0, open: 0, taken: 0, expected: 0), number))
            }
            learned.looked = looked
            learned.weights = weights ?? Person.startingWeights
            learned.usesOneNumber = usesOneNumber
            learned.episodes = episodes.count
            return learned
        }

        // MARK: Events

        /// Planned entries they have put tasks inside by hand, by name: at least twice, and not
        /// ones they were asked about. Times inside those are looked at from then on.
        var usedInside: Set<String> {
            var times: [String: Int] = [:]
            for episode in episodes where episode.how == .byHand && episode.times.indices.contains(episode.chosen) {
                if let host = episode.times[episode.chosen].host { times[TaskTiming.nameKey(host), default: 0] += 1 }
            }
            return Set(times.filter { $0.value >= Limit.timesInside && rooms[$0.key] == nil }.keys)
        }

        /// What they said yes to, less what the last weeks have put in doubt.
        var trusted: [Pattern: Double] {
            guard let doubted, !doubted.isEmpty else { return confirmed }
            return confirmed.filter { !doubted.contains($0.key) }
        }

        /// The person set what an activity takes.
        mutating func correct(_ levels: [Int], for facts: ActivityFacts) {
            corrections.set(levels, for: facts)
        }

        /// The person gave a task a time.
        mutating func record(_ episode: Episode) {
            guard episode.isSound else { return }
            episodes.append(episode)
            if episodes.count > Limit.episodesKept {
                episodes.removeFirst(episodes.count - Limit.episodesKept)
            }
        }

        /// What a look at every week up to and including `week` finds. Nil when those weeks were
        /// learned from already. It changes nothing: `adopt` does.
        func lesson(through week: Int) -> Lesson? {
            guard let earliest = episodes.map(\.week).min() else { return nil }
            let from = max(earliest, (learnedThrough ?? earliest - 1) + 1)
            guard from <= week else { return nil }
            var lesson = Lesson(through: week, usesOneNumber: usesOneNumber, numberAheadWeeks: numberAheadWeeks, kindsAheadWeeks: kindsAheadWeeks)
            // Before learning from a week, the three-kind reading and the one-number reading each
            // predict its choices. The one that is ahead four weeks running is the one used.
            for current in from...week {
                let these = episodes.filter { $0.week == current && $0.isSound }
                guard !these.isEmpty else { continue }
                let kinds = TaskTiming.likelihood(of: these)
                let one = TaskTiming.likelihoodOne(of: these)
                if one > kinds + Number.epsilon {
                    lesson.numberAheadWeeks += 1
                    lesson.kindsAheadWeeks = 0
                } else if kinds > one + Number.epsilon {
                    lesson.kindsAheadWeeks += 1
                    lesson.numberAheadWeeks = 0
                }
                if lesson.numberAheadWeeks >= Limit.weeksAhead { lesson.usesOneNumber = true }
                if lesson.kindsAheadWeeks >= Limit.weeksAhead { lesson.usesOneNumber = false }
            }
            // What they said still holds is not held against the last weeks again for a season.
            let standing = Set((stands ?? [:]).filter { week - $0.value < Limit.weeksBeforeAskingAgain }.keys)
            lesson.findings = TaskTiming.findPatterns(
                in: episodes, through: week, confirmed: trusted, denied: denied, held: held, turns: turns ?? [:], stands: standing
            )
            return lesson
        }

        /// Takes up what a look at the record found. What the person said meanwhile still stands.
        mutating func adopt(_ lesson: Lesson) {
            guard (learnedThrough ?? Int.min) < lesson.through else { return }
            usesOneNumber = lesson.usesOneNumber
            numberAheadWeeks = lesson.numberAheadWeeks
            kindsAheadWeeks = lesson.kindsAheadWeeks
            looked = lesson.findings.looked
            weights = lesson.findings.weights == Person.startingWeights ? nil : lesson.findings.weights
            found = lesson.findings.found.filter { !held.contains($0.pattern) }
            if !lesson.findings.turns.isEmpty { turns = lesson.findings.turns }
            for pattern in lesson.findings.doubted where confirmed[pattern] != nil {
                doubted = (doubted ?? []).union([pattern])
            }
            let trusted = trusted
            for index in found.indices {
                if denied.contains(found[index].pattern) { found[index].reliable = false }
                found[index].confirmed = trusted[found[index].pattern] != nil
            }
            // What they said yes to while the look was under way stays in use.
            for (pattern, amount) in trusted where !found.contains(where: { $0.pattern == pattern }) {
                found.insert(Found(pattern: pattern, amount: amount, gain: 0, open: 0, taken: 0, expected: 0, confirmed: true), at: 0)
            }
            let reliable = Set(found.filter(\.reliable).map(\.pattern))
            since = since.filter { reliable.contains($0.key) }
            for pattern in reliable where since[pattern] == nil { since[pattern] = lesson.through }
            learnedThrough = lesson.through
            raiseQuestion(in: lesson.through)
        }

        /// Learns from every week up to and including `week` that has not been learned from yet.
        mutating func learn(through week: Int) {
            putClockRight(lastFinished: week)
            if let lesson = lesson(through: week) {
                adopt(lesson)
            } else if episodes.isEmpty {
                learnedThrough = max(learnedThrough ?? week, week)
            }
        }

        /// The clock was ahead for a while and has been put right: weeks were learned from that
        /// have not come yet. Without this nothing more would be learned until they do. Times
        /// recorded under the wrong date are counted as this week's, and the look starts again.
        mutating func putClockRight(lastFinished week: Int) {
            guard let done = learnedThrough, done > week else { return }
            learnedThrough = nil
            for index in episodes.indices where episodes[index].week > week + 1 { episodes[index].week = week + 1 }
            since = since.mapValues { min($0, week) }
            turns = turns?.mapValues { min($0, week) }
            stands = stands?.mapValues { min($0, week) }
            passedOver = passedOver.mapValues { min($0, week) }
            lastQuestionWeek = lastQuestionWeek.map { min($0, week) }
            if let asked = question, asked.week > week { question?.week = week }
        }

        /// The person answered the pattern question, or left it (`nil`).
        mutating func answer(_ answer: PatternAnswer?, to pattern: Pattern, week: Int) {
            if question?.found.pattern == pattern { question = nil }
            if doubted?.contains(pattern) == true {
                // The question was whether it still holds.
                switch answer {
                case .yes:
                    // Their word stands again, and the last weeks are not held against it for a season.
                    doubted?.remove(pattern)
                    stands = (stands ?? [:]).merging([pattern: week]) { _, new in new }
                    say(pattern, amount: confirmed[pattern] ?? 0)
                case .no:
                    // It was true and is not now. Nothing is held against it: what they do next decides.
                    doubted?.remove(pattern)
                    confirmed[pattern] = nil
                    if let index = found.firstIndex(where: { $0.pattern == pattern }) { found[index].confirmed = false }
                case nil:
                    passedOver[pattern] = week
                }
                return
            }
            switch answer {
            case .yes:
                // It may be given as a reason, and it stays in use at about the amount it has.
                say(pattern, amount: found.first { $0.pattern == pattern }?.amount ?? confirmed[pattern] ?? 0)
            case .no:
                // Never said and never asked about again. It is cut at once, pulled harder towards
                // nothing at the next look, and what they do next decides whether it comes back.
                confirmed[pattern] = nil
                held.remove(pattern)
                denied.insert(pattern)
                if let index = found.firstIndex(where: { $0.pattern == pattern }) {
                    found[index].confirmed = false
                    found[index].reliable = false
                    found[index].amount /= Finding.pullAfterNo
                }
            case nil:
                passedOver[pattern] = week
            }
        }

        /// "Only this one": true of the task named and not of the others on the rung. The pattern
        /// moves down to that name, with the person's word behind it.
        mutating func narrow(_ pattern: Pattern, to name: String, week: Int) {
            let key = TaskTiming.nameKey(name)
            guard !key.isEmpty, pattern.rung.level != .name else { return }
            let amount = found.first { $0.pattern == pattern }?.amount ?? 0
            answer(.no, to: pattern, week: week)
            say(Pattern(rung: Rung(level: .name, value: key), fact: pattern.fact), amount: amount)
        }

        /// The rung a pattern would move up to for "more than that": the next broader rung of the
        /// example task's ladder, and of several at one level the one most of their tasks are on.
        func wider(than pattern: Pattern, example: String?) -> Rung? {
            guard pattern.rung.level != .any else { return nil }
            let key = example.map(TaskTiming.nameKey)
            let like = episodes.last { key != nil && TaskTiming.nameKey($0.name) == key } ?? episodes.last { $0.rungs.contains(pattern.rung) }
            guard let ladder = like?.rungs else { return .any }
            let above = ladder.filter { $0.level.rawValue > pattern.rung.level.rawValue }
            guard let level = above.map(\.level.rawValue).min() else { return nil }
            func size(_ rung: Rung) -> Int { episodes.filter { $0.rungs.contains(rung) }.count }
            return above.filter { $0.level.rawValue == level }.max { size($0) < size($1) }
        }

        /// "More than that": true of the broader rung too. The pattern moves up, with the person's word behind it.
        mutating func widen(_ pattern: Pattern, example: String?, week: Int) {
            guard let rung = wider(than: pattern, example: example) else { return }
            let amount = found.first { $0.pattern == pattern }?.amount ?? 0
            if question?.found.pattern == pattern { question = nil }
            passedOver[pattern] = week
            say(Pattern(rung: rung, fact: pattern.fact), amount: amount)
        }

        /// The person's word puts a pattern in use from that moment, at the amount given.
        private mutating func say(_ pattern: Pattern, amount: Double) {
            denied.remove(pattern)
            held.remove(pattern)
            confirmed[pattern] = amount
            if let index = found.firstIndex(where: { $0.pattern == pattern }) {
                found[index].confirmed = true
            } else {
                found.insert(Found(pattern: pattern, amount: amount, gain: 0, open: 0, taken: 0, expected: 0, confirmed: true), at: 0)
            }
        }

        /// "Do not use this": it leaves use now and is not looked for again.
        mutating func doNotUse(_ pattern: Pattern) {
            held.insert(pattern)
            confirmed[pattern] = nil
            denied.remove(pattern)
            since[pattern] = nil
            found.removeAll { $0.pattern == pattern }
            if question?.found.pattern == pattern { question = nil }
        }

        /// Takes back a "do not use this", or a no. It is looked for again like any other.
        mutating func useAgain(_ pattern: Pattern) {
            held.remove(pattern)
            denied.remove(pattern)
        }

        /// The person said whether an entry with this name is a good time for calls.
        mutating func setRoom(_ hasRoom: Bool, forEntryNamed title: String) {
            let name = TaskTiming.nameKey(title)
            guard !name.isEmpty else { return }
            rooms[name] = hasRoom ? Room.callsAndListening.rawValue : Room.none.rawValue
            roomTitles = (roomTitles ?? [:]).merging([name: title.trimmingCharacters(in: .whitespacesAndNewlines)]) { $1 }
        }

        /// Forgets what was said of an entry as a place for calls. It may be asked about again.
        mutating func forgetRoom(named name: String) {
            rooms[name] = nil
            roomTitles?[name] = nil
        }

        /// Forgets what the person said activities with this name take. The name is guessed
        /// again, and may be asked about again.
        mutating func forgetEffort(named name: String) {
            corrections.remove(name: name)
            askedTasks.remove(name)
        }

        /// Forgets everything: what was said, the times chosen, and all that was found in them.
        mutating func forgetEverything() {
            self = Memory()
        }

        // MARK: Pieces

        /// A pattern that has stayed reliable long enough is asked about once, and no more than
        /// one such question is put in a fortnight.
        private mutating func raiseQuestion(in week: Int) {
            guard question == nil else { return }
            if let last = lastQuestionWeek, week - last < Limit.weeksBetweenQuestions { return }
            // First, whether something they said yes to still holds.
            let inDoubt = (doubted ?? []).filter { pattern in
                guard confirmed[pattern] != nil else { return false }
                if let passed = passedOver[pattern], week - passed < Limit.weeksBeforeAskingAgain { return false }
                return true
            }
            if let pattern = inDoubt.sorted(by: TaskTiming.inOrder).first {
                let said = Found(pattern: pattern, amount: confirmed[pattern] ?? 0, gain: 0, open: 0, taken: 0, expected: 0, confirmed: true)
                question = PatternQuestion(found: said, example: examples(on: pattern.rung, limit: 1).first, week: week, again: true)
                lastQuestionWeek = week
                return
            }
            let open = found.filter { one in
                guard one.reliable, !one.confirmed, confirmed[one.pattern] == nil, !denied.contains(one.pattern) else { return false }
                guard let first = since[one.pattern], week - first >= Limit.weeksReliable else { return false }
                if let passed = passedOver[one.pattern], week - passed < Limit.weeksBeforeAskingAgain { return false }
                return true
            }
            guard let chosen = open.max(by: { $0.gain < $1.gain }) else { return }
            question = PatternQuestion(found: chosen, example: examples(on: chosen.pattern.rung, limit: 1).first, week: week)
            lastQuestionWeek = week
        }
    }

    // MARK: Recording

    /// The week a moment falls in: whole weeks since a fixed day.
    static func week(of date: Date) -> Int {
        Int((date.timeIntervalSinceReferenceDate / (7 * 86_400)).rounded(.down))
    }

    // MARK: One number or three kinds

    /// How likely the choices are when tiredness is counted by kind: the sum over episodes of the
    /// log of the chance of the time chosen, where a time's pull is what tiredness and waiting
    /// leave of it. A record kept before tiredness was counted as it is now is read as it was then.
    static func likelihood(of episodes: [Episode]) -> Double {
        var total = 0.0
        for episode in episodes where (episode.shares.max() ?? 0) > 0 && episode.times.indices.contains(episode.chosen) {
            let pulls = episode.times.map { time in
                let value: Double
                if let spent = time.spent, spent.count == Kind.allCases.count, episode.shares.count == Kind.allCases.count {
                    value = tiredness(shares: episode.shares, spent: spent, table: Table.start).value
                } else {
                    value = strainValue(strain(shares: episode.shares, carried: time.carried, table: Table.start).strain)
                }
                return Rating.strain.weight * value - Number.waitCost * time.wait
            }
            total += episode.how.weight * logChance(of: episode.chosen, among: pulls)
        }
        return total
    }

    /// The same when tiredness is counted as one number.
    static func likelihoodOne(of episodes: [Episode]) -> Double {
        var total = 0.0
        for episode in episodes where (episode.shares.max() ?? 0) > 0 && episode.times.indices.contains(episode.chosen) {
            let top = episode.shares.max() ?? 0
            let pulls = episode.times.map { time in
                let value = time.spentOne.map { tirednessOne(top: top, spent: $0) } ?? strainValue(top * time.one)
                return Rating.strain.weight * value - Number.waitCost * time.wait
            }
            total += episode.how.weight * logChance(of: episode.chosen, among: pulls)
        }
        return total
    }

    private static func logChance(of chosen: Int, among pulls: [Double]) -> Double {
        let top = pulls.max() ?? 0
        return pulls[chosen] - top - log(pulls.reduce(0) { $0 + exp($1 - top) })
    }
}
