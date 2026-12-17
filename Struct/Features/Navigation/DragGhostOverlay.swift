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
            return DropLabel(text: DayKeyFormatter.formatTime(minuteOfDay: minute), color: StructTheme.liveIndicator, isTime: true)
        case .allDay:
            return DropLabel(text: "Drop for All-Day", color: accent)
        case .completeInboxTask:
            return DropLabel(text: "Mark Complete", color: StructTheme.energyRecharge)
        default:
            break
        }
        if dragCoordinator.isHoveringPlusHome {
            return DropLabel(text: "Release to Cancel", color: StructTheme.energyNeutral)
        }
        // Holding over a tab opens that screen; that outranks the remaining targets.
        if dragCoordinator.isHoveringTimelineTab || dragCoordinator.isHoveringInboxTab {
            return DropLabel(text: dragCoordinator.isHoveringInboxTab ? "Opening Inbox…" : "Opening Timeline…", color: accent)
        }
        switch dragCoordinator.currentTarget {
        case .inbox:
            return DropLabel(text: "Move to Inbox", color: accent)
        case .trash:
            return DropLabel(text: "Release to Delete", color: StructTheme.destructiveRed)
        case .nestAsSubtask(_, let parentTitle):
            return DropLabel(text: "Add to \(parentTitle)", color: accent)
        default:
            return nil
        }
    }

    var body: some View {
        ZStack {
            draggingGhost
            if let landing = dragCoordinator.landing {
                NestLandingGhost(landing: landing, rootOrigin: dragCoordinator.rootGlobalFrame.origin) {
                    if dragCoordinator.landing?.id == landing.id { dragCoordinator.landing = nil }
                }
                .id(landing.id)
            }
        }
        .allowsHitTesting(false)
    }

    /// Once a hold has armed "put it inside", the ghost shrinks and leans a little toward the row it
    /// will become, so the drop reads as going into the card.
    private var nestLean: CGSize {
        guard dragCoordinator.isNestArmed, !reduceMotion else { return .zero }
        let target = dragCoordinator.nestPreviewFrame
        guard target != .zero else { return .zero }
        let ghost = CGPoint(x: dragCoordinator.dragLocation.x, y: dragCoordinator.dragLocation.y - SpatialDragCoordinator.ghostLift)
        return CGSize(width: (target.minX + 14 - ghost.x) * 0.18, height: (target.midY - ghost.y) * 0.18)
    }

    @ViewBuilder
    private var draggingGhost: some View {
        if let payload = dragCoordinator.payload {
            let style = TaskColorStyle(token: payload.colorToken)
            VStack(spacing: 6) {
                if let label = dropLabel(accent: style.badgeColor) {
                    Text(label.text)
                        .structText(.caption, weight: .bold, monospacedDigits: label.isTime)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(label.color, in: .capsule)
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
                            .foregroundStyle(.white, StructTheme.energyRecharge)
                            .offset(x: 4, y: -4)
                            .opacity(dragCoordinator.isHoveringPlusHome ? 0 : 1)
                    }
                    .scaleEffect(dragCoordinator.isHoveringPlusHome ? 0.8 : 1)
                    .opacity(dragCoordinator.isHoveringPlusHome ? 0.7 : 1)
                    .animation(reduceMotion ? nil : StructMotion.snappy, value: dragCoordinator.isHoveringPlusHome)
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
                    .scaleEffect(dragCoordinator.isHoveringTrash ? 0.82 : (dragCoordinator.isNestArmed ? 0.78 : 1.08))
                    .offset(nestLean)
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
            .animation(reduceMotion ? nil : StructMotion.snappy, value: dragCoordinator.isHoveringTrash)
            .animation(reduceMotion ? .easeInOut(duration: 0.16) : StructMotion.snappy, value: dragCoordinator.isNestArmed)
        }
    }
}

/// A task just dropped into another: its ghost flies from where it was let go into the new row,
/// shrinking to the size of a subtask's circle, then fades.
private struct NestLandingGhost: View {
    let landing: NestLanding
    let rootOrigin: CGPoint
    let onLanded: () -> Void
    @State private var hasLanded = false

    var body: some View {
        let style = TaskColorStyle(token: landing.colorToken)
        let point = hasLanded ? landing.to : landing.from
        Circle()
            .fill(style.badgeColor)
            .frame(width: 52, height: 52)
            .overlay {
                Image(systemName: landing.iconName)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .shadow(color: style.badgeColor.opacity(0.35), radius: 12, y: 5)
            .scaleEffect(hasLanded ? 0.3 : 0.78)
            .opacity(hasLanded ? 0 : 1)
            .position(x: point.x - rootOrigin.x, y: point.y - rootOrigin.y)
            .onAppear {
                withAnimation(.snappy(duration: 0.34), completionCriteria: .logicallyComplete) {
                    hasLanded = true
                } completion: {
                    onLanded()
                }
            }
    }
}
