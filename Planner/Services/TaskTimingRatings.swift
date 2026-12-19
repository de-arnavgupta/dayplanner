import Foundation

/// The candidate times on one day and what each rating says of them. See TaskTiming.swift.
extension TaskTiming {

    /// Every time on `day` that could hold `task`, each with its ratings' shares. A time is a
    /// quarter hour at which the task fits in a free stretch, or the earliest quarter hour inside
    /// a planned task that has room for it.
    static func rate(task: TaskFacts, day: Day, now: Int, told: Told, seen: Seen) -> [Candidate] {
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

        // Shared times: one for each planned task that has room for what this one needs.
        if let need = task.need {
            for host in blocks where need.rawValue <= host.room.rawValue && host.end - host.start > length {
                let start = roundUp(max(host.start, from))
                if start + length <= host.end, start + length <= to {
                    let time = Candidate(daysAway: day.daysAway, start: start, length: length, host: host.title, freeUntil: host.end)
                    found.append((time, host.start, host))
                }
            }
        }

        // Nothing is offered after a deadline.
        let dueAt = task.due.map { $0.daysAway * 1440 + $0.minute }
        if let due = task.due, let dueAt, due.cannotBeLate {
            found.removeAll { day.daysAway * 1440 + $0.time.end > dueAt }
        }
        guard let earliest = found.map({ $0.time.start }).min() else { return [] }

        let feel = told.energyOn ? task.feel : nil
        let isTiring = feel == .tiring
        let limit = max(1, told.limitHours)
        let tiringBlocks = blocks.filter { $0.feel == .tiring }
        let tiringSpans = tiringBlocks.map { (start: $0.start, end: $0.end) }
        let tiringMinutes = tiringBlocks.reduce(0) { $0 + $1.end - $1.start }
        let runBefore = longestRun(tiringSpans)
        let levels = isTiring ? carriedLevels(blocks: blocks, wake: day.wake, until: to) : []

        return found.map { entry in
            var time = entry.time
            let start = time.start
            let end = time.end

            // Shape.
            time.shares[.sooner] = Rating.sooner.weight
                * (to > earliest ? 1 - Double(start - earliest) / Double(to - earliest) : 1)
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

            // The pace of the part of the day, by the share of the task's minutes in each part.
            if !told.pace.isEmpty {
                var value = 0.0
                for part in DayPart.allCases {
                    guard let pace = told.pace[part] else { continue }
                    let minutes = max(0, min(end, part.minutes.upperBound) - max(start, part.minutes.lowerBound))
                    value += Double(minutes) / Double(length) * paceValue(feel: feel, pace: pace)
                }
                time.shares[.partPace] = Rating.partPace.weight * value
            }

            // Tiredness, only for a task the person marked Tiring with Energy on.
            if isTiring {
                // A minute shared with a tiring task is already counted.
                let added = entry.host?.feel == .tiring ? 0 : length
                time.shares[.tiringLimit] = tiringMinutes + added > limit * 60 ? -Rating.tiringLimit.weight : 0

                let runAfter = longestRun(tiringSpans + [(start: start, end: end)])
                let makesRun = runAfter >= EnergyDay.notableStretch && runAfter > runBefore
                time.shares[.tiringRun] = makesRun ? -Rating.tiringRun.weight : 0

                let index = min(max(0, start - day.wake), levels.count - 1)
                time.carriedHours = levels.isEmpty ? 0 : levels[index]
                let half = Double(limit) / 2
                let over = min(1, max(0, (time.carriedHours - half) / half))
                time.shares[.tiredByThen] = over > 0 ? -Rating.tiredByThen.weight * over : 0
            }

            // Inside a planned task that has room for it.
            if entry.host != nil {
                time.shares[.alongside] = Rating.alongside.weight * (task.needWasRead ? Number.readNeedConfidence : 1)
            }

            // Room before a due date.
            if let dueAt {
                let endsAt = day.daysAway * 1440 + end
                time.shares[.dueRoom] = Rating.dueRoom.weight * dueValue(endsAt: endsAt, dueAt: dueAt, room: length)
                if endsAt > dueAt { time.minutesLate = endsAt - dueAt }
            }

            // Seen: the usual hour for tasks of this kind.
            if let usual = seen.usualTime, usual.count >= Number.usualTimeMinimum {
                let confidence = usual.count / (usual.count + Number.standIn)
                time.shares[.usualTime] = Rating.usualTime.weight * confidence * (usual.valueByHour[start / 60] ?? 0)
            }

            // Seen: the part of the day tasks of this feel are given. A pace that was told replaces it.
            if told.pace.isEmpty, let habit = seen.partHabit[DayPart.of(start)], habit.timesWithRoom >= Number.partHabitMinimum {
                let confidence = habit.timesWithRoom / (habit.timesWithRoom + Number.standIn)
                time.shares[.partHabit] = Rating.partHabit.weight * confidence * habit.value
            }

            return time
        }
    }

