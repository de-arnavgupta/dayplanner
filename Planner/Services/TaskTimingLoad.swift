import Foundation

/// The state at a moment, and what each rating says of a time. See TaskTiming.swift.
nonisolated extension TaskTiming {

    // MARK: Load carried

    /// What one day leaves a person with at each minute, for each kind and for effort as one
    /// number, counted two ways.
    ///
    /// What is spent, which the tiredness rating goes by: each entry that has ended took its
    /// level × its hours, and that amount fades with the time since it ended.
    ///
    /// The load carried, which patterns and the effect on what follows go by: load now = load a
    /// minute ago × a fading factor + the level of what is happening now. An hour at heavy adds
    /// about one. Rest is anything that does not draw on that kind.
    nonisolated struct DayLoad: Equatable, Sendable {
        /// `kinds[kind][minute]`, the load at the start of that minute, for minutes 0...1440.
        var kinds: [[Double]]
        /// The same load, counted by how sure the method is of each entry that built it.
        var sure: [[Double]]
        var one: [Double]
        var oneSure: [Double]
        /// Each kind's hours of effort in the whole day: level × time, with no fading.
        var totals: [Double]
        /// The same hours, counted by how sure the method is of each entry.
        var totalsSure: [Double]
        /// `spent[kind][minute]`: what entries that ended by that minute took of the kind and is
        /// not back yet, for minutes 0...1440.
        var spent: [[Double]]
        /// The same, counted by how sure the method is of each entry.
        var spentSure: [[Double]]
        var spentOne: [Double]
        var spentOneSure: [Double]

        /// The load of a kind at a minute, as a share of what was carried that is known for sure.
        func confidence(_ kind: Kind, at minute: Int) -> Double {
            let minute = min(max(0, minute), 1440)
            let load = kinds[kind.rawValue][minute]
            return load > Number.epsilon ? min(1, sure[kind.rawValue][minute] / load) : 1
        }

        func confidenceOne(at minute: Int) -> Double {
            let minute = min(max(0, minute), 1440)
            return one[minute] > Number.epsilon ? min(1, oneSure[minute] / one[minute]) : 1
        }

        /// The highest load of each kind at any minute of the day.
        var peaks: [Double] { kinds.map { $0.max() ?? 0 } }
        var peakOne: Double { one.max() ?? 0 }

        /// What is spent of a kind at a minute, as a share of it that is known for sure.
        func spentConfidence(_ kind: Kind, at minute: Int) -> Double {
            let minute = min(max(0, minute), 1440)
            let all = spent[kind.rawValue][minute]
            return all > Number.epsilon ? min(1, spentSure[kind.rawValue][minute] / all) : 1
        }

        func spentConfidenceOne(at minute: Int) -> Double {
            let minute = min(max(0, minute), 1440)
            return spentOne[minute] > Number.epsilon ? min(1, spentOneSure[minute] / spentOne[minute]) : 1
        }

        /// The most that was spent and not yet back of each kind at any minute of the day.
        var spentPeaks: [Double] { spent.map { $0.max() ?? 0 } }
        var spentPeakOne: Double { spentOne.max() ?? 0 }
    }

    /// What a minute of fading leaves of a load.
    static func fading(hours: Double) -> Double {
        exp(-1 / (max(0.1, hours) * 60))
    }

    /// The load carried after `Number.startingHighHours` of unbroken heavy effort: "a lot", for
    /// someone whose own days are not known yet.
    static func startingHigh(fadingHours: Double) -> Double {
        fadingHours * (1 - exp(-Number.startingHighHours / fadingHours))
    }

    /// The load through `day`, starting from what the day before left.
    static func dayLoad(
        _ day: Day, carriedIn: [Double] = [0, 0, 0], sureIn: [Double] = [0, 0, 0],
        spentIn: [Double] = [0, 0, 0], spentSureIn: [Double] = [0, 0, 0]
    ) -> DayLoad {
        // What each minute holds of each kind: the highest level among the entries on it.
        var level = [[Double]](repeating: [Double](repeating: 0, count: 1440), count: 3)
        var levelSure = level
        var levelOne = [Double](repeating: 0, count: 1440)
        var levelOneSure = levelOne
        // What each entry took in all, counted at the minute it ends.
        var ended = [[Double]](repeating: [Double](repeating: 0, count: 1441), count: 3)
        var endedSure = ended
        var endedOne = [Double](repeating: 0, count: 1441)
        var endedOneSure = endedOne
        for block in day.blocks {
            let lower = max(0, block.start)
            let upper = min(1440, block.end)
            guard lower < upper else { continue }
            let shares = block.profile.shares
            let top = block.profile.top
            let topSure = block.profile.topKind.map { block.profile[$0].confidence } ?? 0
            let hours = Double(upper - lower) / 60
            for kind in Kind.allCases where shares[kind.rawValue] > 0 {
                let share = shares[kind.rawValue]
                let confidence = block.profile[kind].confidence
                ended[kind.rawValue][upper] += share * hours
                endedSure[kind.rawValue][upper] += share * hours * confidence
                for minute in lower..<upper where share > level[kind.rawValue][minute] {
                    level[kind.rawValue][minute] = share
                    levelSure[kind.rawValue][minute] = share * confidence
                }
            }
            if top > 0 {
                endedOne[upper] += top * hours
                endedOneSure[upper] += top * hours * topSure
                for minute in lower..<upper where top > levelOne[minute] {
                    levelOne[minute] = top
                    levelOneSure[minute] = top * topSure
                }
            }
        }

        var kinds: [[Double]] = []
        var sure: [[Double]] = []
        var totals: [Double] = []
        var totalsSure: [Double] = []
        var spent: [[Double]] = []
        var spentSure: [[Double]] = []
        for kind in Kind.allCases {
            let index = kind.rawValue
            let factor = fading(hours: Number.fadingHours[index])
            var load = [Double](repeating: 0, count: 1441)
            var known = load
            var carried = carriedIn[index] * Number.keptOvernight[index]
            var carriedSure = sureIn[index] * Number.keptOvernight[index]
            for minute in 0..<1440 {
                load[minute] = carried
                known[minute] = carriedSure
                carried = carried * factor + level[index][minute] / 60
                carriedSure = carriedSure * factor + levelSure[index][minute] / 60
            }
            load[1440] = carried
            known[1440] = carriedSure
            kinds.append(load)
            sure.append(known)
            totals.append(level[index].reduce(0, +) / 60)
            totalsSure.append(levelSure[index].reduce(0, +) / 60)

            var left = [Double](repeating: 0, count: 1441)
            var leftSure = left
            var still = spentIn[index] * Number.keptOvernight[index]
            var stillSure = spentSureIn[index] * Number.keptOvernight[index]
            for minute in 0...1440 {
                still += ended[index][minute]
                stillSure += endedSure[index][minute]
                left[minute] = still
                leftSure[minute] = stillSure
                still *= factor
                stillSure *= factor
            }
            spent.append(left)
            spentSure.append(leftSure)
        }

        let factor = fading(hours: Number.fadingHoursOne)
        var one = [Double](repeating: 0, count: 1441)
        var oneSure = one
        var carried = 0.0
        var carriedSure = 0.0
        for minute in 0..<1440 {
            one[minute] = carried
            oneSure[minute] = carriedSure
            carried = carried * factor + levelOne[minute] / 60
            carriedSure = carriedSure * factor + levelOneSure[minute] / 60
        }
        one[1440] = carried
        oneSure[1440] = carriedSure

        var spentOne = [Double](repeating: 0, count: 1441)
        var spentOneSure = spentOne
        var still = 0.0
        var stillSure = 0.0
        for minute in 0...1440 {
            still += endedOne[minute]
            stillSure += endedOneSure[minute]
            spentOne[minute] = still
            spentOneSure[minute] = stillSure
            still *= factor
            stillSure *= factor
        }
        return DayLoad(
            kinds: kinds, sure: sure, one: one, oneSure: oneSure, totals: totals, totalsSure: totalsSure,
            spent: spent, spentSure: spentSure, spentOne: spentOne, spentOneSure: spentOneSure
        )
    }

    /// The load through each of `days`, each starting from what the day before it left when that
    /// day is among them, or is `dayBefore`.
    static func dayLoads(for days: [Day], dayBefore: Day? = nil) -> [Int: DayLoad] {
        var loads: [Int: DayLoad] = [:]
        var previous: (daysAway: Int, load: DayLoad)?
        if let dayBefore {
            previous = (dayBefore.daysAway, dayLoad(dayBefore))
        }
        for day in days.sorted(by: { $0.daysAway < $1.daysAway }) {
            var carriedIn = [0.0, 0.0, 0.0]
            var sureIn = carriedIn
            var spentIn = carriedIn
            var spentSureIn = carriedIn
            if let previous, previous.daysAway == day.daysAway - 1 {
                carriedIn = previous.load.kinds.map { $0[1440] }
                sureIn = previous.load.sure.map { $0[1440] }
                spentIn = previous.load.spent.map { $0[1440] }
                spentSureIn = previous.load.spentSure.map { $0[1440] }
            }
            let load = dayLoad(day, carriedIn: carriedIn, sureIn: sureIn, spentIn: spentIn, spentSureIn: spentSureIn)
            loads[day.daysAway] = load
            previous = (day.daysAway, load)
        }
        return loads
    }

    // MARK: Tiredness

    /// How tired the person still is for a task that draws `shares` of each kind, at a time when
    /// `spent` of each kind is not back yet (as shares of their high). Only what is above
    /// `Number.spentFloor` counts. Each kind spent counts against each kind the task draws on by
    /// `table`, the same kind most, and the parts are added up: 0 when rested, lower the more tired.
    /// `sure` is how far each part is trusted. With it the part that counts most, and how much
    /// that part is by itself.
    static func tiredness(
        shares: [Double], spent: [Double], table: [[Double]], sure: (Cell) -> Double = { _ in 1 }
    ) -> (value: Double, by: Cell?, most: Double) {
        var value = 0.0
        var most = 0.0
        var by: Cell?
        for task in Kind.allCases where shares[task.rawValue] > 0 {
            for kind in Kind.allCases {
                let over = max(0, spent[kind.rawValue] - Number.spentFloor)
                let part = shares[task.rawValue] * table[kind.rawValue][task.rawValue] * over
                guard part > 0 else { continue }
                let cell = Cell(carried: kind, task: task)
                value -= part * sure(cell)
                if part > most + Number.epsilon {
                    most = part
                    by = cell
                }
            }
        }
        return (value, by, most)
    }

    /// The same when effort is counted as one number: the task's level × what is spent above the floor.
    static func tirednessOne(top: Double, spent: Double) -> Double {
        -top * max(0, spent - Number.spentFloor)
    }

    // MARK: Strain on what follows

    /// The strain on a task drawing `shares` of each kind, started while carrying `carried` of each
    /// (as shares of the person's high): for the kind it is strained on most, its own level × the
    /// sum over what is carried of table cell × carried. With it, which carried kind counts most
    /// against which kind of the task.
    static func strain(shares: [Double], carried: [Double], table: [[Double]]) -> (strain: Double, by: Cell?) {
        var highest = 0.0
        var by: Cell?
        for task in Kind.allCases where shares[task.rawValue] > 0 {
            var against = 0.0
            var most = 0.0
            var mostKind = task
            for kind in Kind.allCases {
                let part = table[kind.rawValue][task.rawValue] * carried[kind.rawValue]
                against += part
                if part > most {
                    most = part
                    mostKind = kind
                }
            }
            let strained = shares[task.rawValue] * against
            if strained > highest + Number.epsilon {
                highest = strained
                by = Cell(carried: mostKind, task: task)
            }
        }
        return (highest, by)
    }

    /// Strain under a half counts for nothing. From a half to one the value falls evenly to −1.
    static func strainValue(_ strain: Double) -> Double {
        let over = (strain - Number.strainStarts) / (1 - Number.strainStarts)
        return -min(1, max(0, over))
    }

    // MARK: Rating the times on a day

    /// Every time on `day` that could hold `task`, each with its ratings' shares. A time is a
    /// quarter hour at which the task fits in a free stretch, or the earliest quarter hour inside
    /// a planned entry the person confirmed has room for it.
    ///
    /// - Parameter theirOwn: A time the person set themselves, to be rated with the rest even
    ///   when it is not open: inside an entry, or outside the waking day.
    static func rate(task: TaskFacts, day: Day, load: DayLoad, now: Int, person: Person, theirOwn: Int? = nil) -> [Candidate] {
        let length = max(1, task.length)
        let from = day.daysAway == 0 ? roundUp(max(now, day.wake)) : day.wake
        let to = day.bedtime > day.wake ? day.bedtime : 1440
        let blocks = day.blocks.filter { $0.end > $0.start }
        let spans = blocks.map { (start: $0.start, end: $0.end) }

        // Free times.
        let gaps = freeStretches(spans, from: from, to: to)
        let longestBefore = gaps.map { $0.end - $0.start }.max() ?? 0
        var found: [(time: Candidate, stretchStart: Int, host: Block?)] = []
        for gap in gaps {
            var start = roundUp(gap.start)
            while start + length <= gap.end {
                let time = Candidate(daysAway: day.daysAway, start: start, length: length, host: nil, freeUntil: gap.end)
                found.append((time, gap.start, nil))
                start += Number.step
            }
        }

        // Shared times: one for each planned entry with room for what this task needs.
        if let need = task.need {
            for host in blocks where need.rawValue <= host.room.rawValue && host.end - host.start >= length {
                let start = roundUp(max(host.start, from))
                if start + length <= host.end, start + length <= to {
                    let time = Candidate(daysAway: day.daysAway, start: start, length: length, host: host.title, freeUntil: host.end)
                    found.append((time, host.start, host))
                }
            }
        }

        // Times inside an entry they have put tasks inside before, where nothing else is planned.
        if !person.inside.isEmpty {
            for host in blocks where host.room == .none && person.inside.contains(nameKey(host.title)) && host.end - host.start >= length {
                let others = spans.filter { $0.start != host.start || $0.end != host.end }
                var start = roundUp(max(host.start, from))
                while start + length <= min(host.end, to) {
                    let end = start + length
                    if !others.contains(where: { $0.start < end && $0.end > start }) {
                        var time = Candidate(daysAway: day.daysAway, start: start, length: length, host: host.title, freeUntil: host.end)
                        time.byUse = true
                        found.append((time, host.start, host))
                    }
                    start += Number.step
                }
            }
        }

        // The time they set themselves, where it is not among those.
        if let theirOwn, (0..<1440).contains(theirOwn), !found.contains(where: { $0.time.start == theirOwn }) {
            let end = theirOwn + length
            let host = blocks
                .filter { $0.start < end && $0.end > theirOwn }
                .max { min($0.end, end) - max($0.start, theirOwn) < min($1.end, end) - max($1.start, theirOwn) }
            var time = Candidate(daysAway: day.daysAway, start: theirOwn, length: length, host: host?.title, freeUntil: host?.end ?? end)
            time.theirOwn = true
            found.append((time, host?.start ?? theirOwn, host))
        }

        // Nothing is offered after a deadline.
        let dueAt = task.due.map { $0.daysAway * 1440 + $0.minute }
        if let due = task.due, let dueAt, due.cannotBeLate {
            found.removeAll { day.daysAway * 1440 + $0.time.end > dueAt }
        }
        guard !found.isEmpty else { return [] }

        let shares = task.profile.shares
        let top = task.profile.top
        let topSure = task.profile.topKind.map { task.profile[$0].confidence } ?? 0
        let fadings = Number.fadingHours.map { fading(hours: $0) }
        let fadingOne = fading(hours: Number.fadingHoursOne)
        let ownEvidence = person.highIsOwn
        // For the patterns: the task's ladder, and the day as a pattern sees it.
        let rungs = person.patterns.isEmpty ? [] : Set(Self.rungs(name: task.name, shares: shares))
        let shot = Prepared(DayShot(day))

        return found.map { entry in
            var time = entry.time
            let start = min(time.start, 1440)
            let end = time.end

            // Shape.
            if entry.host != nil {
                // A shared time uses no free time.
                time.shares[.keepsLongStretch] = Rating.keepsLongStretch.weight
            } else {
                let after = freeStretches(spans + [(start: start, end: end)], from: from, to: to)
                let longestAfter = after.map { $0.end - $0.start }.max() ?? 0
                time.shares[.keepsLongStretch] = Rating.keepsLongStretch.weight
                    * (longestBefore > 0 ? Double(longestAfter) / Double(longestBefore) : 0)
                let before = start - entry.stretchStart
                let behind = time.freeUntil - end
                let leavesSliver = (before > 0 && before < Number.step) || (behind > 0 && behind < Number.step)
                time.shares[.noSliver] = leavesSliver ? -Rating.noSliver.weight : 0
            }

            // What is carried at its start, against the person's high. Patterns go by this.
            time.carried = Kind.allCases.map { load.kinds[$0.rawValue][start] / max(person.high[$0.rawValue], Number.epsilon) }
            time.carriedOne = load.one[start] / max(person.highOne, Number.epsilon)
            // What is spent and not yet back at its start, against the person's high.
            time.spent = Kind.allCases.map { load.spent[$0.rawValue][start] / max(person.spentHigh[$0.rawValue], Number.epsilon) }
            time.spentOne = load.spentOne[start] / max(person.spentHighOne, Number.epsilon)

            // Tiredness: what the task needs was spent by what ended before, and is not back yet.
            if top > 0 {
                if person.usesOneNumber {
                    let value = tirednessOne(top: top, spent: time.spentOne)
                    let evidence = min(topSure, load.spentConfidenceOne(at: start))
                    time.shares[.strain] = Rating.strain.weight * min(evidence, person.highConfidence) * value
                    if value < 0, let kind = task.profile.topKind { time.strainedBy = Cell(carried: kind, task: kind) }
                    if value <= Number.cautionValue, evidence >= Number.cautionEvidence, ownEvidence { time.caution = .strain }
                } else {
                    func evidence(_ cell: Cell) -> Double {
                        min(task.profile[cell.task].confidence, load.spentConfidence(cell.carried, at: start))
                    }
                    let rated = tiredness(shares: shares, spent: time.spent, table: person.table) {
                        min(evidence($0), person.highConfidence)
                    }
                    if rated.value < 0 {
                        time.shares[.strain] = Rating.strain.weight * rated.value
                        time.strainedBy = rated.by
                    }
                    // A caution names one entry, so it rests on the one part that counts most
                    // and not on the sum.
                    if let by = rated.by, -rated.most <= Number.cautionValue, evidence(by) >= Number.cautionEvidence, ownEvidence {
                        time.caution = .strain
                    }
                }
            }

            // Forward: placing it here adds to what is carried into the fixed entries after it.
            if top > 0 {
                var worst = 0.0
                var worstEvidence = 0.0
                for follower in blocks where follower.start >= end && follower.title != entry.host?.title {
                    let at = min(follower.start, 1440)
                    let apart = at - end
                    let theirs = follower.profile.shares
                    guard follower.profile.top > 0 else { continue }
                    let fall: Double
                    let evidence: Double
                    if person.usesOneNumber {
                        let added = top * built(over: length, fading: fadingOne) * pow(fadingOne, Double(apart)) / max(person.highOne, Number.epsilon)
                        let without = load.one[at] / max(person.highOne, Number.epsilon)
                        let scale = follower.profile.top
                        fall = strainValue(scale * (without + added)) - strainValue(scale * without)
                        evidence = min(topSure, follower.profile.topKind.map { follower.profile[$0].confidence } ?? 0)
                    } else {
                        var without = [0.0, 0.0, 0.0]
                        var with = without
                        for kind in Kind.allCases {
                            let index = kind.rawValue
                            let high = max(person.high[index], Number.epsilon)
                            without[index] = load.kinds[index][at] / high
                            with[index] = without[index]
                                + shares[index] * built(over: length, fading: fadings[index]) * pow(fadings[index], Double(apart)) / high
                        }
                        let after = strain(shares: theirs, carried: with, table: person.table)
                        let before = strain(shares: theirs, carried: without, table: person.table)
                        fall = strainValue(after.strain) - strainValue(before.strain)
                        let strainedKind = after.by?.task ?? follower.profile.topKind ?? .body
                        let carriedKind = after.by?.carried ?? task.profile.topKind ?? .body
                        evidence = min(task.profile[carriedKind].confidence, follower.profile[strainedKind].confidence)
                    }
                    if fall < worst - Number.epsilon {
                        worst = fall
                        worstEvidence = evidence
                        time.strains = follower.title
                    }
                }
                if worst < 0 {
                    time.shares[.forward] = Rating.forward.weight * min(worstEvidence, person.highConfidence) * worst
                    if time.caution == nil, worst <= Number.cautionValue, worstEvidence >= Number.cautionEvidence, ownEvidence {
                        time.caution = .forward
                    }
                }
            }

            // The day as a whole, by the person's own spread of days.
            if let heavy = person.heavyDay {
                var worst = 0.0
                var worstSure = 0.0
                for kind in Kind.allCases where shares[kind.rawValue] > 0 {
                    let index = kind.rawValue
                    // Inside a host, only what the task adds over the host counts.
                    let hosted = entry.host?.profile.shares[index] ?? 0
                    let added = max(0, shares[index] - hosted) * Double(length) / 60
                    guard added > 0 else { continue }
                    let total = load.totals[index] + added
                    let span = heavy[index].to - heavy[index].from
                    let over = span > Number.epsilon ? (total - heavy[index].from) / span : (total > heavy[index].to ? 1 : 0)
                    // A small task counts for less: fully from half an hour of heavy effort.
                    let value = -min(1, max(0, over)) * min(1, added / 0.5)
                    if value < worst - Number.epsilon {
                        worst = value
                        // As sure as the task's own level, and as what is already on the day.
                        let onTheDay = load.totals[index] > Number.epsilon ? min(1, load.totalsSure[index] / load.totals[index]) : 1
                        worstSure = min(task.profile[kind].confidence, onTheDay)
                    }
                }
                if worst < 0 {
                    time.shares[.dayLoad] = Rating.dayLoad.weight * worstSure * worst
                    if time.caution == nil, worst <= Number.cautionValue, worstSure >= Number.cautionEvidence {
                        time.caution = .dayLoad
                    }
                }
            }

            // Inside a planned entry that has room for it.
            if entry.host != nil, !time.byUse, !time.theirOwn {
                time.shares[.alongside] = Rating.alongside.weight * (task.needWasRead ? Number.readNeedConfidence : 1)
            }

            // Outside the hours such a task usually needs. A time inside an entry is the person's own idea.
            if entry.host == nil, let hours = task.usualHours?.range, time.start < hours.lowerBound || end > hours.upperBound {
                time.shares[.hours] = -Rating.hours.weight
            }

            // Room before a due date.
            if let dueAt {
                let endsAt = day.daysAway * 1440 + end
                time.shares[.dueRoom] = Rating.dueRoom.weight * dueValue(endsAt: endsAt, dueAt: dueAt, room: length)
                if endsAt > dueAt { time.minutesLate = endsAt - dueAt }
            }

            // What the patterns found in the person's own record add for a time like this.
            if !person.patterns.isEmpty {
                let facts = Self.facts(
                    start: time.start, length: length, host: time.host, carried: time.carried, on: shot
                )
                apply(person.patterns, rungs: rungs, facts: facts, to: &time)
            }

            return time
        }
    }

    /// What `length` minutes at full level leave carried at their end.
    static func built(over length: Int, fading factor: Double) -> Double {
        guard factor < 1 else { return Double(length) / 60 }
        return (1 - pow(factor, Double(length))) / (1 - factor) / 60
    }

    /// The entry that took most of what a time is tired by, for the words: of those that ended
    /// before it, the one with most still not back.
    static func cause(of time: Candidate, task: TaskFacts, on day: Day, load: DayLoad, person: Person) -> Cause? {
        guard let by = time.strainedBy, time.share(.strain) < -Number.epsilon || time.caution == .strain else { return nil }
        let factor = person.usesOneNumber ? fading(hours: Number.fadingHoursOne) : fading(hours: Number.fadingHours[by.carried.rawValue])
        var most = 0.0
        var cause: Cause?
        for block in day.blocks where block.end <= time.start && block.end > block.start && block.title != time.host {
            let kind = person.usesOneNumber ? (block.profile.topKind ?? by.carried) : by.carried
            let share = person.usesOneNumber ? block.profile.top : block.profile[kind].share
            guard share > 0 else { continue }
            let stop = min(block.end, 1440)
            let minutes = stop - max(0, block.start)
            guard minutes > 0 else { continue }
            let left = share * Double(minutes) / 60 * pow(factor, Double(time.start - stop))
            if left > most + Number.epsilon {
                most = left
                cause = Cause(
                    title: block.title, minutes: block.end - block.start, endedBefore: time.start - block.end,
                    carried: kind, task: by.task, isGuessed: !block.profile[kind].source.isThePersonsWord
                )
            }
        }
        return cause
    }

    // MARK: The person's own spread of days

    /// What "a lot" is for this person, read from their own past days: for each kind the carried
    /// level four in five of their days stay under, and where a day's load gets heavy. Nil until
    /// there are enough days with something on them.
    static func spread(of history: [Day]) -> (high: [Double], highOne: Double, heavyDay: [HeavyDay], spentHigh: [Double], spentHighOne: Double)? {
        let loads = dayLoads(for: history)
        let used = history.filter { !$0.blocks.isEmpty }.compactMap { loads[$0.daysAway] }
        guard used.count >= Number.daysForOwnSpread else { return nil }
        func rank(_ values: [Double], _ share: Double) -> Double {
            let sorted = values.sorted()
            return sorted[min(sorted.count - 1, Int(share * Double(sorted.count)))]
        }
        var high: [Double] = []
        var heavy: [HeavyDay] = []
        var spentHigh: [Double] = []
        // The same rule for what is spent: never under half the stand-in.
        let spentFloor = 0.5 * Number.startingHighHours
        for kind in Kind.allCases {
            let index = kind.rawValue
            // Never under half the stand-in: a thin record must not make everything look heavy.
            let floor = 0.5 * startingHigh(fadingHours: Number.fadingHours[index])
            high.append(max(floor, rank(used.map { $0.peaks[index] }, Number.highShare)))
            let totals = used.map { $0.totals[index] }
            heavy.append(HeavyDay(from: rank(totals, Number.heavyDayFrom), to: rank(totals, Number.heavyDayTo)))
            spentHigh.append(max(spentFloor, rank(used.map { $0.spentPeaks[index] }, Number.highShare)))
        }
        let floorOne = 0.5 * startingHigh(fadingHours: Number.fadingHoursOne)
        return (
            high, max(floorOne, rank(used.map(\.peakOne), Number.highShare)), heavy,
            spentHigh, max(spentFloor, rank(used.map(\.spentPeakOne), Number.highShare))
        )
    }

    // MARK: Pieces

    /// 0 with room to spare before it is due, −½ ending exactly then, −1 a day or more after,
    /// and straight lines between. Never a pull towards sooner.
    static func dueValue(endsAt: Int, dueAt: Int, room: Int) -> Double {
        let room = max(1, room)
        if endsAt <= dueAt - room { return 0 }
        if endsAt <= dueAt { return -0.5 * Double(endsAt - (dueAt - room)) / Double(room) }
        return max(-1, -0.5 - 0.5 * Double(endsAt - dueAt) / 1440)
    }

    /// The free stretches between `from` and `to`, outside every span.
    static func freeStretches(_ spans: [(start: Int, end: Int)], from: Int, to: Int) -> [(start: Int, end: Int)] {
        var free: [(start: Int, end: Int)] = []
        var cursor = from
        let inside = spans
            .filter { $0.end > from && $0.start < to }
            .map { (start: max($0.start, from), end: min($0.end, to)) }
            .sorted { $0.start < $1.start }
        for span in inside {
            if span.start > cursor { free.append((start: cursor, end: span.start)) }
            cursor = max(cursor, span.end)
        }
        if cursor < to { free.append((start: cursor, end: to)) }
        return free
    }

    static func roundUp(_ minute: Int) -> Int {
        (minute + Number.step - 1) / Number.step * Number.step
    }
}
