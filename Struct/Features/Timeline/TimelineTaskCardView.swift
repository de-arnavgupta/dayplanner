import SwiftUI

/// The row a held drag shows inside the card it would drop into: what the dragged task becomes.
struct NestPreview: Equatable {
    let title: String
    let timeText: String?
}

/// Another task on the same day that this one can go inside.
struct NestTarget: Equatable, Identifiable {
    let id: UUID
    let title: String
}

struct TimelineTaskCardView: View {
    let block: TimelineRenderBlock
    let task: PlannerTask?
    let dayKey: String
    let density: TimelineDensityMode
    let isActiveNow: Bool
    let progress: Double
    let isBeingDragged: Bool
    /// A drag is hovering over this task's time: it shifts aside (or highlights, with Reduce Motion).
    var isNudgedByDrop: Bool = false
    /// Set when this task directly follows another one: the spine is drawn across the gap above it.
    var joinFromAbove: SpineJoin? = nil
    var accentColor: Color = StructTheme.liveIndicator
    var isSubtaskDropEligible: Bool = false
    /// Set while a held drag would drop into this card; the card shows the row it would become.
    var nestPreview: NestPreview? = nil
    /// Tasks this one can go inside, offered to VoiceOver.
    var nestTargets: [NestTarget] = []
    var onSubtaskDropFrameChanged: (CGRect?) -> Void = { _ in }
    var onNestPreviewFrameChanged: (CGRect) -> Void = { _ in }
    /// Set when the task sits before wake-up or after bedtime: allowed, and pointed out.
    var outsideDay: DayWindowEdge? = nil
    var onNestInto: (UUID) -> Void = { _ in }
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
    @State private var measuredCardHeight: CGFloat = 0
    @State private var areSubtasksExpanded = false

    var body: some View {
        if block.isBookendAnchor {
            dayMarker
        } else {
            taskCard
        }
    }

    /// Rise & Shine and Wind Down mark where the day starts and ends. They are not tasks to tick off,
    /// so each is a small glyph on the spine and one quiet line. Tap to edit; hold and drag to move
    /// that edge of the day.
    private var dayMarker: some View {
        let style = TaskColorStyle(token: block.colorToken)
        let height = TimelineLayoutEngine.dayMarkerHeight
        let clampedProgress = max(0.0, min(1.0, progress))
        // While the marker's half hour is running, the rail shows the current time in its place.
        let nowMinute = block.startMinute + Int(Double(block.durationMinutes) * clampedProgress)
        let timeText = DayKeyFormatter.formatTime(minuteOfDay: isActiveNow ? nowMinute : block.startMinute)

        return HStack(alignment: .center, spacing: 0) {
            if density != .minimal {
                Text(timeText)
                    .structText(.caption2, weight: isActiveNow ? .heavy : .medium, monospacedDigits: true)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(isActiveNow ? StructTheme.liveIndicator.readable() : StructTheme.inkTertiary)
                    .frame(width: 46, alignment: .trailing)
                    .railTextSize()
                    .padding(.trailing, 8)
            }

            HStack(spacing: 0) {
                Image(systemName: block.iconName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(style.badgeColor.readable())
                    .frame(width: 28, height: 28)
                    .background(StructTheme.paperCanvas, in: .circle)
                    .background(style.badgeColor.opacity(0.18), in: .circle)
                    .overlay(Circle().strokeBorder(style.badgeColor.opacity(0.4), lineWidth: 1))
                    .frame(width: 44, height: height)
                    .overlay(alignment: .top) {
                        if let joinFromAbove {
                            let reach = TimelineLayoutEngine.slotSpacing + (height - 28) / 2
                            SpineJoinLine(join: joinFromAbove, accentColor: accentColor, length: reach)
                                .offset(y: -TimelineLayoutEngine.slotSpacing)
                        }
                    }
                    .padding(.trailing, 10)

                Text(block.title)
                    .structText(.subheadline, weight: .semibold)
                    .foregroundStyle(StructTheme.inkSecondary)
                    .lineLimit(1)
                    .padding(.leading, 6)

                Spacer(minLength: 0)
            }
            .frame(height: height)
            .contentShape(Rectangle())
            .tapAndLongPressDrag(
                onTap: onTapCard,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded
            )
            .opacity(isBeingDragged ? 0.001 : 1)
            .animation(reduceMotion ? nil : StructMotion.snappy, value: isBeingDragged)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(block.title), \(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute))")
            .accessibilityHint("Marks an edge of your day. Double tap to edit.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Move 15 Minutes Earlier") { onShiftMinutes(-15) }
            .accessibilityAction(named: "Move 15 Minutes Later") { onShiftMinutes(15) }
        }
        .padding(.trailing, 16)
        .padding(.leading, density == .minimal ? 10 : 8)
    }

