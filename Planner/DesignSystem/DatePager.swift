import SwiftUI

/// Pages that follow the finger, as Calendar pages its days: the system's own paging scroll view,
/// so a swipe tracks the finger, keeps its speed when let go, and can be turned back halfway.
///
/// Only the page on screen and its neighbours are built. `position` changes once the pages have
/// come to rest, so what the rest of the screen says (the title, the week strip) changes once per
/// swipe, not at every frame of it. A page is told whether it is the one on screen, so that a
/// neighbour kept ready beside it does not act as if it were.
struct DatePager<Page: View>: View {
    /// The page on screen, counted from the origin (today, or this week).
    @Binding var position: Int
    var range: ClosedRange<Int>
    /// While something is held or carried, the pages stay where they are.
    var isLocked = false
    @ViewBuilder var page: (_ offset: Int, _ isCurrent: Bool) -> Page

    @State private var scrolled: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(range, id: \.self) { offset in
                    page(offset, offset == position)
                        .containerRelativeFrame([.horizontal, .vertical])
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $scrolled)
        .scrollIndicators(.hidden)
        .scrollDisabled(isLocked)
        .onAppear { scrolled = position }
        .onScrollPhaseChange { _, phase in
            guard phase == .idle, let scrolled, scrolled != position else { return }
            AudioHapticEngine.shared.playSelectionTick()
            position = scrolled
        }
        .onChange(of: position) { _, target in
            guard scrolled != target else { return }
            // The page next door slides in as a swipe would. One further away is shown at once,
            // as Calendar does for a date picked from the month: sliding past every day between
            // would build each of them on the way.
            if let scrolled, abs(scrolled - target) == 1, !reduceMotion {
                withAnimation(.smooth(duration: 0.35)) { self.scrolled = target }
            } else {
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { scrolled = target }
            }
        }
    }
}
