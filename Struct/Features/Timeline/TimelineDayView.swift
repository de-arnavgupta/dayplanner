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
    @State private var currentScrollY: CGFloat = 0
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
        let layoutSlots = TimelineLayoutEngine.buildSlots(
            blocks: blocks,
            includeGaps: preferences.densityMode != .minimal
        )
        let slots = TimelineLayoutEngine.applyingMeasuredHeights(layoutSlots, measuredRowHeights)
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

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

            TimelineView(.periodic(from: .now, by: 15)) { context in
                let relation = TimelineLayoutEngine.dayRelation(for: date, relativeTo: context.date, calendar: calendar)
                let nowSecond = DayKeyFormatter.secondOfDay(from: context.date, calendar: calendar)
                let nowMinute = DayKeyFormatter.minuteOfDay(from: context.date, calendar: calendar)
                let exactNowMinute = Double(nowSecond) / 60.0
                let liveY = isToday ? TimelineLayoutEngine.yOffset(forExactMinute: exactNowMinute, in: slots) : nil
                let targetNowY: CGFloat? = liveY.map { max(0, $0 + dragCoordinator.timelineContentTopPadding - 150) }

                ScrollView {
                    ZStack(alignment: .topLeading) {
                        if slots.isEmpty {
                            emptyDayCard(accent: accent)
                                .padding(.top, 24)
                                .padding(.horizontal, 20)
                        } else {
                            LazyVStack(spacing: TimelineLayoutEngine.slotSpacing) {
                                ForEach(Array(layoutSlots.enumerated()), id: \.element.id) { index, slot in
                                    Group {
                                    switch slot {
                                    case .task(let block):
                                        // Back-to-back with the task above (no free-time row between): draw the
                                        // spine across the small gap, solid if that moment has passed.
                                        let followsTask: Bool = {
                                            guard index > 0, case .task = layoutSlots[index - 1] else { return false }
                                            return true
                                        }()
                                        let joinIsPast = relation == .past || (isToday && nowMinute >= block.startMinute)
                                        let modelTask = allTasks.first { $0.id == block.taskID }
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
                                        let subtaskTargeted: Bool = {
                                            if case .nestAsSubtask(let parentID, _) = dragCoordinator.currentTarget {
                                                return parentID == block.taskID
                                            }
                                            return false
                                        }()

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
                                            isSubtaskDropTargeted: subtaskTargeted,
                                            onSubtaskDropFrameChanged: { frame in
                                                if let frame {
                                                    dragCoordinator.subtaskDropFrames[block.taskID] = SubtaskDropZone(
                                                        frame: frame,
                                                        title: block.title
                                                    )
                                                } else {
                                                    dragCoordinator.subtaskDropFrames.removeValue(forKey: block.taskID)
                                                }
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
                                                if modelTask.recurrence != .none {
                                                    if !modelTask.excludedDayKeys.contains(dayKey) {
                                                        modelTask.excludedDayKeys.append(dayKey)
                                                    }
                                                } else {
                                                    modelContext.delete(modelTask)
                                                }
                                                try? modelContext.save()
                                                AudioHapticEngine.shared.playCompletionFeedback()
                                            }
                                        )

                                    case .gap(let gap):
                                        FreeTimeGapRow(
                                            gap: gap,
                                            density: preferences.densityMode,
                                            accentColor: accent,
                                            elapsedFraction: Self.elapsedFraction(of: gap, relation: relation, nowSecond: nowSecond),
                                            nowMinute: isToday ? nowMinute : nil,
                                            showsNowTime: !dragCoordinator.isDragging,
                                            onTapGap: { onTapGap(gap) }
                                        )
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
                        }

                        // The now marker (dot, tick, bold time) is drawn by the gap row or active card that
                        // contains "now", using that row's real height, so it lines up with the spine colour.

                        // Live Drag Drop Insertion Indicator (continuous glide + solid logo circle)
                        if case .timeline(let snappedMinute) = dragCoordinator.currentTarget {
                            let snappedY = TimelineLayoutEngine.yOffset(forStartMinute: snappedMinute, in: slots).map {
                                $0 + dragCoordinator.timelineContentTopPadding
                            } ?? dragCoordinator.timelineContentTopPadding
                            // Draw the marker exactly where the task will land (the snapped minute),
                            // so what the user sees is what they get on release.
                            let previewDuration = max(15, dragCoordinator.draggedTaskDurationMinutes ?? 15)
                            let endY = TimelineLayoutEngine.yOffset(forMinute: min(1440, snappedMinute + previewDuration), in: slots).map {
                                $0 + dragCoordinator.timelineContentTopPadding
                            } ?? snappedY
                            dropPreviewIndicator(
                                yOffset: snappedY,
                                endYOffset: endY,
                                minute: snappedMinute,
                                accent: accent
                            )
                        }
                    }
                }
                .scrollPosition($scrollPosition)
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    geo.contentOffset.y
                } action: { _, newOffset in
                    currentScrollY = newOffset
                    dragCoordinator.timelineScrollOffsetY = newOffset
                    if newOffset < -72 && !hasTriggeredPullToWeek && !dragCoordinator.isDragging {
                        hasTriggeredPullToWeek = true
                        AudioHapticEngine.shared.playSelectionTick()
                        onPullToWeek()
                    } else if newOffset > -20 {
                        hasTriggeredPullToWeek = false
                    }
                }
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { newFrame in
                    dragCoordinator.timelineViewportFrame = newFrame
                }
                .onChange(of: slots) { _, newSlots in
                    dragCoordinator.currentSlots = newSlots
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
                    if isToday, let liveY, let targetNowY, !isNowLineVisible(liveY: liveY) {
                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                                scrollPosition.scrollTo(y: targetNowY)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: currentScrollY > targetNowY ? "arrow.up" : "arrow.down")
                                    .accessibilityHidden(true)
                                    .font(.system(size: 11, weight: .bold))
                                Text("Now")
                                    .structText(.caption, weight: .bold)
                            }
                            .foregroundStyle(StructTheme.liveIndicator)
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
                .task(id: dragCoordinator.autoScrollVelocity) {
                    let velocity = dragCoordinator.autoScrollVelocity
                    guard velocity != 0 else { return }
                    while !Task.isCancelled {
                        let nextY = max(0, dragCoordinator.timelineScrollOffsetY + velocity)
                        scrollPosition.scrollTo(y: nextY)
                        try? await Task.sleep(for: .milliseconds(32))
                    }
                }
            }
        }
    }

    /// Only offer "Now" when the live time line is scrolled out of view.
    private func isNowLineVisible(liveY: CGFloat) -> Bool {
        let lineY = liveY + dragCoordinator.timelineContentTopPadding
        let viewportHeight = dragCoordinator.timelineViewportFrame.height
        guard viewportHeight > 0 else { return true }
        return lineY >= currentScrollY + 24 && lineY <= currentScrollY + viewportHeight - 120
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

    /// Where a drag will land, drawn on the spine itself (one timeline, nothing beside it): the task's
    /// icon sits on the spine at its start, with its time and title in a capsule; a dashed outline as
    /// long as the task hangs from it; and the start and end times are bold in the time column.
    private func dropPreviewIndicator(yOffset: CGFloat, endYOffset: CGFloat, minute: Int, accent: Color) -> some View {
        let isMinimal = preferences.densityMode == .minimal
        let duration = max(15, dragCoordinator.draggedTaskDurationMinutes ?? 15)
        let endMinute = min(1440, minute + duration)
        let payload = dragCoordinator.payload
        let payloadIcon = payload?.iconName ?? "plus"
        let payloadTitle = payload?.displayTitle ?? "New Task"
        let payloadAccent = payload.map { TaskColorStyle(token: $0.colorToken).badgeColor } ?? accent
        let outlineHeight = max(40, endYOffset - yOffset)
        // The spine column starts after the time column (46pt + 8pt), as in the task rows.
        let spineColumnX: CGFloat = isMinimal ? 0 : 54

        return ZStack(alignment: .topLeading) {
            if !isMinimal {
                dragGutterTime(minute, color: payloadAccent)
                    .offset(y: -8)
                if outlineHeight >= 32 {
                    dragGutterTime(endMinute, color: payloadAccent)
                        .offset(y: outlineHeight - 8)
                }
            }

            Capsule()
                .strokeBorder(payloadAccent.opacity(0.9), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                .background(Capsule().fill(payloadAccent.opacity(0.10)))
                .frame(width: 40, height: outlineHeight)
                .offset(x: spineColumnX + 2)

            HStack(spacing: 10) {
                ZStack(alignment: .topTrailing) {
                    Circle()
                        .fill(payloadAccent)
                        .frame(width: 40, height: 40)
                        .overlay {
                            Image(systemName: payloadIcon)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    if dragCoordinator.isDraggingFAB {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white, StructTheme.energyRecharge)
                            .offset(x: 3, y: -3)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(DayKeyFormatter.formatTime(minuteOfDay: minute))–\(DayKeyFormatter.formatTime(minuteOfDay: endMinute)) (\(DayKeyFormatter.formatDuration(minutes: duration)))")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(StructTheme.inkSecondary)
                    Text(payloadTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(StructTheme.inkPrimary)
                    if let edge = dragCoordinator.dayWindowEdge {
                        Label(
                            edge == .sleep
                                ? "Bedtime \(DayKeyFormatter.formatTime(minuteOfDay: preferences.sleepMinuteOfDay))"
                                : "Wake-up \(DayKeyFormatter.formatTime(minuteOfDay: preferences.wakeMinuteOfDay))",
                            systemImage: edge == .sleep ? "moon.fill" : "sunrise.fill"
                        )
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(payloadAccent)
                        .transition(.opacity)
                        .accessibilityLabel(edge == .sleep ? "Held at bedtime" : "Held at wake-up")
                    }
                }
                .lineLimit(1)
                .fixedSize()
                .padding(.trailing, 16)
            }
            .background(StructTheme.elevatedSurface, in: .capsule)
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .offset(x: spineColumnX + 2)
        }
        .padding(.leading, isMinimal ? 10 : 8)
        .offset(y: yOffset)
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: minute)
        .animation(reduceMotion ? nil : StructMotion.snappy, value: dragCoordinator.dayWindowEdge)
        .allowsHitTesting(false)
    }

    /// A drag's start or end time, bold italic in the time column, covering the row label under it.
    private func dragGutterTime(_ minute: Int, color: Color) -> some View {
        Text(DayKeyFormatter.formatTime(minuteOfDay: minute))
            .font(.caption.weight(.bold).italic().monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background(StructTheme.paperCanvas, in: .rect(cornerRadius: 4))
            .frame(width: 46, alignment: .trailing)
    }

    private func emptyDayCard(accent: Color) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "sun.haze.fill")
                .font(.system(size: 36))
                .foregroundStyle(accent)
            Text("A clean, calm day")
                .structText(.headline, weight: .bold)
                .foregroundStyle(StructTheme.inkPrimary)
            Text("Tap or drag the + button below directly into this space to add your first block.")
                .structText(.subheadline)
                .foregroundStyle(StructTheme.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(StructTheme.elevatedSurface, in: .rect(cornerRadius: 24, style: .continuous))
    }

    private func isTaskCurrentlyDragged(_ id: UUID) -> Bool {
        if case .movingTask(let draggedID, _, _, _, _, _, _) = dragCoordinator.payload {
            return draggedID == id
        }
        return false
    }
}
