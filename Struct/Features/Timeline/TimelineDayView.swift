import SwiftData
import SwiftUI

struct TimelineDayView: View {
    let date: Date
    let allTasks: [PlannerTask]
    let dragCoordinator: SpatialDragCoordinator
    let onTapTask: (PlannerTask) -> Void
    let onFocusTask: (PlannerTask) -> Void
    let onTapGap: (FreeTimeGap) -> Void
    let onDropComplete: ((ActiveDragPayload, DragDropTarget)) -> Void
    let onPullToWeek: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var hasTriggeredPullToWeek = false
    @State private var didAutoScrollToNow = false
    /// How far the timeline can scroll. Zero when the whole day fits on screen.
    @State private var maxScrollOffsetY: CGFloat = 0
    /// A class, so stepping it every frame doesn't redraw the day.
    @State private var edgeScroll = EdgeScrollState()
    @State private var offsetBeforeDrag: CGFloat?
    /// Each row's drawn height, by slot id (see `slots`).
    @State private var measuredRowHeights: [String: CGFloat] = [:]

    private var preferences: AppPreferences { .shared }
    private var calendar: Calendar { .current }

    var body: some View {
        let dayKey = DayKeyFormatter.string(from: date, calendar: calendar)
        let isToday = calendar.isDateInToday(date)
        let allDayTasks = allTasks
            .filter { $0.isAllDay && $0.occurs(on: date, calendar: calendar) }
            .sorted { $0.allDayOrder < $1.allDayOrder }
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: date, calendar: calendar)
        // Rows are laid out from these estimates; positions (now, drop marker, drag aim) use the
        // heights the rows were actually drawn at, so they line up with what's on screen.
        // While something is dragged, free time opens up to true scale so the drop can be aimed to
        // the minute (see TimelineLayoutEngine.gapHeight).
        let includeGaps = preferences.densityMode != .minimal
        let isExpandedForDrag = dragCoordinator.isDragging && includeGaps
        // Open only as far as the screen is tall: at full scale a quiet day grew to twice the
        // screen and a drop needed scrolling to reach.
        let dragRate = TimelineLayoutEngine.dragPointsPerMinute(
            blocks: blocks,
            availableHeight: dragCoordinator.timelineViewportFrame.height
                - dragCoordinator.timelineContentTopPadding - 120
        )
        let layoutSlots = TimelineLayoutEngine.buildSlots(
            blocks: blocks,
            includeGaps: includeGaps,
            expandedForDrag: isExpandedForDrag,
            dragPointsPerMinute: dragRate
        )
        let slots = TimelineLayoutEngine.applyingMeasuredHeights(
            layoutSlots, measuredRowHeights, measuringGaps: !isExpandedForDrag
        )
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        // Where this day's waking hours start and end, to point out tasks planned outside them.
        let dayWindow = SpatialDragCoordinator.dayWindow(
            in: layoutSlots,
            draggedTaskID: nil,
            fallbackWake: preferences.wakeMinuteOfDay,
            fallbackSleep: preferences.sleepMinuteOfDay
        )
        let dayStart = calendar.startOfDay(for: date)
        // One lookup per render instead of a search through every task for each row.
        let tasksByID = Dictionary(allTasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        VStack(spacing: 0) {
            AllDayStripView(
                date: date,
                allDayTasks: allDayTasks,
                dragCoordinator: dragCoordinator,
                onTapTask: onTapTask,
                onToggleComplete: { task in
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                        task.toggleCompleted(on: dayKey)
                        try? modelContext.save()
                    }
                    if task.isCompleted(on: dayKey) {
                        AudioHapticEngine.shared.playCompletionFeedback()
                    } else {
                        AudioHapticEngine.shared.playSelectionTick()
                    }
                },
                onDropComplete: onDropComplete
            )

            // No clock around the whole day: each row keeps its own (RowClock), so a tick redraws
            // only the rows that contain "now", not every row of the day.
            Group {
                let appearNowMinute = Double(DayKeyFormatter.secondOfDay(from: Date(), calendar: calendar)) / 60.0
                let targetNowY: CGFloat? = isToday
                    ? TimelineLayoutEngine.yOffset(forExactMinute: appearNowMinute, in: slots)
                        .map { max(0, $0 + dragCoordinator.timelineContentTopPadding - 150) }
                    : nil

                ScrollView {
                    ZStack(alignment: .topLeading) {
                        if slots.isEmpty {
                            emptyDayCard(accent: accent)
                                .padding(.top, 24)
                                .padding(.horizontal, 20)
                        } else {
                            // Not lazy: a day has a few dozen rows at most, and a lazy stack unloads the
                            // dragged task's row once an edge scroll carries it far off screen, which
                            // ended the drag mid-scroll and dropped the task wherever it was.
                            VStack(spacing: TimelineLayoutEngine.slotSpacing) {
                                ForEach(Array(layoutSlots.enumerated()), id: \.element.id) { index, slot in
                                    Group {
                                    switch slot {
                                    case .task(let block):
                                        RowClock(
                                            isLive: isToday && !block.isCompleted,
                                            start: dayStart.addingTimeInterval(TimeInterval(block.startMinute * 60)),
                                            end: dayStart.addingTimeInterval(TimeInterval(block.endMinute * 60))
                                        ) { now in
                                            let relation = TimelineLayoutEngine.dayRelation(for: date, relativeTo: now, calendar: calendar)
                                            let nowSecond = DayKeyFormatter.secondOfDay(from: now, calendar: calendar)
                                            let nowMinute = nowSecond / 60
                                            // Back-to-back with the task above (no free-time row between): draw the
                                            // spine across the small gap, solid if that moment has passed.
                                            let followsTask: Bool = {
                                                guard index > 0, case .task = layoutSlots[index - 1] else { return false }
                                                return true
                                            }()
                                            let joinIsPast = relation == .past || (isToday && nowMinute >= block.startMinute)
                                            let modelTask = tasksByID[block.taskID]
                                            let isActiveNow = isToday && nowMinute >= block.startMinute && nowMinute < block.endMinute
                                            let progress = TimelineLayoutEngine.progressFraction(
                                                startMinute: block.startMinute,
                                                durationMinutes: block.durationMinutes,
                                                isCompleted: block.isCompleted,
                                                dayRelation: relation,
                                                secondOfDay: nowSecond
                                            )
                                            let isDragged = isTaskCurrentlyDragged(block.taskID)
                                            let subtaskEligible = dragCoordinator.canNestIntoTask(
                                                id: block.taskID,
                                                durationMinutes: block.durationMinutes,
                                                isBookendAnchor: block.isBookendAnchor
                                            )
                                            let subtaskTargeted = dragCoordinator.nestTargetTaskID == block.taskID
                                            let outsideDay: DayWindowEdge? = edgeOutsideDay(block, wake: dayWindow.wake, sleep: dayWindow.sleep)

                                            TimelineTaskCardView(
                                                block: block,
                                                task: modelTask,
                                                dayKey: dayKey,
                                                density: preferences.densityMode,
                                                isActiveNow: isActiveNow,
                                                progress: progress,
                                                isBeingDragged: isDragged,
                                                isNudgedByDrop: dragCoordinator.hoveredOccupiedTaskID == block.taskID,
                                                joinFromAbove: followsTask ? (joinIsPast ? .past : .ahead) : nil,
                                                accentColor: accent,
                                                isSubtaskDropEligible: subtaskEligible,
                                                nestPreview: subtaskTargeted ? nestPreview(tasksByID: tasksByID) : nil,
                                                nestTargets: nestTargets(for: block, among: layoutSlots),
                                                onSubtaskDropFrameChanged: { frame in
                                                    if let frame {
                                                        dragCoordinator.nestCandidateFrames[block.taskID] = NestCandidate(
                                                            frame: frame,
                                                            title: block.title
                                                        )
                                                    } else {
                                                        dragCoordinator.nestCandidateFrames.removeValue(forKey: block.taskID)
                                                    }
                                                },
                                                onNestPreviewFrameChanged: { frame in
                                                    dragCoordinator.nestPreviewFrame = frame
                                                },
                                                outsideDay: outsideDay,
                                                onNestInto: { parentID in
                                                    guard let modelTask, let parent = tasksByID[parentID] else { return }
                                                    StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                                                        TaskNesting.nest(modelTask, into: parent, on: dayKey, in: modelContext)
                                                    }
                                                    AudioHapticEngine.shared.playNudgeFeedback()
                                                },
                                                onTapCard: {
                                                    if let modelTask { onTapTask(modelTask) }
                                                },
                                                onToggleComplete: {
                                                    guard let modelTask else { return }
                                                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                                        modelTask.toggleCompleted(on: dayKey)
                                                        try? modelContext.save()
                                                    }
                                                    if modelTask.isCompleted(on: dayKey) {
                                                        AudioHapticEngine.shared.playCompletionFeedback()
                                                    } else {
                                                        AudioHapticEngine.shared.playSelectionTick()
                                                    }
                                                },
                                                onToggleSubtask: { sub in
                                                    StructMotion.run(StructMotion.crispTap, reduceMotion: reduceMotion) {
                                                        sub.isCompleted.toggle()
                                                        try? modelContext.save()
                                                    }
                                                },
                                                onStartFocus: {
                                                    if let modelTask { onFocusTask(modelTask) }
                                                },
                                                onDragChanged: { location in
                                                    guard let modelTask else { return }
                                                    if !dragCoordinator.isDragging {
                                                        dragCoordinator.beginTaskDrag(task: modelTask, at: location)
                                                    } else {
                                                        dragCoordinator.updateDrag(
                                                            to: location,
                                                            onSwitchDay: { _ in },
                                                            onOpenInbox: {}
                                                        )
                                                    }
                                                },
                                                onDragEnded: {
                                                    if let res = dragCoordinator.endDrag() {
                                                        onDropComplete(res)
                                                    } else {
                                                        dragCoordinator.cancelDrag()
                                                    }
                                                },
                                                onShiftMinutes: { delta in
                                                    guard let modelTask, !modelTask.isExternal else { return }
                                                    let current = modelTask.startMinuteOfDay ?? block.startMinute
                                                    let maxStart = max(0, 1440 - modelTask.durationMinutes)
                                                    modelTask.startMinuteOfDay = min(maxStart, max(0, current + delta))
                                                    try? modelContext.save()
                                                    AudioHapticEngine.shared.playSelectionTick()
                                                },
                                                onMoveToInbox: {
                                                    guard let modelTask, !modelTask.isExternal else { return }
                                                    modelTask.dayKey = nil
                                                    modelTask.startMinuteOfDay = nil
                                                    modelTask.isAllDay = false
                                                    try? modelContext.save()
                                                    AudioHapticEngine.shared.playSelectionTick()
                                                },
                                                onDeleteTask: {
                                                    guard let modelTask, !modelTask.isExternal else { return }
                                                    UndoCenter.shared.record("Deleted \(modelTask.title)", before: [modelTask])
                                                    if modelTask.recurrence != .none {
                                                        if !modelTask.excludedDayKeys.contains(dayKey) {
                                                            modelTask.excludedDayKeys.append(dayKey)
                                                        }
                                                    } else {
                                                        modelContext.delete(modelTask)
                                                    }
                                                    try? modelContext.save()
                                                    AudioHapticEngine.shared.playDeleteFeedback()
                                                }
                                            )
                                        }

                                    case .gap(let gap):
                                        RowClock(
                                            isLive: isToday,
                                            start: dayStart.addingTimeInterval(TimeInterval(gap.startMinute * 60)),
                                            end: dayStart.addingTimeInterval(TimeInterval((gap.startMinute + gap.durationMinutes) * 60))
                                        ) { now in
                                            let relation = TimelineLayoutEngine.dayRelation(for: date, relativeTo: now, calendar: calendar)
                                            let nowSecond = DayKeyFormatter.secondOfDay(from: now, calendar: calendar)
                                            FreeTimeGapRow(
                                                gap: gap,
                                                density: preferences.densityMode,
                                                accentColor: accent,
                                                elapsedFraction: Self.elapsedFraction(of: gap, relation: relation, nowSecond: nowSecond),
                                                nowMinute: isToday ? nowSecond / 60 : nil,
                                                showsNowTime: !dragCoordinator.isDragging,
                                                onTapGap: { onTapGap(gap) }
                                            )
                                        }
                                    }
                                    }
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                        if abs((measuredRowHeights[slot.id] ?? 0) - height) > 0.5 {
                                            measuredRowHeights[slot.id] = height
                                        }
                                    }
                                }
                            }
                            .padding(.top, dragCoordinator.timelineContentTopPadding)
                            .padding(.bottom, 120)
                            .animation(reduceMotion ? nil : StructMotion.gentle, value: isExpandedForDrag)
                        }

                        // The now marker (dot, tick, bold time) is drawn by the gap row or active card that
                        // contains "now", using that row's real height, so it lines up with the spine colour.

                        // Where a drag will land. Its own view: it follows every 5-minute step of the drag,
                        // and reading the drop target here would rebuild all of the day's rows each step.
                        DropPreviewLayer(
                            dragCoordinator: dragCoordinator,
                            slots: slots,
                            accent: accent,
                            isMinimal: preferences.densityMode == .minimal
                        )
                    }
                }
                .scrollPosition($scrollPosition)
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    geo.contentOffset.y
                } action: { _, newOffset in
                    dragCoordinator.timelineScrollOffsetY = newOffset
                    if dragCoordinator.isDragging { dragCoordinator.timelineDidScrollDuringDrag() }
                    if newOffset < -72 && !hasTriggeredPullToWeek && !dragCoordinator.isDragging {
                        hasTriggeredPullToWeek = true
                        AudioHapticEngine.shared.playSelectionTick()
                        onPullToWeek()
                    } else if newOffset > -20 {
                        hasTriggeredPullToWeek = false
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    (max(0, geo.contentSize.height + geo.contentInsets.top + geo.contentInsets.bottom
                        - geo.containerSize.height)).rounded()
                } action: { _, newMax in
                    maxScrollOffsetY = newMax
                }
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { newFrame in
                    dragCoordinator.timelineViewportFrame = newFrame
                }
                .onChange(of: slots) { _, newSlots in
                    dragCoordinator.currentSlots = newSlots
                }
                .onChange(of: isExpandedForDrag) { _, expanded in
                    // Free time opening or closing changes every row's position. Keep the minute under
                    // the finger where it is on screen by moving the scroll position with it.
                    let resting = TimelineLayoutEngine.applyingMeasuredHeights(
                        TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: true, expandedForDrag: false),
                        measuredRowHeights, measuringGaps: false
                    )
                    let open = TimelineLayoutEngine.buildSlots(
                        blocks: blocks, includeGaps: true, expandedForDrag: true, dragPointsPerMinute: dragRate
                    )
                    let (from, to) = expanded ? (resting, open) : (open, resting)
                    if expanded {
                        offsetBeforeDrag = dragCoordinator.timelineScrollOffsetY
                    } else {
                        // The gap measurements were taken while open; let them be measured afresh.
                        for case .gap(let gap) in open { measuredRowHeights[gap.id] = nil }
                        // Nothing was dropped: put the day back exactly where it was.
                        if dragCoordinator.lastDragEndedWithoutDrop, let before = offsetBeforeDrag {
                            offsetBeforeDrag = nil
                            StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                                scrollPosition.scrollTo(y: max(0, before))
                            }
                            return
                        }
                        offsetBeforeDrag = nil
                    }
                    let anchor = expanded ? dragCoordinator.minuteUnderFinger(in: from) : dragCoordinator.lastFingerMinute
                    guard let anchor,
                          let oldY = TimelineLayoutEngine.yOffset(forExactMinute: anchor, in: from),
                          let newY = TimelineLayoutEngine.yOffset(forExactMinute: anchor, in: to),
                          abs(newY - oldY) > 0.5 else { return }
                    let target = max(0, dragCoordinator.timelineScrollOffsetY + (newY - oldY))
                    StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                        scrollPosition.scrollTo(y: target)
                    }
                }
                .onChange(of: dayKey) { _, _ in
                    didAutoScrollToNow = false
                    measuredRowHeights = [:]
                }
                .onAppear {
                    dragCoordinator.currentSlots = slots
                    if isToday, !didAutoScrollToNow, let targetNowY {
                        didAutoScrollToNow = true
                        scrollPosition.scrollTo(y: targetNowY)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if isToday {
                        // Its own view and clock: it reads the scroll offset, which changes every frame
                        // of a scroll; reading it here re-rendered every row of the day on each frame.
                        TimelineView(.periodic(from: .now, by: 15)) { context in
                            let nowMinute = Double(DayKeyFormatter.secondOfDay(from: context.date, calendar: calendar)) / 60.0
                            if let liveY = TimelineLayoutEngine.yOffset(forExactMinute: nowMinute, in: slots) {
                                let targetNowY = max(0, liveY + dragCoordinator.timelineContentTopPadding - 150)
                                JumpToNowButton(
                                    dragCoordinator: dragCoordinator,
                                    liveY: liveY,
                                    targetNowY: targetNowY,
                                    maxScrollY: maxScrollOffsetY
                                ) {
                                    AudioHapticEngine.shared.playSelectionTick()
                                    StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                                        scrollPosition.scrollTo(y: targetNowY)
                                    }
                                }
                            }
                        }
                    }
                }
                // Edge scroll while dragging. A display link steps it once per screen frame and it
                // moves by speed x elapsed time, so it is even at any frame rate; the speed eases
                // toward its target rather than jumping, and the position is kept here instead of
                // read back late.
                .onChange(of: dragCoordinator.autoScrollVelocity) { _, direction in
                    if direction != 0 {
                        edgeScroll.start(at: dragCoordinator.timelineScrollOffsetY) { now in
                            stepEdgeScroll(now: now)
                        }
                    } else {
                        edgeScroll.stop()
                    }
                }
                .onDisappear { edgeScroll.stop() }
            }
        }
    }

    private func stepEdgeScroll(now: Date) {
        let target = dragCoordinator.autoScrollVelocity == 0 ? 0 : dragCoordinator.autoScrollSpeed
        guard let next = edgeScroll.step(now: now, targetSpeed: target, maxY: maxScrollOffsetY) else { return }
        scrollPosition.scrollTo(y: next)
    }

    nonisolated static func elapsedFraction(of gap: FreeTimeGap, relation: DayRelation, nowSecond: Int) -> Double {
        switch relation {
        case .past: return 1
        case .future: return 0
        case .today:
            let exactNow = Double(nowSecond) / 60.0
            guard gap.durationMinutes > 0 else { return exactNow >= Double(gap.endMinute) ? 1 : 0 }
            return min(1, max(0, (exactNow - Double(gap.startMinute)) / Double(gap.durationMinutes)))
        }
    }

    private func emptyDayCard(accent: Color) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "sun.haze.fill")
                .font(.system(size: 36))
                .foregroundStyle(accent)
            Text("Nothing planned yet")
                .structText(.headline, weight: .bold)
                .foregroundStyle(StructTheme.inkPrimary)
            Text("Tap + to add a task, or drag + onto the timeline to choose its time.")
                .structText(.subheadline)
                .foregroundStyle(StructTheme.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(StructTheme.elevatedSurface, in: .rect(cornerRadius: 24, style: .continuous))
    }

    /// What the card being held over shows as the row the dragged task would become.
    private func nestPreview(tasksByID: [UUID: PlannerTask]) -> NestPreview? {
        guard case .movingTask(let id, let title, _, _, _, _, _)? = dragCoordinator.payload else { return nil }
        let start = tasksByID[id]?.startMinuteOfDay
        return NestPreview(title: title, timeText: start.map { DayKeyFormatter.formatTime(minuteOfDay: $0) })
    }

    /// The other tasks on this day that `block` could go inside, for its VoiceOver actions.
    private func edgeOutsideDay(_ block: TimelineRenderBlock, wake: Int, sleep: Int) -> DayWindowEdge? {
        guard !block.isBookendAnchor else { return nil }
        return SpatialDragCoordinator.outsideDay(
            startMinute: block.startMinute,
            durationMinutes: block.durationMinutes,
            wakeMinute: wake,
            sleepMinute: sleep
        )
    }

    private func nestTargets(for block: TimelineRenderBlock, among slots: [TimelineSlot]) -> [NestTarget] {
        guard !block.isBookendAnchor else { return [] }
        return slots.compactMap { slot in
            guard case .task(let parent) = slot,
                  TaskNesting.canNest(
                      childID: block.taskID,
                      childDuration: block.durationMinutes,
                      parentID: parent.taskID,
                      parentDuration: parent.durationMinutes,
                      parentIsBookend: parent.isBookendAnchor
                  ) else { return nil }
            return NestTarget(id: parent.taskID, title: parent.title)
        }
    }

    private func isTaskCurrentlyDragged(_ id: UUID) -> Bool {
        if case .movingTask(let draggedID, _, _, _, _, _, _) = dragCoordinator.payload {
            return draggedID == id
        }
        return false
    }
}