    // MARK: Pieces

    /// What a part's pace says of a task of this feel. A Restful task is neither drawn to a part
    /// nor kept out of one. With Energy off no task has a feel, and the pace counts by half.
    static func paceValue(feel: EnergyFeel?, pace: Pace) -> Double {
        let strength: Double
        switch feel {
        case .tiring: strength = 1
        case .restful: strength = 0
        case .neutral, nil: strength = 0.5
        }
        return pace == .packed ? strength : -strength
    }

    /// 0 with room to spare before it is due, −½ ending exactly then, −1 a day or more after,
    /// and straight lines between. Never a pull towards sooner.
    static func dueValue(endsAt: Int, dueAt: Int, room: Int) -> Double {
        let room = max(1, room)
        if endsAt <= dueAt - room { return 0 }
        if endsAt <= dueAt { return -0.5 * Double(endsAt - (dueAt - room)) / Double(room) }
        return max(-1, -0.5 - 0.5 * Double(endsAt - dueAt) / 1440)
    }

    /// Tiring hours still being carried at each minute from `wake`: an hour in a Tiring task adds
    /// an hour, an hour in a Restful one takes an hour away, a free hour takes half an hour away,
    /// a Neutral task changes nothing, and it never goes below zero. Entry 0 is Wake Up.
    static func carriedLevels(blocks: [Block], wake: Int, until: Int) -> [Double] {
        guard until > wake else { return [0] }
        // What each minute holds: 0 free, 1 neutral, 2 restful, 3 tiring. The most tiring wins.
        var holds = [UInt8](repeating: 0, count: until - wake)
        for block in blocks {
            let rank: UInt8 = block.feel == .tiring ? 3 : (block.feel == .restful ? 2 : 1)
            let lower = max(block.start, wake)
            let upper = min(block.end, until)
            guard lower < upper else { continue }
            for minute in lower..<upper {
                holds[minute - wake] = max(holds[minute - wake], rank)
            }
        }
        var levels = [0.0]
        levels.reserveCapacity(holds.count + 1)
        var level = 0.0
        for held in holds {
            switch held {
            case 3: level += 1.0 / 60
            case 2: level -= 1.0 / 60
            case 0: level -= 0.5 / 60
            default: break
            }
            level = max(0, level)
            levels.append(level)
        }
        return levels
    }

    /// Tiring hours carried on `day` at `minute`.
    static func carried(on day: Day, at minute: Int) -> Double {
        let levels = carriedLevels(blocks: day.blocks, wake: day.wake, until: max(minute, day.wake))
        return levels.last ?? 0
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

    /// The longest run of spans with no more than a quarter of an hour between them, in minutes.
    static func longestRun(_ spans: [(start: Int, end: Int)]) -> Int {
        var longest = 0
        var run: (start: Int, end: Int)?
        for span in spans.sorted(by: { $0.start < $1.start }) {
            if let current = run, span.start <= current.end + Number.runJoin {
                run = (current.start, max(current.end, span.end))
            } else {
                if let current = run { longest = max(longest, current.end - current.start) }
                run = span
            }
        }
        if let current = run { longest = max(longest, current.end - current.start) }
        return longest
    }

    static func roundUp(_ minute: Int) -> Int {
        (minute + Number.step - 1) / Number.step * Number.step
    }
}
