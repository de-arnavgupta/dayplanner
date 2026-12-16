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

    var body: some View {
        if let payload = dragCoordinator.payload {
            let style = TaskColorStyle(token: payload.colorToken)
            VStack(spacing: 6) {
                if case .timeline(let minute) = dragCoordinator.currentTarget {
                    Text(DayKeyFormatter.formatTime(minuteOfDay: minute))
                        .structText(.caption, weight: .bold, monospacedDigits: true)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(StructTheme.liveIndicator, in: .capsule)
                } else if dragCoordinator.currentTarget == .allDay {
                    Text("Drop for All-Day")
                        .structText(.caption, weight: .bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(style.badgeColor, in: .capsule)
                } else if dragCoordinator.currentTarget == .completeInboxTask {
                    Text("Mark Complete")
                        .structText(.caption, weight: .bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(StructTheme.energyRecharge, in: .capsule)
                } else if dragCoordinator.isHoveringTimelineTab || dragCoordinator.isHoveringInboxTab {
                    Text(dragCoordinator.isHoveringInboxTab ? "Opening Inbox…" : "Opening Timeline…")
                        .structText(.caption, weight: .bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(style.badgeColor, in: .capsule)
                } else if dragCoordinator.currentTarget == .inbox {
                    Text("Move to Inbox")
                        .structText(.caption, weight: .bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(style.badgeColor, in: .capsule)
                } else if dragCoordinator.currentTarget == .trash {
                    Text("Release to Delete")
                        .structText(.caption, weight: .bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(StructTheme.destructiveRed, in: .capsule)
                } else if case .nestAsSubtask(_, let parentTitle) = dragCoordinator.currentTarget {
                    Text("Subtask of \(parentTitle)")
                        .structText(.caption, weight: .bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(style.badgeColor, in: .capsule)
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
                            .foregroundStyle(.white, StructTheme.energyRecharge)
                            .offset(x: 4, y: -4)
                    }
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
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : StructMotion.snappy, value: dragCoordinator.isHoveringTrash)
        }
    }
}