/// Offers "Now" only while the live time line is scrolled out of view.
private struct JumpToNowButton: View {
    let dragCoordinator: SpatialDragCoordinator
    let liveY: CGFloat
    let targetNowY: CGFloat
    /// The furthest the timeline scrolls; the button is no use when it can't move towards "now".
    let maxScrollY: CGFloat
    let action: () -> Void

    var body: some View {
        let scrollY = dragCoordinator.timelineScrollOffsetY
        let lineY = liveY + dragCoordinator.timelineContentTopPadding
        let viewportHeight = dragCoordinator.timelineViewportFrame.height
        let isVisible = viewportHeight <= 0
            || (lineY >= scrollY + 24 && lineY <= scrollY + viewportHeight - 120)
        // Late at night "now" sits at the very end, behind the tab bar's clearance, on a day short
        // enough to fit the screen: there is nowhere to scroll to, so don't offer it.
        let canScrollToIt = lineY < scrollY + 24 ? scrollY > 1 : scrollY < maxScrollY - 1
        if !isVisible && canScrollToIt {
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(systemName: scrollY > targetNowY ? "arrow.up" : "arrow.down")
                        .accessibilityHidden(true)
                        .font(.system(size: 11, weight: .bold))
                    Text("Now")
                        .structText(.caption, weight: .bold)
                }
                .foregroundStyle(StructTheme.liveIndicator.readable())
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .adaptiveGlass(in: Capsule(), interactive: true)
                .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .padding(.leading, 18)
            .padding(.bottom, 92)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
            .accessibilityLabel("Jump to current time")
        }
    }
}

