import CoreGraphics
import Foundation
import Observation

enum ActiveDragPayload: Equatable {
    case creatingFromFAB
    case movingTask(id: UUID, title: String, iconName: String, colorToken: String, durationMinutes: Int, wasAllDay: Bool, wasInbox: Bool)

    var displayTitle: String {
        switch self {
        case .creatingFromFAB: "New Task"
        case .movingTask(_, let title, _, _, _, _, _): title
        }
    }

    var iconName: String {
        switch self {
        case .creatingFromFAB: "plus"
        case .movingTask(_, _, let iconName, _, _, _, _): iconName
        }
    }

    var colorToken: String {
        switch self {
        case .creatingFromFAB: AppPreferences.shared.defaultColorToken
        case .movingTask(_, _, _, let colorToken, _, _, _): colorToken
        }
    }
}

enum DragDropTarget: Equatable {
    case none
    case timeline(minuteOfDay: Int)
    case allDay
    case inbox
    case trash
    case dayChip(dayKey: String)
    case nestAsSubtask(parentTaskID: UUID, parentTitle: String)
    /// The Inbox's Completed box: marks an Inbox task done.
    case completeInboxTask
}

/// A card a held drag can drop into, as a subtask.
struct NestCandidate: Equatable {
    let frame: CGRect
    let title: String
}

/// A task that was just dropped into another, flying from where it was let go into its new card.
struct NestLanding: Equatable, Identifiable {
    let id = UUID()
    let from: CGPoint
    let to: CGPoint
    let iconName: String
    let colorToken: String
}

/// Which side of the waking day a task falls outside: before wake-up or after bedtime.
enum DayWindowEdge: Equatable, Sendable {
    case wake
    case sleep
}

@MainActor
@Observable
final class SpatialDragCoordinator {
    var payload: ActiveDragPayload?
    var dragLocation: CGPoint = .zero
    // These three are re-evaluated on every touch move. @Observable notifies on every assignment,
    // equal values included, which re-rendered the timeline and the Inbox on each move; they now
    // notify only when the value really changes.
    @ObservationIgnored private var _currentTarget: DragDropTarget = .none
    var currentTarget: DragDropTarget {
        get { access(keyPath: \.currentTarget); return _currentTarget }
        set {
            guard newValue != _currentTarget else { return }
            withMutation(keyPath: \.currentTarget) { _currentTarget = newValue }
            var nestID: UUID?
            if case .nestAsSubtask(let parentID, _) = newValue { nestID = parentID }
            if nestID != nestTargetTaskID { nestTargetTaskID = nestID }
        }
    }
    /// The task a drop would nest under as a subtask. Separate from `currentTarget` so the timeline's
    /// rows only update when this changes, not on every 5-minute step of a drag.
    private(set) var nestTargetTaskID: UUID?
    var isHoveringTrash = false
    /// A new task dragged off the + and brought back onto it: letting go there adds nothing.
    var isHoveringPlusHome = false
    @ObservationIgnored private var hasLeftPlusHome = false
    /// True when the last drag was let go over nothing (or cancelled on the +). The timeline then
    /// goes back to where it was scrolled before the drag instead of staying where the drag left it.
    @ObservationIgnored private(set) var lastDragEndedWithoutDrop = false
    /// How fast the edge scroll should run, in points per second (signed). Read every frame by the
    /// timeline, so it isn't observed; `autoScrollVelocity` (-1, 0, 1) is what starts and stops it.
    @ObservationIgnored var autoScrollSpeed: CGFloat = 0
    @ObservationIgnored private var lastOnSwitchDay: (String) -> Void = { _ in }
    @ObservationIgnored private var lastOnOpenInbox: () -> Void = {}
    @ObservationIgnored private var lastOnOpenTimeline: () -> Void = {}
    @ObservationIgnored private var isRefreshingAfterScroll = false
    var hoveredDayKey: String?