    @ViewBuilder
    private var taskCard: some View {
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
                        // "11:30 PM" in 12-hour regions is wider than the column; shrink, don't wrap.
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(isActiveNow ? StructTheme.liveIndicator.readable() : StructTheme.inkTertiary)
                        // The current-time label moves down this column as the task runs. Near the
                        // top or bottom it would print over these, so it takes their place.
                        .opacity(isActiveNow && pillHeight * clampedProgress < 16 ? 0 : 1)

                    if block.durationMinutes >= 45 {
                        Spacer(minLength: 4)
                        Text(DayKeyFormatter.formatTime(minuteOfDay: block.endMinute))
                            .structText(.caption2, weight: .medium, monospacedDigits: true)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(StructTheme.inkTertiary)
                            .opacity(isActiveNow && pillHeight * (1 - clampedProgress) < 20 ? 0 : 1)
                    }
                }
                .frame(width: 46, height: pillHeight, alignment: .topTrailing)
                .railTextSize()
                .padding(.vertical, 4)
                .padding(.trailing, 8)
            }

            // Unified Spine Pill + Boxless Task Content (single draggable card, zero ScrollView conflict)
            HStack(alignment: .top, spacing: 0) {
                elongatedSpinePill(
                    style: style,
                    height: pillHeight,
                    progress: clampedProgress
                )
                .frame(width: 44, height: pillHeight)
                // The card being dropped into lifts its icon to say "here".
                .scaleEffect(nestPreview != nil && !reduceMotion ? 1.06 : 1, anchor: .top)
                .animation(reduceMotion ? nil : StructMotion.bouncy, value: nestPreview != nil)
                .overlay(alignment: .top) {
                    if let joinFromAbove {
                        SpineJoinLine(join: joinFromAbove, accentColor: accentColor, length: TimelineLayoutEngine.slotSpacing + 4)
                            .offset(y: -(TimelineLayoutEngine.slotSpacing + 2))
                    }
                }
                .padding(.trailing, 10)

                VStack(alignment: .leading, spacing: 6) {
                    if block.isOverlapping && !block.isCompleted {
                        Label("Tasks are overlapping", systemImage: "exclamationmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(StructTheme.liveIndicator.readable())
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

                                if let outsideDay {
                                    Image(systemName: "moon.zzz.fill")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(StructTheme.inkTertiary)
                                        .accessibilityLabel(outsideDay == .wake ? "Before wake-up" : "After bedtime")
                                }

                                if block.energyImpact != .neutral {
                                    HStack(spacing: 2) {
                                        Text(block.energyPoints > 0 ? "-\(block.energyPoints)" : "+\(abs(block.energyPoints))")
                                        Image(systemName: "bolt.fill")
                                            .imageScale(.small)
                                    }
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle((block.energyPoints > 0 ? StructTheme.liveIndicator : StructTheme.energyRecharge).readable())
                                    // "+10" and a bolt read as noise; say what it means.
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(block.energyPoints > 0
                                        ? "Uses \(block.energyPoints) energy"
                                        : "Recharges \(abs(block.energyPoints)) energy")
                                }
                            }

                            Text(block.title)
                                .structText(.body, weight: .semibold)
                                .foregroundStyle(block.isCompleted ? StructTheme.inkSecondary : StructTheme.inkPrimary)
                                .lineLimit(2)
                                // The line is drawn by a clear copy of the title, so it crosses every
                                // line of a two-line title, and is revealed from the left, so ticking
                                // a task off strikes it through rather than switching the line on.
                                .overlay(alignment: .topLeading) {
                                    Text(block.title)
                                        .structText(.body, weight: .semibold)
                                        .foregroundStyle(.clear)
                                        .strikethrough(true, color: StructTheme.inkSecondary)
                                        .lineLimit(2)
                                        .mask(alignment: .leading) {
                                            Rectangle().scaleEffect(x: block.isCompleted ? 1 : 0, anchor: .leading)
                                        }
                                        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: block.isCompleted)
                                        .accessibilityHidden(true)
                                }
                        }

                        Spacer(minLength: 4)
                    }
                    .padding(.vertical, 8)

                    // Subtasks sit in the card's own column, so the card grows to fit them and the
                    // measured height (which the timeline layout uses) is the real one.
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
                                        .font(.caption2.weight(.semibold))
                                    Text("\(completedCount)/\(subtasks.count)")
                                        .structText(.caption2, weight: .semibold, monospacedDigits: true)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.bold))
                                        .imageScale(.small)
                                        .rotationEffect(.degrees(areSubtasksExpanded ? 90 : 0))
                                }
                                .foregroundStyle(StructTheme.inkSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(StructTheme.secondarySurface.opacity(0.85), in: .capsule)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(subtaskToggleLabel(count: subtasks.count, completed: completedCount))

                            if areSubtasksExpanded {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(subtasks) { sub in
                                        Button {
                                            AudioHapticEngine.shared.playSubtaskToggleFeedback()
                                            onToggleSubtask(sub)
                                        } label: {
                                            HStack(spacing: 7) {
                                                Image(systemName: sub.isCompleted ? "checkmark.circle.fill" : "circle")
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(sub.isCompleted ? style.badgeColor : StructTheme.inkTertiary)
                                                Text(sub.displayTitle)
                                                    .structText(.caption, weight: .medium)
                                                    .foregroundStyle(sub.isCompleted ? StructTheme.inkTertiary : StructTheme.inkPrimary)
                                                    .strikethrough(sub.isCompleted, color: StructTheme.inkTertiary)
                                                    .lineLimit(2)
                                                if let start = sub.startMinuteOfDay {
                                                    Text(DayKeyFormatter.formatTime(minuteOfDay: start))
                                                        .structText(.caption2, weight: .medium, monospacedDigits: true)
                                                        .foregroundStyle(StructTheme.inkTertiary)
                                                }
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        .padding(.bottom, 6)
                    }

                    if let nestPreview {
                        NestPreviewRow(preview: nestPreview, color: style.badgeColor)
                            .onGeometryChange(for: CGRect.self) { proxy in
                                proxy.frame(in: .global)
                            } action: { frame in
                                onNestPreviewFrameChanged(frame)
                            }
                            .padding(.bottom, 8)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.92, anchor: .topLeading)))
                    }
                }
                .animation(reduceMotion ? .easeInOut(duration: 0.16) : StructMotion.snappy, value: nestPreview)
                .padding(.leading, 6)
                .frame(maxWidth: .infinity, minHeight: block.height, alignment: .center)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { newHeight in
                    if abs(measuredCardHeight - newHeight) > 0.5 {
                        measuredCardHeight = newHeight
                    }
                }
            }
            .contentShape(Rectangle())
            // Trailing Completion & Focus Buttons + Expandable Subtasks (buttons win over the card's tap/drag)
            .overlay(alignment: .topTrailing) {
                // Both buttons carry 44pt touch areas, which already space them apart.
                HStack(spacing: 0) {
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
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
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
                        // 44pt hit area around the 24pt circle (HIG minimum touch target).
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(block.isCompleted ? "Mark \(block.title) incomplete" : "Mark \(block.title) complete")
                }
                .padding(.top, 4)
                .padding(.trailing, -4)
            }
            .background {
                // A soft wash says this card is taking the task; the row inside says how.
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(style.badgeColor.opacity(nestPreview != nil ? 0.10 : 0))
                    .padding(.horizontal, -6)
                    .animation(reduceMotion ? nil : StructMotion.snappy, value: nestPreview != nil)
            }
            // While a task is being dragged, a card it could go inside reports where it is, so holding
            // over any part of it (not a small target) can drop the task in.
            .background {
                if isSubtaskDropEligible {
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { frame in
                            onSubtaskDropFrameChanged(frame)
                        }
                        .onDisappear { onSubtaskDropFrameChanged(nil) }
                }
            }
            .contentShape(Rectangle())
            .tapAndLongPressDrag(
                onTap: onTapCard,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded
            )
            // While dragged, the task lives only in the drop preview on the spine; its old row steps aside
            // (not fully 0, so the in-flight drag gesture on it keeps tracking).
            .opacity(isBeingDragged ? 0.001 : (block.isCompleted ? 0.65 : 1.0))
            .scaleEffect(isBeingDragged ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : StructMotion.snappy, value: isBeingDragged)
            .modifier(CardAccessibility(card: self, subtasks: subtasks, progress: clampedProgress))
        }
        .overlay(alignment: .topLeading) {
            // While this task is running, the bold current time sits in the time column at the fill line.
            if isActiveNow && density != .minimal {
                let pillHeight = max(block.height, measuredCardHeight)
                let nowMinute = block.startMinute + Int(Double(block.durationMinutes) * max(0, min(1, progress)))
                NowMarker(minute: nowMinute, showsTime: true, showsDot: false)
                    .offset(y: 4 + pillHeight * max(0, min(1, progress)))
            }
        }
        .padding(.trailing, 16)
        .padding(.leading, density == .minimal ? 10 : 8)
        .background {
            if isNudgedByDrop && reduceMotion {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(style.badgeColor.opacity(0.14))
                    .padding(.horizontal, 4)
            }
        }
        .offset(y: isNudgedByDrop && !reduceMotion ? 10 : 0)
        .animation(reduceMotion ? nil : StructMotion.bouncy, value: isNudgedByDrop)
    }

    private func subtaskToggleLabel(count: Int, completed: Int) -> String {
        let noun = count == 1 ? "1 subtask" : "\(count) subtasks"
        return areSubtasksExpanded ? "Collapse \(noun)" : "Expand \(noun), \(completed) completed"
    }

    /// What VoiceOver reads for the card: "gym, 8:00 to 9:00, in progress, 25 minutes left,
    /// 1 of 3 subtasks done".
    fileprivate func spokenSummary(subtasks: [TaskSubtask], progress: Double) -> String {
        var parts = [block.title]
        if block.isBookendAnchor {
            parts.append(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute))
        } else {
            parts.append("\(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute)) to \(DayKeyFormatter.formatTime(minuteOfDay: block.endMinute))")
        }
        if block.isCompleted {
            parts.append("completed")
        } else if isActiveNow {
            let left = max(1, Int((Double(block.durationMinutes) * (1 - progress)).rounded()))
            parts.append("in progress, \(left == 1 ? "1 minute" : "\(left) minutes") left")
        }
        if block.isOverlapping && !block.isCompleted {
            parts.append("overlaps another task")
        }
        if let outsideDay {
            parts.append(outsideDay == .wake ? "before wake-up" : "after bedtime")
        }
        if block.energyImpact != .neutral {
            parts.append(block.energyPoints > 0
                ? "uses \(block.energyPoints) energy"
                : "recharges \(abs(block.energyPoints)) energy")
        }
        if !subtasks.isEmpty {
            let done = subtasks.filter(\.isCompleted).count
            parts.append("\(done) of \(subtasks.count == 1 ? "1 subtask" : "\(subtasks.count) subtasks") done")
        }
        if block.isExternal {
            parts.append("from your calendar")
        }
        return parts.joined(separator: ", ")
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
        // Not started yet (later today, or a future day): a tinted pill with the icon in the task's
        // colour. It fills in as the task runs, so "started" and "upcoming" read apart at a glance.
        let isUpcoming = progress <= 0.01 && !block.isCompleted
        let filledColor = style.badgeColor.opacity(block.isCompleted ? 0.55 : 0.92)
        let remainingOpacity = style.spineRemainingOpacity(colorScheme: colorScheme)
        let symbolSize: CGFloat = height >= 96 ? 18 : 16

        // No spine line behind the pill: the pill covers that span, and a completed card is dimmed with
        // .opacity, which SwiftUI applies to each layer, so a line underneath showed through the pill.
        ZStack {
            GeometryReader { geo in
                let remainingColor = style.badgeColor.opacity(remainingOpacity)
                // Soft blend band (in points) between elapsed and remaining time instead of a hard line.
                let feather = min(0.18, 22 / max(1, geo.size.height))

                ZStack {
                    Capsule()
                        .fill(StructTheme.paperCanvas)

                    if isPartiallyActive {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: filledColor, location: 0),
                                        .init(color: filledColor, location: max(0, progress - feather)),
                                        .init(color: remainingColor, location: min(1, progress + feather)),
                                        .init(color: remainingColor, location: 1)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .animation(reduceMotion ? nil : .linear(duration: 1), value: progress)
                    } else {
                        // Upcoming: the pale tint. Done or past: the full colour, which pours in
                        // from the top when the task is ticked off.
                        Capsule()
                            .fill(remainingColor)
                        Capsule()
                            .strokeBorder(style.badgeColor.opacity(0.35), lineWidth: 1)
                        Capsule()
                            .fill(filledColor)
                            .mask(alignment: .top) {
                                Rectangle().scaleEffect(y: isUpcoming ? 0 : 1, anchor: .top)
                            }
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.34), value: isUpcoming)
                    }

                    // The icon sits at the pill's middle. Until the fill passes it, it's on the pale
                    // "remaining" tint, where a white glyph nearly disappears, so use the task color there.
                    Image(systemName: block.iconName)
                        .font(.system(size: symbolSize, weight: .semibold))
                        .foregroundStyle(
                            (isPartiallyActive && progress < 0.5) || isUpcoming
                                ? style.badgeColor
                                : style.onBadgeColor(colorScheme: colorScheme)
                        )
                        .animation(reduceMotion ? nil : StructMotion.gentle, value: progress < 0.5)
                }
                .clipShape(Capsule())
            }
            .frame(width: 40, height: height)
        }
    }
}

