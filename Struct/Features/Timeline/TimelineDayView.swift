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

    private var preferences: AppPreferences { .shared }
    private var calendar: Calendar { .current }

    var body: some View {
        let dayKey = DayKeyFormatter.string(from: date, calendar: calendar)
        let isToday = calendar.isDateInToday(date)
        let allDayTasks = allTasks
            .filter { $0.isAllDay && $0.occurs(on: date, calendar: calendar) }
            .sorted { $0.allDayOrder < $1.allDayOrder }
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: date, calendar: calendar)
        let slots = TimelineLayoutEngine.buildSlots(
            blocks: blocks,
            includeGaps: preferences.densityMode != .minimal
        )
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
                                ForEach(slots) { slot in
                                    switch slot {
                                    case .task(let block):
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
                                            onTapGap: { onTapGap(gap) }
                                        )
                                    }
                                }
                            }
                            .padding(.top, dragCoordinator.timelineContentTopPadding)
                            .padding(.bottom, 120)
                        }

                        // Live Current-Time Line (Today only)
                        if let liveY {
                            currentTimeIndicator(yOffset: liveY + dragCoordinator.timelineContentTopPadding)
                                .zIndex(2)
                        }

                        // Live Drag Drop Insertion Line
                        if case .timeline(let snappedMinute) = dragCoordinator.currentTarget,
                           let previewY = TimelineLayoutEngine.yOffset(forMinute: snappedMinute, in: slots) {
                            dropPreviewIndicator(
                                yOffset: previewY + dragCoordinator.timelineContentTopPadding,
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
                    proxy.frame(in: .named("plannerRoot"))
                } action: { newFrame in
                    dragCoordinator.timelineViewportFrame = newFrame
                }
                .onChange(of: slots) { _, newSlots in
                    dragCoordinator.currentSlots = newSlots
                }
                .onChange(of: dayKey) { _, _ in
                    didAutoScrollToNow = false
                }
                .onAppear {
                    dragCoordinator.currentSlots = slots
                    if isToday, !didAutoScrollToNow, let targetNowY {
                        didAutoScrollToNow = true
                        scrollPosition.scrollTo(y: targetNowY)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if isToday, let targetNowY, abs(currentScrollY - targetNowY) > 220 {
                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                                scrollPosition.scrollTo(y: targetNowY)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: currentScrollY > targetNowY ? "arrow.up" : "arrow.down")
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

    private func currentTimeIndicator(yOffset: CGFloat) -> some View {
        let leadingX: CGFloat = preferences.densityMode == .minimal ? 29 : 87
        return HStack(spacing: 0) {
            Spacer().frame(width: leadingX)
            Circle()
                .fill(StructTheme.liveIndicator)
                .frame(width: 10, height: 10)
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [StructTheme.liveIndicator.opacity(0.55), StructTheme.liveIndicator.opacity(0.06)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1.5)
        }
        .padding(.trailing, 18)
        .offset(y: max(4, yOffset - 5))
        .allowsHitTesting(false)
    }

    private func dropPreviewIndicator(yOffset: CGFloat, minute: Int, accent: Color) -> some View {
        let isMinimal = preferences.densityMode == .minimal
        let leadingTimestampWidth: CGFloat = isMinimal ? 0 : 48
        let duration = max(15, dragCoordinator.draggedTaskDurationMinutes ?? 15)
        let ghostHeight = TimelineLayoutEngine.cardHeight(
            durationMinutes: duration,
            visibleSubtasksCount: 0
        )

        return HStack(alignment: .top, spacing: 10) {
            if !isMinimal {
                Text(DayKeyFormatter.formatTime(minuteOfDay: minute))
                    .structText(.caption2, weight: .bold, monospacedDigits: true)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(accent, in: .capsule)
                    .frame(width: leadingTimestampWidth, alignment: .trailing)
            }

            // Duration-sized spine & card ghost preview
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(accent.opacity(0.28))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(accent.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    )
                    .frame(width: 44, height: ghostHeight)

                VStack(alignment: .leading, spacing: 4) {
                    Text(DayKeyFormatter.formatTime(minuteOfDay: minute))
                        .structText(.caption, weight: .bold, monospacedDigits: true)
                        .foregroundStyle(accent)
                    Text(DayKeyFormatter.formatDuration(minutes: duration))
                        .structText(.caption2, weight: .medium, monospacedDigits: true)
                        .foregroundStyle(StructTheme.inkSecondary)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: ghostHeight, alignment: .topLeading)
                .background(
                    accent.opacity(0.10),
                    in: .rect(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.25, dash: [5, 4]))
                )
            }
        }
        .padding(.leading, isMinimal ? 10 : 8)
        .padding(.trailing, 16)
        .offset(y: max(6, yOffset))
        .allowsHitTesting(false)
        .animation(StructMotion.snappy, value: yOffset)
        .animation(StructMotion.snappy, value: ghostHeight)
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