    // Frames reported in the shared .global coordinate space
    var rootGlobalFrame: CGRect = .zero
    var timelineViewportFrame: CGRect = .zero
    var allDayZoneFrame: CGRect = .zero
    var fabTrashFrame: CGRect = .zero
    /// The Inbox's Completed box, while it's on screen.
    var inboxCompleteFrame: CGRect = .zero
    /// Where the Timeline tab sits in the tab bar: holding an Inbox drag over it opens the timeline.
    var timelineTabFrame: CGRect = .zero
    /// True once an Inbox drag has opened the timeline; from then on it drops like any timeline drag.
    var isTimelineRevealedForInboxDrag = false
    /// The Inbox tab in the tab bar. Resting a timeline task (or the +) on it opens the Inbox, the
    /// reverse of resting an Inbox task on the Timeline tab.
    var inboxTabFrame: CGRect = .zero
    /// Set once the Inbox has opened under a timeline drag: any drop over it moves the task to the Inbox.
    var isInboxRevealedForTimelineDrag = false
    var isHoveringInboxTab = false
    /// An Inbox drag is resting on the Timeline tab, about to open it.
    var isHoveringTimelineTab = false
    var dayChipFrames: [String: CGRect] = [:]
    /// Cards a dragged task could drop into, reported by the cards themselves. Read only here, so
    /// updating them while the timeline scrolls doesn't re-render anything.
    @ObservationIgnored var nestCandidateFrames: [UUID: NestCandidate] = [:]
    /// Where the target card shows its "this is where it goes" row, for the drop to fly into.
    @ObservationIgnored var nestPreviewFrame: CGRect = .zero
    /// The ghost of a task that was just dropped into another, while it flies into place.
    var landing: NestLanding?
    /// Where the floating ghost was when the last drag ended.
    @ObservationIgnored private(set) var lastGhostLocation: CGPoint = .zero
    /// The target card's preview row when the last drag ended, for the drop to fly into.
    @ObservationIgnored private(set) var lastNestPreviewFrame: CGRect = .zero

    // Scroll geometry & current day slots updated by TimelineDayView
    var timelineScrollOffsetY: CGFloat = 0
    var timelineContentTopPadding: CGFloat = 12
    var currentSlots: [TimelineSlot] = []
    @ObservationIgnored private var _continuousTimelineY: CGFloat?
    var continuousTimelineY: CGFloat? {
        get { access(keyPath: \.continuousTimelineY); return _continuousTimelineY }
        set {
            guard newValue != _continuousTimelineY else { return }
            withMutation(keyPath: \.continuousTimelineY) { _continuousTimelineY = newValue }
        }
    }
    @ObservationIgnored private var _autoScrollVelocity: CGFloat = 0
    var autoScrollVelocity: CGFloat {
        get { access(keyPath: \.autoScrollVelocity); return _autoScrollVelocity }
        set {
            guard newValue != _autoScrollVelocity else { return }
            withMutation(keyPath: \.autoScrollVelocity) { _autoScrollVelocity = newValue }
        }
    }
    /// Set while the drop is being held at wake-up or bedtime, so the marker can say why it stopped.
    var dayWindowEdge: DayWindowEdge?
    /// A task whose time the drop would overlap. It's nudged aside on the timeline as a heads-up;
    /// the drop still lands where it's aimed (overlap is allowed and flagged after the drop).
    var hoveredOccupiedTaskID: UUID?