enum SpineJoin: Equatable {
    case past
    case ahead
}

/// The short piece of spine between two tasks that meet: solid accent once that moment has passed,
/// dotted grey while it's still ahead, the same as the spine across free time.
struct SpineJoinLine: View {
    let join: SpineJoin
    let accentColor: Color
    let length: CGFloat

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 1, y: 0))
            path.addLine(to: CGPoint(x: 1, y: length))
        }
        .stroke(
            join == .past ? accentColor.opacity(0.85) : StructTheme.spineLine,
            style: join == .past
                ? StrokeStyle(lineWidth: 2, lineCap: .round)
                : StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4])
        )
        .frame(width: 2, height: length)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The card's VoiceOver element: one stop, read as a sentence, with every button's job as an action.
/// Kept out of the card's body, whose modifier chain is already long for the type checker.
private struct CardAccessibility: ViewModifier {
    let card: TimelineTaskCardView
    let subtasks: [TaskSubtask]
    let progress: Double

    func body(content: Content) -> some View {
        content
            // One VoiceOver stop per task, read as a sentence, instead of a stop for each time,
            // caption, badge and button. Everything the buttons did is an action here.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(card.spokenSummary(subtasks: subtasks, progress: progress))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the task.")
            .accessibilityAction { card.onTapCard() }
            .accessibilityAction(named: card.block.isCompleted ? "Mark Incomplete" : "Mark Complete") {
                card.onToggleComplete()
            }
            .accessibilityActions {
                ForEach(subtasks) { sub in
                    Button(sub.isCompleted ? "Uncheck \(sub.displayTitle)" : "Check \(sub.displayTitle)") {
                        card.onToggleSubtask(sub)
                    }
                }
            }
            .accessibilityAction(named: "Start Focus") {
                card.onStartFocus()
            }
            .accessibilityAction(named: "Move 15 Minutes Later") {
                card.onShiftMinutes(15)
            }
            .accessibilityAction(named: "Move 15 Minutes Earlier") {
                card.onShiftMinutes(-15)
            }
            .accessibilityAction(named: "Move to Inbox") {
                card.onMoveToInbox()
            }
            .accessibilityActions {
                ForEach(card.nestTargets) { target in
                    Button("Move Into \(target.title)") { card.onNestInto(target.id) }
                }
            }
            .accessibilityAction(named: "Delete") {
                card.onDeleteTask()
            }
    }
}

/// The dashed slot a held drag opens in its target card: the dragged task as the subtask it would become.
private struct NestPreviewRow: View {
    let preview: NestPreview
    let color: Color

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "circle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
            Text(preview.title)
                .structText(.caption, weight: .semibold)
                .foregroundStyle(StructTheme.inkPrimary)
                .lineLimit(1)
            if let timeText = preview.timeText {
                Text(timeText)
                    .structText(.caption2, weight: .medium, monospacedDigits: true)
                    .foregroundStyle(StructTheme.inkTertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(color.opacity(0.12), in: .capsule)
        .overlay(
            Capsule().strokeBorder(color.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .accessibilityHidden(true)
    }
}
