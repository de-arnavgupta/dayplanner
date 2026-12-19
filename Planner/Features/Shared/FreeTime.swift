import Foundation

/// Where a task fits on a day without landing on top of anything: the earliest quarter hour, after
/// now when the day is today, inside the waking day, clear of every task and calendar event.
/// Scheduling from the Inbox and from Catch Up both use it (B14).
enum FreeTime {
    /// The first start of the free stretch, in minutes after midnight, or nil if nothing that long
    /// fits between `notBefore` and `notAfter`.
    static func firstStart(
        length: Int,
        busy: [(start: Int, end: Int)],
        notBefore: Int,
        notAfter: Int,
        step: Int = 15
    ) -> Int? {
        let length = max(1, length)
        let spans = busy.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var start = roundUp(notBefore, to: step)
        while start + length <= notAfter {
            guard let clash = spans.first(where: { $0.start < start + length && start < $0.end }) else {
                return start
            }
            start = roundUp(clash.end, to: step)
        }
        return nil
    }

    /// Where `task` fits on `day` among `tasks`: in the waking day if it can, after bedtime if the
    /// day is full, and at the next quarter hour if even that is taken.
    static func start(
        for task: PlannerTask,
        on day: Date,
        among tasks: [PlannerTask],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        start(length: task.durationMinutes, on: day, among: tasks, ignoring: task.id, now: now, calendar: calendar)
    }

    /// The same for a task not made yet, `length` minutes long: what the + proposes (MIN-7.2).
    static func start(
        length: Int,
        on day: Date,
        among tasks: [PlannerTask],
        ignoring ignoredID: UUID? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        let nowMinute = calendar.isDate(day, inSameDayAs: now) ? DayKeyFormatter.minuteOfDay(from: now) : 0
        return slot(length: length, on: day, among: tasks, ignoring: ignoredID, now: now, calendar: calendar)
            ?? min(1440 - max(1, length), roundUp(nowMinute, to: 15))
    }

    /// Where `length` minutes fit on `day`, from `notBefore` (or the start of the waking day) and
    /// after now on today: in the waking day if they can, else before midnight. Nil when nothing
    /// fits before midnight, so a late task can go to the Inbox instead of on top of another.
    static func slot(
        length: Int,
        on day: Date,
        among tasks: [PlannerTask],
        ignoring ignoredID: UUID? = nil,
        notBefore: Int? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int? {
        let blocks = TimelineLayoutEngine.dayBlocks(from: tasks, on: day, calendar: calendar)
        let window = SpatialDragCoordinator.dayWindow(
            in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
            draggedTaskID: nil,
            fallbackWake: AppPreferences.shared.wakeMinuteOfDay,
            fallbackSleep: AppPreferences.shared.sleepMinuteOfDay
        )
        let busy = blocks
            .filter { !$0.isBookendAnchor && $0.taskID != ignoredID }
            .map { (start: $0.startMinute, end: $0.startMinute + max($0.durationMinutes, 1)) }
        let nowMinute = calendar.isDate(day, inSameDayAs: now) ? DayKeyFormatter.minuteOfDay(from: now) : 0
        let wake = window.wake
        let sleep = window.sleep > wake ? window.sleep : 1440
        let from = max(nowMinute, notBefore ?? wake)
        return firstStart(length: length, busy: busy, notBefore: from, notAfter: sleep)
            ?? firstStart(length: length, busy: busy, notBefore: from, notAfter: 1440)
    }

    private static func roundUp(_ minute: Int, to step: Int) -> Int {
        (minute + step - 1) / step * step
    }
}