    private var lastSnappedMinute: Int?
    /// For a task picked up off the timeline: how many minutes into it the finger grabbed it, so the
    /// task keeps its place under the finger and a drop without moving lands back at its own time.
    /// Kept in minutes, not points, because free time opens up to true scale once the drag starts.
    private var grabOffsetMinutes: Int?
    /// The picked-up task's own start: a drop within a couple of minutes of it sticks to it exactly,
    /// even when that time isn't on the 5-minute grid (21:02 stays 21:02).
    private var originalStartMinute: Int?
    /// The minute last under the finger over the timeline, kept after the drop so the timeline can
    /// hold that spot still while free time closes up again.
    @ObservationIgnored private(set) var lastFingerMinute: Double?
    private var dayHoverTask: Task<Void, Never>?
    private var inboxTabHoverTask: Task<Void, Never>?
    private var timelineTabHoverTask: Task<Void, Never>?
    /// Holding still over a card for this long switches the drop from "move to this time" to "put it
    /// inside this task", like hovering an app over another to make a folder.
    static let nestHoldDelay: Duration = .milliseconds(400)
    /// How far the finger can drift while holding before the hold starts over.
    static let nestHoldTolerance: CGFloat = 14
    @ObservationIgnored private var nestHoldTask: Task<Void, Never>?
    @ObservationIgnored private var nestHoldCandidateID: UUID?
    @ObservationIgnored private var nestHoldAnchor: CGPoint?

    var isDragging: Bool { payload != nil }

    /// The drag ghost is drawn this far above the finger so the finger never hides it.
    /// Timeline placement is measured at the ghost (what the user is aiming with), not the fingertip.
    static let ghostLift: CGFloat = 46

    var isDraggingExistingTask: Bool {
        if case .movingTask = payload { return true }
        return false
    }

    /// A task picked up in the Inbox list.
    var isDraggingFromInbox: Bool {
        if case .movingTask(_, _, _, _, _, _, let wasInbox) = payload { return wasInbox }
        return false
    }

    var isDraggingFAB: Bool {
        if case .creatingFromFAB = payload { return true }
        return false
    }

    var draggedTaskID: UUID? {
        if case .movingTask(let id, _, _, _, _, _, _) = payload { return id }
        return nil
    }

    var draggedTaskDurationMinutes: Int? {
        if case .movingTask(_, _, _, _, let duration, _, _) = payload { return duration }
        return nil
    }

    /// @Observable notifies on every assignment, even of an equal value. Drag state is re-evaluated on
    /// each touch move, so set it only when it changes, or every view reading it re-renders each move.
    private func setIfChanged<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<SpatialDragCoordinator, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    func canNestIntoTask(id: UUID, durationMinutes: Int, isBookendAnchor: Bool) -> Bool {
        guard isDraggingExistingTask,
              let draggedID = draggedTaskID,
              let draggedDuration = draggedTaskDurationMinutes else {
            return false
        }
        return TaskNesting.canNest(
            childID: draggedID,
            childDuration: draggedDuration,
            parentID: id,
            parentDuration: durationMinutes,
            parentIsBookend: isBookendAnchor
        )
    }

    /// True once a hold over a card has switched the drop to "put it inside".
    var isNestArmed: Bool { nestTargetTaskID != nil }

    func beginFABDrag(at location: CGPoint) {
        payload = .creatingFromFAB
        hasLeftPlusHome = false
        dragLocation = location
        lastSnappedMinute = nil
        AudioHapticEngine.shared.playPickupFeedback()
        evaluateTarget(onSwitchDay: { _ in }, onOpenInbox: {})
    }

    func beginTaskDrag(task: PlannerTask, at location: CGPoint) {
        payload = .movingTask(
            id: task.id,
            title: task.title,
            iconName: task.iconName,
            colorToken: task.colorToken,
            durationMinutes: task.durationMinutes,
            wasAllDay: task.isAllDay,
            wasInbox: task.isInbox
        )
        dragLocation = location
        lastSnappedMinute = nil
        grabOffsetMinutes = nil
        originalStartMinute = nil
        if !task.isInbox, !task.isAllDay, let start = task.startMinuteOfDay,
           timelineViewportFrame.contains(location), !currentSlots.isEmpty {
            let minuteUnderFinger = TimelineLayoutEngine.snappedMinuteOfDay(
                forLocalY: timelineLocalY(forGlobalY: location.y), in: currentSlots, stepMinutes: 1
            )
            grabOffsetMinutes = minuteUnderFinger - start
            originalStartMinute = start
        }
        AudioHapticEngine.shared.playPickupFeedback()
        evaluateTarget(onSwitchDay: { _ in }, onOpenInbox: {})
    }

