import SwiftUI

struct TimelineTaskCardView: View {
    let block: TimelineRenderBlock
    let task: PlannerTask?
    let dayKey: String
    let density: TimelineDensityMode
    let isActiveNow: Bool
    let progress: Double
    let isBeingDragged: Bool
    var isSubtaskDropEligible: Bool = false
    var isSubtaskDropTargeted: Bool = false
    var onSubtaskDropFrameChanged: (CGRect?) -> Void = { _ in }
    let onTapCard: () -> Void
    let onToggleComplete: () -> Void
    let onToggleSubtask: (TaskSubtask) -> Void
    let onStartFocus: () -> Void
    let onDragChanged: (CGPoint) -> Void
    let onDragEnded: () -> Void
    var onShiftMinutes: (Int) -> Void = { _ in }
    var onMoveToInbox: () -> Void = {}
    var onDeleteTask: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPressed = false
    @State private var isLiftedForDrag = false
    @State private var measuredCardHeight: CGFloat = 0
    @State private var cardGlobalFrame: CGRect = .zero
    @State private var areSubtasksExpanded = false

    var body: some View {
        let style = TaskColorStyle(token: block.colorToken)
        let subtasks = task?.sortedSubtasks ?? []
        let clampedProgress = max(0.0, min(1.0, progress))
        let pillHeight = max(block.height, measuredCardHeight)

        HStack(alignment: .top, spacing: 0) {
            // Left Timestamp Column (hidden in Minimal mode)
            if density != .minimal {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute))
                        .structText(.caption2, weight: isActiveNow ? .bold : .medium, monospacedDigits: true)
                        .foregroundStyle(isActiveNow ? StructTheme.liveIndicator : StructTheme.inkTertiary)

                    if block.durationMinutes >= 45 && !block.isBookendAnchor {
                        Spacer(minLength: 4)
                        Text(DayKeyFormatter.formatTime(minuteOfDay: block.endMinute))
                            .structText(.caption2, weight: .medium, monospacedDigits: true)
                            .foregroundStyle(StructTheme.inkTertiary)
                    }
                }
                .frame(width: 46, height: pillHeight, alignment: .topTrailing)
                .padding(.vertical, 4)
                .padding(.trailing, 8)
            }

            // Vertical Spine + Elongated Progress Pill
            elongatedSpinePill(
                style: style,
                height: pillHeight,
                progress: clampedProgress
            )
            .frame(width: 44, height: pillHeight)
            .padding(.trailing, 10)

            // Boxless Structured Task Row
            VStack(alignment: .leading, spacing: 6) {
                if block.isOverlapping && !block.isCompleted {
                    Label("Tasks are overlapping", systemImage: "exclamationmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StructTheme.liveIndicator)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(StructTheme.liveIndicator.opacity(0.14), in: .capsule)
                }

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(captionLine(clampedProgress: clampedProgress))
                                .structText(.caption, weight: .medium, monospacedDigits: true)
                                .foregroundStyle(isActiveNow ? StructTheme.liveIndicator : StructTheme.inkSecondary)

                            if block.isExternal {
                                Image(systemName: "calendar.badge.clock")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(StructTheme.inkTertiary)
                            }

                            if block.energyImpact != .neutral {
                                HStack(spacing: 2) {
                                    Text(block.energyPoints > 0 ? "-\(block.energyPoints)" : "+\(abs(block.energyPoints))")
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 8, weight: .bold))
                                }
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(block.energyPoints > 0 ? StructTheme.liveIndicator : StructTheme.energyRecharge)
                            }
                        }

                        Text(block.title)
                            .structText(.body, weight: .semibold)
                            .foregroundStyle(block.isCompleted ? StructTheme.inkSecondary : StructTheme.inkPrimary)
                            .overlay(alignment: .leading) {
                                GeometryReader { geo in
                                    Rectangle()
                                        .fill(StructTheme.inkSecondary)
                                        .frame(height: 1.5)
                                        .frame(width: block.isCompleted ? geo.size.width : 0)
                                        .offset(y: geo.size.height * 0.52)
                                        .animation(reduceMotion ? .none : StructMotion.snappy, value: block.isCompleted)
                                }
                            }
                            .lineLimit(2)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 8) {
                        if !block.isCompleted && !block.isBookendAnchor && isActiveNow {
                            Button {
                                AudioHapticEngine.shared.playSelectionTick()
                                onStartFocus()
                            } label: {
                                Image(systemName: "timer")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(style.badgeColor)
                                    .frame(width: 26, height: 26)
                                    .background(style.badgeColor.opacity(0.14), in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Focus on \(block.title)")
                        }

                        Button {
                            onToggleComplete()
                        } label: {
                            ZStack {
                                Circle()
                                    .strokeBorder(
                                        block.isCompleted ? style.badgeColor : style.badgeColor.opacity(0.75),
                                        lineWidth: 1.8
                                    )
                                    .background(
                                        Circle().fill(block.isCompleted ? style.badgeColor : Color.clear)
                                    )
                                    .frame(width: 24, height: 24)

                                if block.isCompleted {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white)
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                            .scaleEffect(block.isCompleted ? 1.0 : 0.96)
                            .animation(reduceMotion ? .none : StructMotion.bouncy, value: block.isCompleted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(block.isCompleted ? "Mark \(block.title) incomplete" : "Mark \(block.title) complete")
                    }
                }

                // Collapsible Inline Subtasks (0/5 > pill matching Structured)
                if !subtasks.isEmpty && density != .minimal {
                    let completedCount = subtasks.filter(\.isCompleted).count
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                areSubtasksExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checklist")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("\(completedCount)/\(subtasks.count)")
                                    .structText(.caption2, weight: .semibold, monospacedDigits: true)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .rotationEffect(.degrees(areSubtasksExpanded ? 90 : 0))
                            }
                            .foregroundStyle(StructTheme.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(StructTheme.secondarySurface.opacity(0.85), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(areSubtasksExpanded ? "Collapse \(subtasks.count) subtasks" : "Expand \(subtasks.count) subtasks, \(completedCount) completed")

                        if areSubtasksExpanded {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(subtasks) { sub in
                                    Button {
                                        AudioHapticEngine.shared.playSubtaskToggleFeedback()
                                        onToggleSubtask(sub)
                                    } label: {
                                        HStack(spacing: 7) {
                                            Image(systemName: sub.isCompleted ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(sub.isCompleted ? style.badgeColor : StructTheme.inkTertiary)
                                            Text(sub.title)
                                                .structText(.caption, weight: .medium)
                                                .foregroundStyle(sub.isCompleted ? StructTheme.inkTertiary : StructTheme.inkPrimary)
                                                .strikethrough(sub.isCompleted, color: StructTheme.inkTertiary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: block.height, alignment: .center)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                if abs(measuredCardHeight - newHeight) > 0.5 {
                    measuredCardHeight = newHeight
                }
            }
            .background {
                if isSubtaskDropTargeted {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(style.badgeColor.opacity(0.14))
                } else {
                    Color.clear
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isSubtaskDropTargeted ? style.badgeColor : Color.clear,
                        lineWidth: isSubtaskDropTargeted ? 2 : 0
                    )
            )
            .overlay(alignment: .bottomTrailing) {
                if isSubtaskDropEligible {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.right.circle.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text(isSubtaskDropTargeted ? "Release for Subtask" : "Add as Subtask")
                            .structText(.caption2, weight: .bold)
                    }
                    .foregroundStyle(isSubtaskDropTargeted ? .white : style.badgeColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        isSubtaskDropTargeted ? style.badgeColor : StructTheme.elevatedSurface.opacity(0.95),
                        in: .capsule
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(style.badgeColor.opacity(0.55), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
                    .scaleEffect(isSubtaskDropTargeted ? 1.06 : 1.0)
                    .animation(StructMotion.snappy, value: isSubtaskDropTargeted)
                    .padding(10)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { newFrame in
                        onSubtaskDropFrameChanged(newFrame)
                    }
                    .onDisappear {
                        onSubtaskDropFrameChanged(nil)
                    }
                }
            }
            .opacity(isBeingDragged ? 0.28 : (block.isCompleted ? 0.65 : 1.0))
            .scaleEffect(isLiftedForDrag ? 1.04 : (isPressed ? 0.985 : 1.0))
            .shadow(
                color: .black.opacity(isLiftedForDrag ? 0.16 : 0),
                radius: isLiftedForDrag ? 14 : 0,
                y: isLiftedForDrag ? 8 : 0
            )
            .animation(StructMotion.crispTap, value: isPressed)
            .animation(StructMotion.bouncy, value: isLiftedForDrag)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { newFrame in
                cardGlobalFrame = newFrame
            }
            .onTapGesture {
                onTapCard()
            }
            .gesture(
                LongPressGesture(minimumDuration: 0.22)
                    .onChanged { pressing in
                        isPressed = pressing
                    }
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                    .onChanged { value in
                        isPressed = false
                        if case .second(true, let drag) = value {
                            if !isLiftedForDrag {
                                isLiftedForDrag = true
                            }
                            let resolvedLocation: CGPoint
                            if let loc = drag?.location, loc != .zero {
                                resolvedLocation = loc
                            } else {
                                resolvedLocation = CGPoint(x: cardGlobalFrame.midX, y: cardGlobalFrame.midY)
                            }
                            onDragChanged(resolvedLocation)
                        }
                    }
                    .onEnded { value in
                        isPressed = false
                        isLiftedForDrag = false
                        if case .second(true, _) = value {
                            onDragEnded()
                        }
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityHint("Tap to edit, or long-press and drag to reschedule or delete.")
            .accessibilityAction(named: block.isCompleted ? "Mark Incomplete" : "Toggle Complete") {
                onToggleComplete()
            }
            .accessibilityAction(named: "Start Focus") {
                onStartFocus()
            }
            .accessibilityAction(named: "Move +15m") {
                onShiftMinutes(15)
            }
            .accessibilityAction(named: "Move -15m") {
                onShiftMinutes(-15)
            }
            .accessibilityAction(named: "Move to Inbox") {
                onMoveToInbox()
            }
            .accessibilityAction(named: "Delete") {
                onDeleteTask()
            }
        }
        .padding(.trailing, 16)
        .padding(.leading, density == .minimal ? 10 : 8)
    }

    private func captionLine(clampedProgress: Double) -> String {
        if isActiveNow && !block.isCompleted {
            let remainingMinutes = max(1, Int(ceil(Double(block.durationMinutes) * (1.0 - clampedProgress))))
            return "\(DayKeyFormatter.formatDuration(minutes: remainingMinutes)) remaining"
        }
        if block.isBookendAnchor {
            return DayKeyFormatter.formatTime(minuteOfDay: block.startMinute)
        }
        return "\(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute))–\(DayKeyFormatter.formatTime(minuteOfDay: block.endMinute)) (\(DayKeyFormatter.formatDuration(minutes: block.durationMinutes)))"
    }

    @ViewBuilder
    private func elongatedSpinePill(
        style: TaskColorStyle,
        height: CGFloat,
        progress: Double
    ) -> some View {
        let isPartiallyActive = progress > 0.01 && progress < 0.99 && !block.isCompleted
        let filledColor = style.badgeColor.opacity(block.isCompleted ? 0.55 : 0.92)
        let remainingOpacity = style.spineRemainingOpacity(colorScheme: colorScheme)
        let symbolSize: CGFloat = height >= 96 ? 18 : 16

        ZStack {
            Rectangle()
                .fill(StructTheme.spineLine)
                .frame(width: 1.5, height: height)

            GeometryReader { geo in
                let filledHeight = geo.size.height * progress

                ZStack {
                    Capsule()
                        .fill(StructTheme.paperCanvas)

                    if isPartiallyActive {
                        Capsule()
                            .fill(style.badgeColor.opacity(remainingOpacity))

                        VStack(spacing: 0) {
                            Rectangle()
                                .fill(filledColor)
                                .frame(height: filledHeight)
                            Spacer(minLength: 0)
                        }

                        VStack(spacing: 0) {
                            Spacer().frame(height: max(0, filledHeight - 0.75))
                            Rectangle()
                                .fill(Color.white.opacity(0.7))
                                .frame(height: 1.5)
                            Spacer(minLength: 0)
                        }
                    } else {
                        Capsule()
                            .fill(filledColor)
                    }

                    Image(systemName: block.iconName)
                        .font(.system(size: symbolSize, weight: .semibold))
                        .foregroundStyle(colorScheme == .dark ? Color(red: 0.12, green: 0.11, blue: 0.11) : .white)
                }
                .clipShape(Capsule())
            }
            .frame(width: 40, height: height)
        }
    }
}