/// The edge scroll's own position and speed between frames.
@MainActor
final class EdgeScrollState {
    private(set) var y: CGFloat = 0
    private(set) var speed: CGFloat = 0
    private var last: Date?
    private var link: CADisplayLink?
    private var onFrame: ((Date) -> Void)?

    /// Starts stepping once per screen frame from `offset`. Already running: keeps its position
    /// and speed (the direction changed), and only takes the new callback.
    func start(at offset: CGFloat, onFrame: ((Date) -> Void)? = nil) {
        self.onFrame = onFrame
        guard link == nil else { return }
        y = max(0, offset)
        speed = 0
        last = nil
        guard onFrame != nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        onFrame = nil
    }

    @objc private func tick() {
        onFrame?(Date())
    }

    /// Advances one frame. Returns the new offset, or nil when it didn't move (first frame, or
    /// already at the top or bottom).
    func step(now: Date, targetSpeed: CGFloat, maxY: CGFloat) -> CGFloat? {
        defer { last = now }
        guard let last else { return nil }
        let dt = CGFloat(min(0.05, max(0, now.timeIntervalSince(last))))
        speed += (targetSpeed - speed) * min(1, dt * 9)
        let next = min(max(0, y + speed * dt), max(0, maxY))
        guard abs(next - y) > 0.01 else { return nil }
        y = next
        return next
    }
}
