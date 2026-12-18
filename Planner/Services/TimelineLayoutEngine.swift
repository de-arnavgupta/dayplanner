import CoreGraphics
import Foundation

nonisolated struct TimelineRenderBlock: Identifiable, Equatable, Sendable {
    let id: UUID
    let taskID: UUID
    let title: String
    let notes: String
    let iconName: String
    let colorToken: String
    let startMinute: Int
    let durationMinutes: Int
    let isCompleted: Bool
    let isBookendAnchor: Bool
    let isExternal: Bool
    let energyImpact: EnergyImpact
    let subtaskCount: Int
    let completedSubtaskCount: Int
    let height: CGFloat
    var isOverlapping: Bool
    /// The task above this one that it runs into, when there is one still to be done.
    var overlap: TimelineOverlap?

    init(
        id: UUID,
        taskID: UUID,
        title: String,
        notes: String,
        iconName: String,
        colorToken: String,
        startMinute: Int,
        durationMinutes: Int,
        isCompleted: Bool,
        isBookendAnchor: Bool,
        isExternal: Bool,
        energyImpact: EnergyImpact,
        subtaskCount: Int,
        completedSubtaskCount: Int,
        height: CGFloat,
        isOverlapping: Bool = false,
        overlap: TimelineOverlap? = nil
    ) {
        self.id = id
        self.taskID = taskID
        self.title = title
        self.notes = notes
        self.iconName = iconName
        self.colorToken = colorToken
        self.startMinute = startMinute
        self.durationMinutes = durationMinutes
        self.isCompleted = isCompleted
        self.isBookendAnchor = isBookendAnchor
        self.isExternal = isExternal
        self.energyImpact = energyImpact
        self.subtaskCount = subtaskCount
        self.completedSubtaskCount = completedSubtaskCount
        self.height = height
        self.isOverlapping = isOverlapping
        self.overlap = overlap
    }

    var endMinute: Int {
        min(1440, startMinute + durationMinutes)
    }

    var energyPoints: Int {
        energyImpact.points(forDurationMinutes: durationMinutes)
    }
}

/// The earlier task a task runs into, and for how long.
nonisolated struct TimelineOverlap: Equatable, Sendable {
    let taskID: UUID
    let title: String
    /// Minutes the two share, counted from the later task's start.
    let minutes: Int
    /// When the earlier task ends: where the later one could start to clear it.
    let endMinute: Int
}

nonisolated struct FreeTimeGap: Identifiable, Equatable, Sendable {
    let id: String
    let startMinute: Int
    let durationMinutes: Int
    let height: CGFloat

    var endMinute: Int {
        startMinute + durationMinutes
    }
}

nonisolated enum TimelineSlot: Identifiable, Equatable, Sendable {
    case task(TimelineRenderBlock)
    case gap(FreeTimeGap)

    var id: String {
        switch self {
        case .task(let block): "task-\(block.id.uuidString)"
        case .gap(let gap): "gap-\(gap.id)"
        }
    }

    var height: CGFloat {
        switch self {
        case .task(let block): block.height
        case .gap(let gap): gap.height
        }
    }

    /// The same slot with the height it was actually drawn at.
    func withHeight(_ height: CGFloat) -> TimelineSlot {
        switch self {
        case .task(let b):
            return .task(TimelineRenderBlock(
                id: b.id, taskID: b.taskID, title: b.title, notes: b.notes,
                iconName: b.iconName, colorToken: b.colorToken,
                startMinute: b.startMinute, durationMinutes: b.durationMinutes,
                isCompleted: b.isCompleted, isBookendAnchor: b.isBookendAnchor, isExternal: b.isExternal,
                energyImpact: b.energyImpact, subtaskCount: b.subtaskCount, completedSubtaskCount: b.completedSubtaskCount,
                height: height, isOverlapping: b.isOverlapping, overlap: b.overlap
            ))
        case .gap(let g):
            return .gap(FreeTimeGap(id: g.id, startMinute: g.startMinute, durationMinutes: g.durationMinutes, height: height))
        }
    }

    var startMinute: Int {
        switch self {
        case .task(let block): block.startMinute
        case .gap(let gap): gap.startMinute
        }
    }

    var endMinute: Int {
        switch self {
        case .task(let block): block.endMinute
        case .gap(let gap): gap.endMinute
        }
    }
}

