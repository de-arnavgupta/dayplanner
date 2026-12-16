import SwiftUI

/// The drop preview drawn over the timeline while dragging (see `dropPreviewIndicator`).
struct DropPreviewLayer: View {
    let dragCoordinator: SpatialDragCoordinator
    let slots: [TimelineSlot]
    let accent: Color
    let isMinimal: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var preferences: AppPreferences { .shared }

    var body: some View {
        if case .timeline(let snappedMinute) = dragCoordinator.currentTarget {
            // Drawn exactly where the task will land (the snapped minute): what you see is what you get.
            let snappedY = TimelineLayoutEngine.yOffset(forStartMinute: snappedMinute, in: slots).map {
                $0 + dragCoordinator.timelineContentTopPadding
            } ?? dragCoordinator.timelineContentTopPadding
            let previewDuration = max(15, dragCoordinator.draggedTaskDurationMinutes ?? 15)
            let endY = TimelineLayoutEngine.yOffset(forMinute: min(1440, snappedMinute + previewDuration), in: slots).map {
                $0 + dragCoordinator.timelineContentTopPadding
            } ?? snappedY
            dropPreviewIndicator(yOffset: snappedY, endYOffset: endY, minute: snappedMinute, accent: accent)
        }
    }

    /// Where a drag will land, drawn on the spine itself (one timeline, nothing beside it): the task's
    /// icon sits on the spine at its start, with its time and title in a capsule; a dashed outline as
    /// long as the task hangs from it; and the start and end times are bold in the time column.
    private func dropPreviewIndicator(yOffset: CGFloat, endYOffset: CGFloat, minute: Int, accent: Color) -> some View {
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
                                ? "Bedtime \(DayKeyFormatter.formatTime(minuteOfDay: dragCoordinator.dayWindow.sleep % 1440))"
                                : "Wake-up \(DayKeyFormatter.formatTime(minuteOfDay: dragCoordinator.dayWindow.wake))",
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
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background(StructTheme.paperCanvas, in: .rect(cornerRadius: 4))
            .frame(width: 46, alignment: .trailing)
            .railTextSize()
    }

}