    /// The minute under the finger in the given layout, to keep it under the finger when the layout
    /// changes size around a drag (free time opening up or closing again).
    func minuteUnderFinger(in slots: [TimelineSlot]) -> Double? {
        guard timelineViewportFrame.contains(dragLocation), !slots.isEmpty else { return nil }
        return Double(TimelineLayoutEngine.snappedMinuteOfDay(
            forLocalY: timelineLocalY(forGlobalY: dragLocation.y), in: slots, stepMinutes: 1
        ))
    }

    /// A global y converted to the timeline's content coordinates (0 = top of the first row).
    private func timelineLocalY(forGlobalY y: CGFloat) -> CGFloat {
        (y - timelineViewportFrame.minY) + timelineScrollOffsetY - timelineContentTopPadding
    }

    /// Snaps to 5 minutes, except that a time within 2 minutes of the task's own start is that start.
    nonisolated static func dropMinute(rawMinute: Int, originalStartMinute: Int?, stepMinutes: Int = 5) -> Int {
        if let originalStartMinute, abs(rawMinute - originalStartMinute) <= 2 {
            return originalStartMinute
        }
        return TimelineLayoutEngine.snap(minute: rawMinute, step: stepMinutes)
    }

    func updateDrag(
        to location: CGPoint,
        onSwitchDay: @escaping (String) -> Void,
        onOpenInbox: @escaping () -> Void,
        onOpenTimeline: @escaping () -> Void = {}
    ) {
        dragLocation = location
        lastOnSwitchDay = onSwitchDay
        lastOnOpenInbox = onOpenInbox
        lastOnOpenTimeline = onOpenTimeline
        evaluateTarget(onSwitchDay: onSwitchDay, onOpenInbox: onOpenInbox, onOpenTimeline: onOpenTimeline)
    }

    /// The timeline moved under a finger that is holding still (edge scroll). Re-aim, so the drop
    /// time and its marker keep up with the day sliding past, without a tick for every step.
    func timelineDidScrollDuringDrag() {
        guard isDragging, case .timeline = currentTarget else { return }
        isRefreshingAfterScroll = true
        defer { isRefreshingAfterScroll = false }
        evaluateTarget(onSwitchDay: lastOnSwitchDay, onOpenInbox: lastOnOpenInbox, onOpenTimeline: lastOnOpenTimeline)
    }

    /// Edge scroll speed in points per second: slow at the start of the edge zone, faster the
    /// deeper the finger goes, so short moves are easy to stop and long ones don't crawl.
    nonisolated static func edgeScrollSpeed(fingerY: CGFloat, viewportMinY: CGFloat, viewportMaxY: CGFloat,
                                            margin: CGFloat = 96) -> CGFloat {
        let minSpeed: CGFloat = 90, maxSpeed: CGFloat = 620
        func speed(_ depth: CGFloat) -> CGFloat {
            let d = min(1, max(0, depth / margin))
            return minSpeed + (maxSpeed - minSpeed) * d * d
        }
        if fingerY < viewportMinY + margin { return -speed(viewportMinY + margin - fingerY) }
        if fingerY > viewportMaxY - margin { return speed(fingerY - (viewportMaxY - margin)) }
        return 0
    }

    func endDrag() -> (ActiveDragPayload, DragDropTarget)? {
        lastGhostLocation = CGPoint(x: dragLocation.x, y: dragLocation.y - Self.ghostLift)
        lastNestPreviewFrame = isNestArmed ? nestPreviewFrame : .zero
        defer { cancelHoverTimersAndReset() }
        lastDragEndedWithoutDrop = payload == nil || currentTarget == .none
        guard let payload else { return nil }
        return (payload, currentTarget)
    }

    func cancelDrag() {
        lastDragEndedWithoutDrop = true
        cancelHoverTimersAndReset()
    }

