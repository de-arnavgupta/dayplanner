import SwiftUI

/// Appears only while dragging: drop here to move the task to the Inbox. The system tab bar can't
/// report item frames or act as a drop target, so this stands in for an Inbox-tab drop. Its own view,
/// so the shell doesn't re-render each time the drop target changes during a drag.
struct InboxDropChip: View {
    let dragCoordinator: SpatialDragCoordinator
    private var preferences: AppPreferences { .shared }

    var body: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let isTargeted = dragCoordinator.currentTarget == .inbox
        Label("Inbox", systemImage: isTargeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isTargeted ? .white : StructTheme.inkPrimary)
            .padding(.horizontal, 20)
            .frame(height: 56)
            .background {
                if isTargeted { Capsule().fill(accent) }
            }
            .adaptiveGlass(in: .capsule)
            .scaleEffect(isTargeted ? 1.06 : 1)
            .animation(StructMotion.snappy, value: isTargeted)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { newFrame in
                dragCoordinator.inboxDropFrame = newFrame
            }
            .onDisappear { dragCoordinator.inboxDropFrame = .zero }
            .accessibilityLabel("Drop here to move to Inbox")
    }
}
