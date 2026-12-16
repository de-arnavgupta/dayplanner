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
}

struct SubtaskDropZone: Equatable {
    let frame: CGRect
    let title: String
}

/// The edge of the waking day a timeline drop was held at.
enum DayWindowEdge: Equatable, Sendable {
    case wake
    case sleep
}

@MainActor
@Observable
final class SpatialDragCoordinator {
    var payload: ActiveDragPayload?
    var dragLocation: CGPoint = .zero
    var currentTarget: DragDropTarget = .none
    var isHoveringTrash = false
    var hoveredDayKey: String?

    // Frames reported in the shared .global coordinate space
    var rootGlobalFrame: CGRect = .zero
    var timelineViewportFrame: CGRect = .zero
    var allDayZoneFrame: CGRect = .zero
    var inboxDropFrame: CGRect = .zero
    var fabTrashFrame: CGRect = .zero
    var dayChipFrames: [String: CGRect] = [:]
    var subtaskDropFrames: [UUID: SubtaskDropZone] = [:]

    // Scroll geometry & current day slots updated by TimelineDayView
    var timelineScrollOffsetY: CGFloat = 0
    var timelineContentTopPadding: CGFloat = 12
    var currentSlots: [TimelineSlot] = []
    var continuousTimelineY: CGFloat?
    var autoScrollVelocity: CGFloat = 0
    /// Set while the drop is being held at wake-up or bedtime, so the marker can say why it stopped.
    var dayWindowEdge: DayWindowEdge?
    /// A task whose time the drop would overlap. It's nudged aside on the timeline as a heads-up;
    /// the drop still lands where it's aimed (overlap is allowed and flagged after the drop).
    var hoveredOccupiedTaskID: UUID?

    private var lastSnappedMinute: Int?
    private var dayHoverTask: Task<Void, Never>?
    private var inboxHoverTask: Task<Void, Never>?

    var isDragging: Bool { payload != nil }

    /// The drag ghost is drawn this far above the finger so the finger never hides it.
    /// Timeline placement is measured at the ghost (what the user is aiming with), not the fingertip.
    static let ghostLift: CGFloat = 46