    private func evaluateTarget(
        onSwitchDay: @escaping (String) -> Void,
        onOpenInbox: @escaping () -> Void,
        onOpenTimeline: @escaping () -> Void = {}
    ) {
        // The bedtime tag and the nudged task only make sense while aiming at the timeline.
        defer {
            if case .timeline = currentTarget {} else {
                setIfChanged(\.dayWindowEdge, nil)
                setIfChanged(\.hoveredOccupiedTaskID, nil)
            }
        }
        let expandedTrash = fabTrashFrame.insetBy(dx: -16, dy: -16)
        if isDraggingExistingTask && expandedTrash.contains(dragLocation) {
            if !isHoveringTrash {
                setIfChanged(\.isHoveringTrash, true)
                AudioHapticEngine.shared.playTrashHoverWarning()
            }
            currentTarget = .trash
            continuousTimelineY = nil
            autoScrollVelocity = 0
            clearDayHover()
            clearInboxHover()
            return
        } else {
            setIfChanged(\.isHoveringTrash, false)
        }

        // A new task carried back to the +: dropping it there cancels. The + sits over the bottom
        // of the timeline, so without this the drop aimed at the day and the edge scroll ran.
        if case .creatingFromFAB = payload {
            if expandedTrash.contains(dragLocation) {
                if hasLeftPlusHome && !isHoveringPlusHome {
                    AudioHapticEngine.shared.playSelectionTick()
                }
                setIfChanged(\.isHoveringPlusHome, hasLeftPlusHome)
                currentTarget = .none
                continuousTimelineY = nil
                autoScrollVelocity = 0
                clearDayHover()
                clearInboxHover()
                return
            }
            hasLeftPlusHome = true
            setIfChanged(\.isHoveringPlusHome, false)
        }

        // Dragging inside the Inbox: the task doesn't drop onto the timeline from here. It can go to
        // the Completed box, to the trash (above), or rest on the Timeline tab to open the timeline;
        // once that's open it drops like any timeline drag.
        if isDraggingFromInbox && !isTimelineRevealedForInboxDrag {
            continuousTimelineY = nil
            autoScrollVelocity = 0
            if timelineTabFrame.insetBy(dx: -6, dy: -6).contains(dragLocation) {
                if !isHoveringTimelineTab {
                    setIfChanged(\.isHoveringTimelineTab, true)
                    AudioHapticEngine.shared.playSelectionTick()
                    timelineTabHoverTask?.cancel()
                    timelineTabHoverTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        guard !Task.isCancelled else { return }
                        self.setIfChanged(\.isHoveringTimelineTab, false)
                        self.isTimelineRevealedForInboxDrag = true
                        AudioHapticEngine.shared.playPickupFeedback()
                        onOpenTimeline()
                    }
                }
                currentTarget = .none
                return
            }
            clearTimelineTabHover()
            if inboxCompleteFrame.insetBy(dx: -8, dy: -8).contains(dragLocation) {
                if currentTarget != .completeInboxTask {
                    AudioHapticEngine.shared.playSelectionTick()
                }
                currentTarget = .completeInboxTask
                return
            }
            currentTarget = .none
            return
        }
        clearTimelineTabHover()

