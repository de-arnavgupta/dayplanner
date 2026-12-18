import SwiftUI

/// The floating copy of a dragged task (or the + button) under the finger, with a label saying what a
/// drop here will do. Kept out of RootShellView so following the finger re-renders only this view.
struct DragGhostOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let dragCoordinator: SpatialDragCoordinator

    private var isOverTimeline: Bool {
        if case .timeline = dragCoordinator.currentTarget { return true }
        return false
    }

    private struct DropLabel {
        let text: String
        let color: Color
        var isTime = false
    }

    /// What dropping here would do, and the colour that says it, or nothing over empty space.
    private func dropLabel(accent: Color) -> DropLabel? {
        switch dragCoordinator.currentTarget {
        case .timeline(let minute):
            return DropLabel(text: DayKeyFormatter.formatTime(minuteOfDay: minute), color: PlannerTheme.liveIndicator, isTime: true)
        case .allDay:
            return DropLabel(text: "Drop for All-Day", color: accent)
        case .completeInboxTask:
            return DropLabel(text: "Mark Complete", color: PlannerTheme.energyRecharge)
        default:
            break
        }
        if dragCoordinator.isHoveringPlusHome {
            return DropLabel(text: "Release to Cancel", color: PlannerTheme.energyNeutral)
        }
        // Holding over a tab opens that screen; that outranks the remaining targets.
        // The + over the bar opens nothing: it adds to the Inbox when let go.
        if dragCoordinator.isHoveringInboxTab, dragCoordinator.payload == .creatingFromFAB {
            return DropLabel(text: "Add to Inbox", color: accent)
        }
        if dragCoordinator.isHoveringTimelineTab || dragCoordinator.isHoveringInboxTab {
            return DropLabel(text: dragCoordinator.isHoveringInboxTab ? "Opening Inbox…" : "Opening Today…", color: accent)
        }
        switch dragCoordinator.currentTarget {
        case .inbox:
            let isNew = dragCoordinator.payload == .creatingFromFAB
            return DropLabel(text: isNew ? "Add to Inbox" : "Move to Inbox", color: accent)
        case .trash:
            return DropLabel(text: "Release to Delete", color: PlannerTheme.destructiveRed)
        default:
            return nil
        }
    }

    var body: some View {
        ZStack {
            draggingGhost
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var draggingGhost: some View {
        if let payload = dragCoordinator.payload {
            let style = TaskColorStyle(token: payload.colorToken)
            VStack(spacing: 6) {
                if let label = dropLabel(accent: style.badgeColor) {
                    Text(label.text)
                        .plannerText(.caption, weight: .bold, monospacedDigits: label.isTime)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(label.color.fillUnderWhite, in: .capsule)
                        // The words change as the finger moves; crossfade rather than flash.
                        .contentTransition(.opacity)
                        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: label.text)
                }

                if case .creatingFromFAB = payload {
                    ZStack(alignment: .topTrailing) {
                        Circle()
                            .fill(style.badgeColor.opacity(0.92))
                            .frame(width: 52, height: 52)
                            .overlay {
                                Image(systemName: "plus")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                            .shadow(color: style.badgeColor.opacity(0.35), radius: 12, y: 4)

                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white, PlannerTheme.energyRecharge)
                            .offset(x: 4, y: -4)
                            .opacity(dragCoordinator.isHoveringPlusHome ? 0 : 1)
                    }
                    .scaleEffect(dragCoordinator.isHoveringPlusHome ? 0.8 : 1)
                    .opacity(dragCoordinator.isHoveringPlusHome ? 0.7 : 1)
                    .animation(reduceMotion ? nil : PlannerMotion.snappy, value: dragCoordinator.isHoveringPlusHome)
                } else {
                    ZStack {
                        Circle()
                            .fill(style.badgeColor)
                            .frame(width: 52, height: 52)
                            .shadow(
                                color: style.badgeColor.opacity(0.38),
                                radius: 14,
                                y: 6
                            )

                        Image(systemName: payload.iconName)
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .scaleEffect(dragCoordinator.isHoveringTrash ? 0.82 : 1.08)
                    .opacity(dragCoordinator.isHoveringTrash ? 0.78 : 0.98)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .position(
                x: dragCoordinator.dragLocation.x - dragCoordinator.rootGlobalFrame.minX,
                y: max(60, (dragCoordinator.dragLocation.y - dragCoordinator.rootGlobalFrame.minY) - SpatialDragCoordinator.ghostLift)
            )
            // Over the timeline the inline drop marker already shows the icon at the landing time;
            // hiding the floating copy avoids two competing targets.
            .opacity(isOverTimeline ? 0 : 1)
            .animation(reduceMotion ? nil : PlannerMotion.snappy, value: dragCoordinator.isHoveringTrash)
        }
    }
}