    var isDraggingExistingTask: Bool {
        if case .movingTask = payload { return true }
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

    func canNestIntoTask(id: UUID, durationMinutes: Int, isBookendAnchor: Bool) -> Bool {
        guard !isBookendAnchor,
              isDraggingExistingTask,
              let draggedID = draggedTaskID,
              let draggedDuration = draggedTaskDurationMinutes else {
            return false
        }
        return id != draggedID && durationMinutes > draggedDuration
    }

    func beginFABDrag(at location: CGPoint) {
        payload = .creatingFromFAB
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
        AudioHapticEngine.shared.playPickupFeedback()
        evaluateTarget(onSwitchDay: { _ in }, onOpenInbox: {})
    }

    func updateDrag(
        to location: CGPoint,
        onSwitchDay: @escaping (String) -> Void,
        onOpenInbox: @escaping () -> Void
    ) {
        dragLocation = location
        evaluateTarget(onSwitchDay: onSwitchDay, onOpenInbox: onOpenInbox)
    }

    func endDrag() -> (ActiveDragPayload, DragDropTarget)? {
        defer { cancelHoverTimersAndReset() }
        guard let payload else { return nil }
        return (payload, currentTarget)
    }

    func cancelDrag() {
        cancelHoverTimersAndReset()
    }

    private func evaluateTarget(
        onSwitchDay: @escaping (String) -> Void,
        onOpenInbox: @escaping () -> Void
    ) {
        // The bedtime tag and the nudged task only make sense while aiming at the timeline.
        defer {
            if case .timeline = currentTarget {} else {
                dayWindowEdge = nil
                hoveredOccupiedTaskID = nil
            }
        }
        let expandedTrash = fabTrashFrame.insetBy(dx: -16, dy: -16)
        if isDraggingExistingTask && expandedTrash.contains(dragLocation) {
            if !isHoveringTrash {
                isHoveringTrash = true
                AudioHapticEngine.shared.playTrashHoverWarning()
            }
            currentTarget = .trash
            continuousTimelineY = nil
            autoScrollVelocity = 0
            clearDayHover()
            clearInboxHover()
            return
        } else {
            isHoveringTrash = false
        }

        if let (dayKey, _) = dayChipFrames.first(where: { $0.value.insetBy(dx: -4, dy: -6).contains(dragLocation) }) {
            currentTarget = .dayChip(dayKey: dayKey)
            continuousTimelineY = nil
            autoScrollVelocity = 0
            clearInboxHover()
            if hoveredDayKey != dayKey {
                hoveredDayKey = dayKey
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

        if inboxDropFrame.insetBy(dx: -10, dy: -10).contains(dragLocation) {
            if currentTarget != .inbox {
                AudioHapticEngine.shared.playSelectionTick()
            }
            currentTarget = .inbox
            continuousTimelineY = nil
            autoScrollVelocity = 0
            if inboxHoverTask == nil && isDraggingExistingTask {
                inboxHoverTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(650))
                    guard !Task.isCancelled else { return }
                    onOpenInbox()
                }
            }
            return
        } else {
            clearInboxHover()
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

        if isDraggingExistingTask,
           let (parentID, zone) = subtaskDropFrames.first(where: { $0.key != draggedTaskID && $0.value.frame.insetBy(dx: -8, dy: -8).contains(dragLocation) }) {
            let target = DragDropTarget.nestAsSubtask(parentTaskID: parentID, parentTitle: zone.title)
            if currentTarget != target {
                AudioHapticEngine.shared.playSelectionTick()
            }
            currentTarget = target
            continuousTimelineY = nil
            autoScrollVelocity = 0
            return
        }

        if timelineViewportFrame.contains(dragLocation) {
            let aimY = max(timelineViewportFrame.minY, dragLocation.y - Self.ghostLift)
            let contentY = (aimY - timelineViewportFrame.minY) + timelineScrollOffsetY
            let localY = contentY - timelineContentTopPadding
            continuousTimelineY = max(timelineContentTopPadding, contentY)
            let rawSnapped = TimelineLayoutEngine.snappedMinuteOfDay(forLocalY: localY, in: currentSlots, stepMinutes: 5)
            // A soft limit: the drop stops at wake-up and at bedtime minus the task's length, rather
            // than letting a task land while you sleep. A firmer tap marks the moment it stops.
            let preferences = AppPreferences.shared
            let (snapped, edge) = Self.clampToDayWindow(
                minute: rawSnapped,
                durationMinutes: draggedTaskDurationMinutes ?? 15,
                wakeMinute: preferences.wakeMinuteOfDay,
                sleepMinute: preferences.sleepMinuteOfDay
            )
            if edge != dayWindowEdge {
                dayWindowEdge = edge
                if edge != nil { AudioHapticEngine.shared.playPickupFeedback() }
            }
            if lastSnappedMinute != snapped {
                lastSnappedMinute = snapped
                AudioHapticEngine.shared.playSelectionTick()
            }
            let occupied = Self.occupiedTaskID(
                startMinute: snapped,
                durationMinutes: draggedTaskDurationMinutes ?? 15,
                in: currentSlots,
                excluding: draggedTaskID
            )
            if occupied != hoveredOccupiedTaskID {
                hoveredOccupiedTaskID = occupied
                if occupied != nil { AudioHapticEngine.shared.playNudgeFeedback() }
            }
            currentTarget = .timeline(minuteOfDay: snapped)

            // Edge auto-scroll velocity
            let edgeMargin: CGFloat = 56
            if dragLocation.y < timelineViewportFrame.minY + edgeMargin {
                autoScrollVelocity = -8
            } else if dragLocation.y > timelineViewportFrame.maxY - edgeMargin {
                autoScrollVelocity = 8
            } else {
                autoScrollVelocity = 0
            }
            return
        }

        currentTarget = .none
        continuousTimelineY = nil
        autoScrollVelocity = 0
        dayWindowEdge = nil
        hoveredOccupiedTaskID = nil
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

    /// Keeps a drop between wake-up and bedtime: the task starts no earlier than `wakeMinute` and ends
    /// no later than `sleepMinute`. Returns the edge it was held at, if any. When bedtime is not after
    /// wake-up (an overnight or unset window) the minute is left alone.
    nonisolated static func clampToDayWindow(
        minute: Int,
        durationMinutes: Int,
        wakeMinute: Int,
        sleepMinute: Int
    ) -> (minute: Int, edge: DayWindowEdge?) {
        guard sleepMinute > wakeMinute else { return (minute, nil) }
        let latestStart = max(wakeMinute, sleepMinute - max(0, durationMinutes))
        if minute < wakeMinute { return (wakeMinute, .wake) }
        if minute > latestStart { return (latestStart, .sleep) }
        return (minute, nil)
    }

    private func clearDayHover() {
        hoveredDayKey = nil
        dayHoverTask?.cancel()
        dayHoverTask = nil
    }

    private func clearInboxHover() {
        inboxHoverTask?.cancel()
        inboxHoverTask = nil
    }

    private func cancelHoverTimersAndReset() {
        clearDayHover()
        clearInboxHover()
        payload = nil
        dragLocation = .zero
        currentTarget = .none
        isHoveringTrash = false
        lastSnappedMinute = nil
        continuousTimelineY = nil
        autoScrollVelocity = 0
        dayWindowEdge = nil
        hoveredOccupiedTaskID = nil
        subtaskDropFrames.removeAll()
    }
}