        // Dragging from the timeline (or the +): rest on the Inbox tab to open the Inbox over the
        // timeline; once it's open, letting go anywhere over it moves the task to the Inbox.
        if isInboxRevealedForTimelineDrag {
            currentTarget = .inbox
            continuousTimelineY = nil
            autoScrollVelocity = 0
            clearDayHover()
            return
        }
        if inboxTabFrame.insetBy(dx: -6, dy: -6).contains(dragLocation) {
            if !isHoveringInboxTab {
                setIfChanged(\.isHoveringInboxTab, true)
                AudioHapticEngine.shared.playSelectionTick()
                inboxTabHoverTask?.cancel()
                inboxTabHoverTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled else { return }
                    self.setIfChanged(\.isHoveringInboxTab, false)
                    if self.isDraggingFromInbox {
                        // An Inbox task that had opened the timeline goes back to being dragged
                        // inside the Inbox; letting go there leaves it where it was.
                        self.isTimelineRevealedForInboxDrag = false
                        self.currentTarget = .none
                    } else {
                        self.isInboxRevealedForTimelineDrag = true
                        self.currentTarget = .inbox
                    }
                    AudioHapticEngine.shared.playPickupFeedback()
                    onOpenInbox()
                }
            }
            currentTarget = .none
            continuousTimelineY = nil
            autoScrollVelocity = 0
            clearDayHover()
            return
        }
        clearInboxHover()

        if let (dayKey, _) = dayChipFrames.first(where: { $0.value.insetBy(dx: -4, dy: -6).contains(dragLocation) }) {
            currentTarget = .dayChip(dayKey: dayKey)
            continuousTimelineY = nil
            autoScrollVelocity = 0
            clearInboxHover()
            if hoveredDayKey != dayKey {
                setIfChanged(\.hoveredDayKey, dayKey)
                dayHoverTask?.cancel()
                dayHoverTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(550))
                    guard !Task.isCancelled else { return }
                    AudioHapticEngine.shared.playSelectionTick()
                    onSwitchDay(dayKey)
                }
            }
            return
        } else {
            clearDayHover()
        }


        if allDayZoneFrame.insetBy(dx: 0, dy: -6).contains(dragLocation) {
            if currentTarget != .allDay {
                AudioHapticEngine.shared.playSelectionTick()
            }
            currentTarget = .allDay
            continuousTimelineY = nil
            autoScrollVelocity = 0
            return
        }

        if isDraggingExistingTask {
            // Once armed, the drop stays "inside" while the finger is on that card, with a little
            // slack so its edge doesn't flicker.
            if case .nestAsSubtask(let armedID, _) = currentTarget,
               let armed = nestCandidateFrames[armedID],
               armed.frame.insetBy(dx: -12, dy: -12).contains(dragLocation) {
                continuousTimelineY = nil
                autoScrollVelocity = 0
                return
            }
            // Passing over a card still moves the task to that time; holding still on it arms nesting.
            if let (id, candidate) = nestCandidateFrames.first(where: { $0.key != draggedTaskID && $0.value.frame.contains(dragLocation) }) {
                holdForNesting(parentID: id, parentTitle: candidate.title)
            } else {
                clearNestHold()
            }
        }

        if timelineViewportFrame.contains(dragLocation) {
            // A task picked up off the timeline aims with its own start (where it was grabbed);
            // anything else (+, Inbox, All-Day) aims at the ghost floating above the finger.
            let localY: CGFloat
            let rawMinute: Int
            if let grabOffsetMinutes {
                let fingerY = timelineLocalY(forGlobalY: dragLocation.y)
                let minuteUnderFinger = TimelineLayoutEngine.snappedMinuteOfDay(forLocalY: fingerY, in: currentSlots, stepMinutes: 1)
                rawMinute = minuteUnderFinger - grabOffsetMinutes
                localY = TimelineLayoutEngine.yOffset(forStartMinute: rawMinute, in: currentSlots) ?? fingerY
            } else {
                let aimY = max(timelineViewportFrame.minY, dragLocation.y - Self.ghostLift)
                localY = timelineLocalY(forGlobalY: aimY)
                rawMinute = TimelineLayoutEngine.snappedMinuteOfDay(forLocalY: localY, in: currentSlots, stepMinutes: 1)
            }
            continuousTimelineY = max(timelineContentTopPadding, localY + timelineContentTopPadding)
            lastFingerMinute = minuteUnderFinger(in: currentSlots)
            let rawSnapped = Self.dropMinute(rawMinute: rawMinute, originalStartMinute: originalStartMinute)
            // Wake-up and bedtime are a soft boundary: the drop is allowed anywhere in the day, and
            // the preview says when it would land outside it. A firmer tap marks crossing the line.
            let window = dayWindow
            let (snapped, edge) = Self.placeInDay(
                minute: rawSnapped,
                durationMinutes: draggedTaskDurationMinutes ?? 15,
                wakeMinute: window.wake,
                sleepMinute: window.sleep
            )
            if edge != dayWindowEdge {
                setIfChanged(\.dayWindowEdge, edge)
                if edge != nil { AudioHapticEngine.shared.playPickupFeedback() }
            }
            if lastSnappedMinute != snapped {
                lastSnappedMinute = snapped
                if !isRefreshingAfterScroll { AudioHapticEngine.shared.playSelectionTick() }
            }
            let occupied = Self.occupiedTaskID(
                startMinute: snapped,
                durationMinutes: draggedTaskDurationMinutes ?? 15,
                in: currentSlots,
                excluding: draggedTaskID
            )
            if occupied != hoveredOccupiedTaskID {
                setIfChanged(\.hoveredOccupiedTaskID, occupied)
                if occupied != nil { AudioHapticEngine.shared.playNudgeFeedback() }
            }
            currentTarget = .timeline(minuteOfDay: snapped)

            // Edge auto-scroll velocity
            let speed = Self.edgeScrollSpeed(
                fingerY: dragLocation.y,
                viewportMinY: timelineViewportFrame.minY,
                viewportMaxY: timelineViewportFrame.maxY
            )
            autoScrollSpeed = speed
            autoScrollVelocity = speed == 0 ? 0 : (speed < 0 ? -1 : 1)
            return
        }

        currentTarget = .none
        continuousTimelineY = nil
        autoScrollVelocity = 0
        setIfChanged(\.dayWindowEdge, nil)
        setIfChanged(\.hoveredOccupiedTaskID, nil)
    }

    /// The first timed task (other than the one being dragged) that a drop at `startMinute` lasting
    /// `durationMinutes` would overlap. Touching end to start is not an overlap.
    nonisolated static func occupiedTaskID(
        startMinute: Int,
        durationMinutes: Int,
        in slots: [TimelineSlot],
        excluding draggedTaskID: UUID?
    ) -> UUID? {
        let endMinute = startMinute + max(1, durationMinutes)
        for slot in slots {
            guard case .task(let block) = slot, block.taskID != draggedTaskID else { continue }
            let blockEnd = block.startMinute + max(1, block.durationMinutes)
            if startMinute < blockEnd && block.startMinute < endMinute {
                return block.taskID
            }
        }
        return nil
    }

    /// The limits for drops on the day being shown.
    var dayWindow: (wake: Int, sleep: Int) {
        let preferences = AppPreferences.shared
        return Self.dayWindow(
            in: currentSlots,
            draggedTaskID: draggedTaskID,
            fallbackWake: preferences.wakeMinuteOfDay,
            fallbackSleep: preferences.sleepMinuteOfDay
        )
    }

    /// A day's waking window comes from where its own Rise & Shine and Wind Down sit, so moving
    /// Rise & Shine to 6:30 opens the morning from 6:30. A day without them uses the times from
    /// Settings. The anchors themselves can be dragged anywhere: they define the window.
    nonisolated static func dayWindow(
        in slots: [TimelineSlot],
        draggedTaskID: UUID?,
        fallbackWake: Int,
        fallbackSleep: Int
    ) -> (wake: Int, sleep: Int) {
        var morning: Int?
        var evening: Int?
        for slot in slots {
            guard case .task(let block) = slot, block.isBookendAnchor else { continue }
            if block.taskID == draggedTaskID { return (0, 1440) }
            if block.startMinute < 720 {
                morning = min(morning ?? block.startMinute, block.startMinute)
            } else {
                // Wind Down starts at bedtime; the day's tasks end where it begins.
                evening = max(evening ?? block.startMinute, block.startMinute)
            }
        }
        return (morning ?? fallbackWake, evening ?? fallbackSleep)
    }

    /// Keeps a drop inside the calendar day and reports whether it falls outside the waking day:
    /// starting before `wakeMinute`, or ending after `sleepMinute`. A bedtime after midnight counts
    /// as the end of the day.
    nonisolated static func placeInDay(
        minute: Int,
        durationMinutes: Int,
        wakeMinute: Int,
        sleepMinute: Int
    ) -> (minute: Int, edge: DayWindowEdge?) {
        let duration = max(0, durationMinutes)
        let placed = max(0, min(1440 - duration, minute))
        return (placed, outsideDay(startMinute: placed, durationMinutes: duration, wakeMinute: wakeMinute, sleepMinute: sleepMinute))
    }

    /// Which side of the waking day a task at this time falls outside, if either.
    nonisolated static func outsideDay(
        startMinute: Int,
        durationMinutes: Int,
        wakeMinute: Int,
        sleepMinute: Int
    ) -> DayWindowEdge? {
        let bedtime = min(1440, DayWindow.sleepMinuteAfterWake(wake: wakeMinute, sleep: sleepMinute))
        if startMinute < wakeMinute { return .wake }
        if startMinute + durationMinutes > bedtime { return .sleep }
        return nil
    }

    /// Starts (or keeps) the hold timer for a card under the finger. Drifting more than
    /// `nestHoldTolerance` restarts it, so sliding across a card never arms it by accident.
    private func holdForNesting(parentID: UUID, parentTitle: String) {
        if nestHoldCandidateID == parentID, let anchor = nestHoldAnchor,
           hypot(dragLocation.x - anchor.x, dragLocation.y - anchor.y) <= Self.nestHoldTolerance {
            return
        }
        nestHoldCandidateID = parentID
        nestHoldAnchor = dragLocation
        nestHoldTask?.cancel()
        nestHoldTask = Task { @MainActor in
            try? await Task.sleep(for: Self.nestHoldDelay)
            guard !Task.isCancelled, self.isDragging, self.nestHoldCandidateID == parentID,
                  self.nestCandidateFrames[parentID]?.frame.contains(self.dragLocation) == true else { return }
            self.currentTarget = .nestAsSubtask(parentTaskID: parentID, parentTitle: parentTitle)
            self.continuousTimelineY = nil
            self.autoScrollVelocity = 0
            self.setIfChanged(\.hoveredOccupiedTaskID, nil)
            self.setIfChanged(\.dayWindowEdge, nil)
            AudioHapticEngine.shared.playNudgeFeedback()
        }
    }

    private func clearNestHold() {
        nestHoldTask?.cancel()
        nestHoldTask = nil
        nestHoldCandidateID = nil
        nestHoldAnchor = nil
    }

    private func clearDayHover() {
        setIfChanged(\.hoveredDayKey, nil)
        dayHoverTask?.cancel()
        dayHoverTask = nil
    }

    private func clearTimelineTabHover() {
        setIfChanged(\.isHoveringTimelineTab, false)
        timelineTabHoverTask?.cancel()
        timelineTabHoverTask = nil
    }

    private func clearInboxHover() {
        setIfChanged(\.isHoveringInboxTab, false)
        inboxTabHoverTask?.cancel()
        inboxTabHoverTask = nil
    }

    private func cancelHoverTimersAndReset() {
        clearDayHover()
        clearInboxHover()
        clearTimelineTabHover()
        isTimelineRevealedForInboxDrag = false
        isInboxRevealedForTimelineDrag = false
        payload = nil
        dragLocation = .zero
        currentTarget = .none
        setIfChanged(\.isHoveringTrash, false)
        setIfChanged(\.isHoveringPlusHome, false)
        hasLeftPlusHome = false
        autoScrollSpeed = 0
        lastOnSwitchDay = { _ in }
        lastOnOpenInbox = {}
        lastOnOpenTimeline = {}
        lastSnappedMinute = nil
        grabOffsetMinutes = nil
        originalStartMinute = nil
        continuousTimelineY = nil
        autoScrollVelocity = 0
        setIfChanged(\.dayWindowEdge, nil)
        setIfChanged(\.hoveredOccupiedTaskID, nil)
        clearNestHold()
        nestCandidateFrames.removeAll()
        nestPreviewFrame = .zero
    }
}