nonisolated struct EnergySummary: Equatable, Sendable {
    let drainedPoints: Int
    let rechargedPoints: Int
    let dailyLimit: Int

    var netUsedPoints: Int {
        max(0, drainedPoints - rechargedPoints)
    }

    var progressFraction: Double {
        guard dailyLimit > 0 else { return 0 }
        return min(1.5, Double(netUsedPoints) / Double(dailyLimit))
    }

    var isOverloaded: Bool {
        netUsedPoints > dailyLimit
    }
}

/// One task on the small ring round a date in the week strip.
nonisolated struct DayRingSegment: Equatable, Sendable {
    /// Minutes after midnight, 0 to 1440.
    var startMinute: Int
    var endMinute: Int
    var colorToken: String
}

nonisolated enum DayRelation: Equatable, Sendable {
    case past
    case today
    case future
}

nonisolated enum TimelineLayoutEngine {
    static let minimumGapMinutes = 15
    static let slotSpacing: CGFloat = 10

    /// Wake Up and Bedtime are drawn as one-line markers, not cards.
    static let dayMarkerHeight: CGFloat = 40

    nonisolated static func cardHeight(durationMinutes: Int, visibleSubtasksCount: Int) -> CGFloat {
        let base = max(66, min(220, 48 + CGFloat(durationMinutes) * 0.85))
        // Subtasks collapse into a compact single-row pill by default; expanding updates height dynamically
        let subtaskBonus: CGFloat = visibleSubtasksCount > 0 ? 24 : 0
        return base + subtaskBonus
    }

    /// While dragging, free time opens up to true scale so each point is about a minute: a 10-hour
    /// gap drawn 116pt tall would otherwise move a dragged task by ~5 minutes per point.
    static let dragGapPointsPerMinute: CGFloat = 1.0
    static let dragGapMaxHeight: CGFloat = 720

    /// The least free time opens to during a drag: 5 minutes is still a couple of points apart.
    static let dragGapMinPointsPerMinute: CGFloat = 0.45

    nonisolated static func gapHeight(
        durationMinutes: Int,
        expandedForDrag: Bool = false,
        dragPointsPerMinute: CGFloat = dragGapPointsPerMinute
    ) -> CGFloat {
        let resting = max(46, min(116, 32 + CGFloat(durationMinutes) * 0.35))
        guard expandedForDrag else { return resting }
        return max(resting, min(dragGapMaxHeight, CGFloat(durationMinutes) * dragPointsPerMinute))
    }

    /// How far free time opens while something is dragged, in points per minute: enough for the
    /// whole day to fill `availableHeight`, so any time can be reached without scrolling. A day
    /// that would need less than the minimum to fit keeps the minimum and scrolls at the edges.
    nonisolated static func dragPointsPerMinute(
        blocks: [TimelineRenderBlock],
        availableHeight: CGFloat
    ) -> CGFloat {
        guard availableHeight > 0 else { return dragGapPointsPerMinute }
        let resting = buildSlots(blocks: blocks, includeGaps: true)
        var fixedHeight = slotSpacing * CGFloat(max(0, resting.count - 1))
        var gapMinutes = 0
        for slot in resting {
            switch slot {
            case .task(let block): fixedHeight += block.height
            case .gap(let gap): gapMinutes += gap.durationMinutes
            }
        }
        guard gapMinutes > 0 else { return dragGapPointsPerMinute }
        let fitting = (availableHeight - fixedHeight) / CGFloat(gapMinutes)
        return max(dragGapMinPointsPerMinute, min(dragGapPointsPerMinute, fitting))
    }

    nonisolated static func buildSlots(
        blocks: [TimelineRenderBlock],
        includeGaps: Bool = true,
        expandedForDrag: Bool = false,
        dragPointsPerMinute: CGFloat = dragGapPointsPerMinute
    ) -> [TimelineSlot] {
        let sorted = blocks.sorted {
            if $0.startMinute == $1.startMinute {
                return $0.durationMinutes < $1.durationMinutes
            }
            return $0.startMinute < $1.startMinute
        }

        var result: [TimelineSlot] = []
        var cursorMinute: Int?

        for block in sorted {
            if includeGaps, let previousEnd = cursorMinute {
                let gapDuration = block.startMinute - previousEnd
                if gapDuration >= minimumGapMinutes {
                    let gap = FreeTimeGap(
                        id: "\(previousEnd)-\(block.startMinute)",
                        startMinute: previousEnd,
                        durationMinutes: gapDuration,
                        height: gapHeight(
                            durationMinutes: gapDuration,
                            expandedForDrag: expandedForDrag,
                            dragPointsPerMinute: dragPointsPerMinute
                        )
                    )
                    result.append(.gap(gap))
                }
            }
            result.append(.task(block))
            let blockEnd = block.endMinute
            if let existing = cursorMinute {
                cursorMinute = max(existing, blockEnd)
            } else {
                cursorMinute = blockEnd
            }
        }
        return result
    }

    /// Slots carrying the heights their rows were really drawn at (a card grows past its estimate when
    /// its title wraps or it shows subtasks), so minute <-> position conversions match the screen.
    /// Rows not measured yet (off screen) keep their estimate.
    /// Gaps can skip measurement (`measuringGaps: false`) while they're changing size for a drag:
    /// their computed height is exact, and a measurement taken mid-animation would be stale.
    nonisolated static func applyingMeasuredHeights(
        _ slots: [TimelineSlot],
        _ heights: [String: CGFloat],
        measuringGaps: Bool = true
    ) -> [TimelineSlot] {
        slots.map { slot in
            if !measuringGaps, case .gap = slot { return slot }
            guard let measured = heights[slot.id], abs(measured - slot.height) > 0.5 else { return slot }
            return slot.withHeight(measured)
        }
    }

    nonisolated static func snappedMinuteOfDay(
        forLocalY localY: CGFloat,
        in slots: [TimelineSlot],
        stepMinutes: Int = 15
    ) -> Int {
        guard !slots.isEmpty else {
            let fallback = Int((max(0, localY) / 400.0) * 720.0) + 480
            return snap(minute: fallback, step: stepMinutes)
        }

        var yCursor: CGFloat = 0
        for slot in slots {
            let nextY = yCursor + slot.height
            if localY <= nextY {
                let progress = max(0, min(1, (localY - yCursor) / max(1, slot.height)))
                let span = max(1, slot.endMinute - slot.startMinute)
                let rawMinute = slot.startMinute + Int(round(Double(span) * progress))
                return snap(minute: rawMinute, step: stepMinutes)
            }
            yCursor = nextY + slotSpacing
        }

        let lastEnd = slots.last?.endMinute ?? 1080
        let extraMinutes = Int(max(0, localY - yCursor) * 1.2)
        return snap(minute: min(1425, lastEnd + extraMinutes), step: stepMinutes)
    }

    /// Where something *starting* at `minute` begins: at a boundary where one row ends and the next
    /// starts (20:00 after a 19:30–20:00 task), that's the top of the next row, not the bottom of the
    /// one above.
    nonisolated static func yOffset(forStartMinute minute: Int, in slots: [TimelineSlot]) -> CGFloat? {
        guard !slots.isEmpty else { return nil }
        var yCursor: CGFloat = 0
        for slot in slots {
            let start = slot.startMinute
            let end = slot.endMinute
            if minute <= start {
                return yCursor
            }
            if minute < end {
                let fraction = CGFloat(minute - start) / CGFloat(max(1, end - start))
                return yCursor + slot.height * fraction
            }
            yCursor += slot.height + slotSpacing
        }
        return yCursor
    }

    nonisolated static func yOffset(forMinute minute: Int, in slots: [TimelineSlot]) -> CGFloat? {
        yOffset(forExactMinute: Double(minute), in: slots)
    }

    nonisolated static func yOffset(forExactMinute minute: Double, in slots: [TimelineSlot]) -> CGFloat? {
        guard !slots.isEmpty else { return nil }
        var yCursor: CGFloat = 0
        for slot in slots {
            let start = Double(slot.startMinute)
            let end = Double(slot.endMinute)
            if minute <= start {
                return yCursor
            }
            if minute <= end {
                let span = max(1.0, end - start)
                let fraction = CGFloat((minute - start) / span)
                return yCursor + slot.height * fraction
            }
            yCursor += slot.height + slotSpacing
        }
        return yCursor
    }

    nonisolated static func dayRelation(
        for date: Date,
        relativeTo referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> DayRelation {
        let targetDay = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: referenceDate)
        if targetDay < today {
            return .past
        } else if targetDay > today {
            return .future
        }
        return .today
    }

    nonisolated static func progressFraction(
        startMinute: Int,
        durationMinutes: Int,
        isCompleted: Bool,
        dayRelation: DayRelation,
        secondOfDay: Int
    ) -> Double {
        if isCompleted {
            return 1.0
        }
        switch dayRelation {
        case .past:
            return 1.0
        case .future:
            return 0.0
        case .today:
            let startSecond = Double(max(0, startMinute)) * 60.0
            let clampedDuration = max(1, durationMinutes)
            let endMinute = min(1440, startMinute + clampedDuration)
            let endSecond = max(startSecond + 60.0, Double(endMinute) * 60.0)
            let nowSecond = Double(secondOfDay)
            if nowSecond <= startSecond {
                return 0.0
            }
            if nowSecond >= endSecond {
                return 1.0
            }
            return max(0.0, min(1.0, (nowSecond - startSecond) / (endSecond - startSecond)))
        }
    }

    /// Default start for a new task created "now": the next quarter hour, never a time already past.
    nonisolated static func nextStartMinute(after date: Date, step: Int = 15, calendar: Calendar = .current) -> Int {
        let minute = DayKeyFormatter.minuteOfDay(from: date, calendar: calendar)
        let roundedUp = ((minute + step - 1) / step) * step
        return max(0, min(1440 - step, roundedUp))
    }

    nonisolated static func snap(minute: Int, step: Int = 15) -> Int {
        let clamped = max(0, min(1425, minute))
        let remainder = clamped % step
        let rounded = remainder >= step / 2 ? clamped + (step - remainder) : clamped - remainder
        return max(0, min(1425, rounded))
    }

    nonisolated static func computeEnergySummary(
        forTimedBlocks blocks: [TimelineRenderBlock],
        dailyLimit: Int
    ) -> EnergySummary {
        var drained = 0
        var recharged = 0
        for block in blocks {
            let pts = block.energyPoints
            if pts > 0 {
                drained += pts
            } else if pts < 0 {
                recharged += abs(pts)
            }
        }
        return EnergySummary(drainedPoints: drained, rechargedPoints: recharged, dailyLimit: max(10, dailyLimit))
    }

    /// Marks every task that shares time with another, and gives the later of each pair the task
    /// it runs into. "Later" is the day's own order: by start, then the shorter first, so the task
    /// named is always in a row above. A marker of the day's edge or a finished task is not named:
    /// there is nothing left to resolve with it.
    nonisolated static func markOverlaps(in blocks: [TimelineRenderBlock]) -> [TimelineRenderBlock] {
        func comesBefore(_ a: Int, _ b: Int) -> Bool {
            let (x, y) = (blocks[a], blocks[b])
            if x.startMinute != y.startMinute { return x.startMinute < y.startMinute }
            if x.durationMinutes != y.durationMinutes { return x.durationMinutes < y.durationMinutes }
            return a < b
        }
        return blocks.indices.map { index in
            let block = blocks[index]
            let colliding = blocks.indices.filter { other in
                other != index &&
                blocks[other].startMinute < block.endMinute &&
                block.startMinute < blocks[other].endMinute
            }
            let overlap: TimelineOverlap? = block.isBookendAnchor ? nil : colliding
                .filter { !blocks[$0].isBookendAnchor && !blocks[$0].isCompleted && comesBefore($0, index) }
                .map { other in
                    TimelineOverlap(
                        taskID: blocks[other].taskID,
                        title: blocks[other].title,
                        minutes: min(blocks[other].endMinute, block.endMinute) - block.startMinute,
                        endMinute: blocks[other].endMinute
                    )
                }
                .max { ($0.minutes, $0.endMinute) < ($1.minutes, $1.endMinute) }
            var marked = block
            marked.isOverlapping = !colliding.isEmpty
            marked.overlap = overlap
            return marked
        }
    }

    /// Where a task would start if it waited for the one it runs into, or nil when that would
    /// push it past midnight.
    nonisolated static func startAfterOverlap(_ overlap: TimelineOverlap, durationMinutes: Int) -> Int? {
        overlap.endMinute + durationMinutes <= 1440 ? overlap.endMinute : nil
    }

    @MainActor
    static func dayBlocks(
        from tasks: [PlannerTask],
        on date: Date,
        calendar: Calendar = .current
    ) -> [TimelineRenderBlock] {
        let dayKey = DayKeyFormatter.string(from: date, calendar: calendar)
        let rawBlocks: [TimelineRenderBlock] = tasks.compactMap { task in
            guard !task.isAllDay,
                  let startMinute = task.startMinuteOfDay,
                  task.occurs(on: date, calendar: calendar) else {
                return nil
            }
            let subs = task.sortedSubtasks
            let completedSubs = subs.filter(\.isCompleted).count
            return TimelineRenderBlock(
                id: task.id,
                taskID: task.id,
                title: task.title,
                notes: task.notes,
                iconName: task.iconName,
                colorToken: task.colorToken,
                startMinute: startMinute,
                durationMinutes: task.durationMinutes,
                isCompleted: task.isCompleted(on: dayKey),
                isBookendAnchor: task.isBookendAnchor,
                isExternal: task.isExternal,
                energyImpact: task.energyImpact,
                subtaskCount: subs.count,
                completedSubtaskCount: completedSubs,
                height: task.isBookendAnchor
                    ? dayMarkerHeight
                    : cardHeight(durationMinutes: task.durationMinutes, visibleSubtasksCount: subs.count)
            )
        }
        return markOverlaps(in: rawBlocks)
    }

    @MainActor
    /// Each day's task colours (palette tokens) for calendar dots, keyed by day key: each colour
    /// once, in task order, bookends left out. One pass files one-off tasks under their day; only
    /// repeating tasks are checked day by day, instead of every task for every day.
    static func dotColorTokens(
        for days: [Date],
        tasks: [PlannerTask],
        calendar: Calendar = .current
    ) -> [String: [String]] {
        let keys = days.map { DayKeyFormatter.string(from: $0, calendar: calendar) }
        let wanted = Set(keys)
        var oneOffByDay: [String: [(order: Int, task: PlannerTask)]] = [:]
        var repeating: [(order: Int, task: PlannerTask)] = []
        for (order, task) in tasks.enumerated() where !task.isBookendAnchor && !task.isHiddenLocally {
            if task.recurrence == .none {
                guard let key = task.dayKey, wanted.contains(key), !task.excludedDayKeys.contains(key) else { continue }
                oneOffByDay[key, default: []].append((order, task))
            } else {
                repeating.append((order, task))
            }
        }

        var result: [String: [String]] = [:]
        for (day, key) in zip(days, keys) {
            let matches = (oneOffByDay[key] ?? []) + repeating.filter { $0.task.occurs(on: day, calendar: calendar) }
            var tokens: [String] = []
            for match in matches.sorted(by: { $0.order < $1.order }) where !tokens.contains(match.task.colorToken) {
                tokens.append(match.task.colorToken)
            }
            result[key] = tokens
        }
        return result
    }

    /// For each of `days`, the timed tasks of that day as stretches of the 24 hours, in the order
    /// they start: what the small ring round each date in the week strip is drawn from. Like
    /// `dotColorTokens`, it reads every task once for the whole week, not once a day.
    static func ringSegments(
        for days: [Date],
        tasks: [PlannerTask],
        calendar: Calendar = .current
    ) -> [String: [DayRingSegment]] {
        let keys = days.map { DayKeyFormatter.string(from: $0, calendar: calendar) }
        let wanted = Set(keys)
        var oneOffByDay: [String: [PlannerTask]] = [:]
        var repeating: [PlannerTask] = []
        // Calendar events too: the small rings show the day as the circle does.
        for task in tasks where !task.isBookendAnchor && !task.isHiddenLocally && !task.isAllDay {
            guard task.startMinuteOfDay != nil else { continue }
            if task.recurrence == .none {
                guard let key = task.dayKey, wanted.contains(key), !task.excludedDayKeys.contains(key) else { continue }
                oneOffByDay[key, default: []].append(task)
            } else {
                repeating.append(task)
            }
        }

        var result: [String: [DayRingSegment]] = [:]
        for (day, key) in zip(days, keys) {
            let matches = (oneOffByDay[key] ?? []) + repeating.filter { $0.occurs(on: day, calendar: calendar) }
            var segments: [DayRingSegment] = []
            for task in matches {
                let start = max(0, min(1439, task.startMinuteOfDay ?? 0))
                let end = min(1440, start + max(1, task.durationMinutes))
                segments.append(DayRingSegment(startMinute: start, endMinute: end, colorToken: task.colorToken))
            }
            segments.sort { first, second in
                first.startMinute != second.startMinute ? first.startMinute < second.startMinute : first.endMinute < second.endMinute
            }
            result[key] = segments
        }
        return result
    }

    static func pastIncompleteTasks(
        from tasks: [PlannerTask],
        before referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [PlannerTask] {
        let todayStart = calendar.startOfDay(for: referenceDate)
        return tasks.filter { task in
            guard !task.isHiddenLocally,
                  !task.isBookendAnchor,
                  !task.isExternal,
                  task.recurrence == .none,
                  !task.isCompleted,
                  let key = task.dayKey,
                  let date = DayKeyFormatter.date(from: key, calendar: calendar) else {
                return false
            }
            return calendar.startOfDay(for: date) < todayStart
        }
        .sorted { ($0.dayKey ?? "") > ($1.dayKey ?? "") }
    }
}
