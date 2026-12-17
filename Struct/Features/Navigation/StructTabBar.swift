import SwiftUI

/// The bottom bar on iPhone: the tabs in one Liquid Glass capsule, with room on the same row for the
/// + button (as Structured lays it out). The system tab bar is centred and can't leave that room,
/// so it is hidden and this takes its place. Reporting its own tab frames also gives drags exact
/// targets for resting on the Inbox and Timeline tabs.
struct StructTabBar: View {
    @Binding var selection: RootTab
    /// The tab drawn as selected. Differs from `selection` while a drag has opened the other screen
    /// (the timeline over the Inbox, or the Inbox over the timeline).
    let displayedTab: RootTab
    let dragCoordinator: SpatialDragCoordinator
    let accent: Color

    static let height: CGFloat = 62

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 0) {
            ForEach(RootTab.allCases) { tab in
                item(tab)
            }
        }
        .padding(4)
        .frame(height: Self.height)
        // Interactive glass: the bar answers a touch with the system's own highlight and flex.
        .adaptiveGlass(in: Capsule(), interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .structFeedback(trigger: selection)
    }

    private func item(_ tab: RootTab) -> some View {
        let isSelected = displayedTab == tab
        let isDragHover = (tab == .inbox && dragCoordinator.isHoveringInboxTab)
            || (tab == .timeline && dragCoordinator.isHoveringTimelineTab)

        return Button {
            selection = tab
        } label: {
            VStack(spacing: 2) {
                Image(systemName: tab.iconName)
                    .font(.system(size: dynamicTypeSize.isAccessibilitySize ? 24 : 20, weight: .medium))
                    .frame(height: 26)
                // Like the system tab bar: the bar keeps its height, labels stop growing at the
                // largest standard size, and at accessibility sizes only icons show (a long press
                // shows the large-content viewer instead).
                if !dynamicTypeSize.isAccessibilitySize {
                    Text(tab.title)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
            }
            .foregroundStyle(isSelected || isDragHover ? accent.readable() : StructTheme.inkPrimary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isSelected || isDragHover {
                    Capsule()
                        .fill(isDragHover ? accent.opacity(0.22) : StructTheme.inkPrimary.opacity(0.09))
                }
            }
            .scaleEffect(isDragHover && !reduceMotion ? 1.06 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : StructMotion.snappy, value: isSelected)
        .animation(reduceMotion ? nil : StructMotion.snappy, value: isDragHover)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            switch tab {
            case .inbox: dragCoordinator.inboxTabFrame = frame
            case .timeline: dragCoordinator.timelineTabFrame = frame
            case .settings: break
            }
        }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Label(tab.title, systemImage: tab.iconName)
        }
    }
}
