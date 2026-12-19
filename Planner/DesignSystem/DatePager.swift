import SwiftUI

/// Pages that follow the finger, as Calendar pages its days: the system's own paging scroll view,
/// so a swipe tracks the finger, keeps its speed when let go, and can be turned back halfway.
///
/// Only the page on screen and its neighbours are built. `position` changes once per swipe, the
/// moment the finger lets go and the page it will land on is known, so the title and the week
/// strip move together with the page rather than after it has stopped. A page is told whether it
/// is the one on screen, so that a neighbour kept ready beside it does not act as if it were.
struct DatePager<Page: View>: View {
    /// The page on screen, counted from the origin (today, or this week).
    @Binding var position: Int
    var range: ClosedRange<Int>
    /// While something is held or carried, the pages stay where they are.
    var isLocked = false
    @ViewBuilder var page: (_ offset: Int, _ isCurrent: Bool) -> Page

    @State private var scrolled: Int?
    /// The page a swipe that was let go is heading for, already given to `position`.
    @State private var landing: Int?
    /// From a finger touching the pages until they rest.
    @State private var isSwiping = false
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
        // The system's own paging, exactly one page a swipe.
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $scrolled)
        .scrollIndicators(.hidden)
        .scrollDisabled(isLocked)
        .onAppear { scrolled = position }
        .onScrollPhaseChange { old, phase, context in
            if phase == .interacting {
                isSwiping = true
                landing = nil
            }
            // Let go: the page it will rest on is known from where it is and which way it was
            // flung, as the system pages: on with any fling, else to the nearer page.
            if old == .interacting, phase == .decelerating || phase == .animating {
                let width = context.geometry.containerSize.width
                if width > 0 {
                    let at = context.geometry.contentOffset.x / width
                    let speed = context.velocity?.dx ?? 0
                    let page = speed > 0.05 ? at.rounded(.up) : speed < -0.05 ? at.rounded(.down) : at.rounded()
                    land(on: range.lowerBound + Int(page))
                }
            }
            guard phase == .idle else { return }
            isSwiping = false
            landing = nil
            // Should the landing page not have been told, the page at rest is the one.
            guard let scrolled, scrolled != position else { return }
            AudioHapticEngine.shared.playSelectionTick()
            position = scrolled
        }
        .onChange(of: position) { _, target in
            // A swipe on its way there already: the scroll view carries on by itself.
            guard scrolled != target, landing != target else { return }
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

    private func land(on page: Int) {
        guard isSwiping, range.contains(page), page != position, landing != page else { return }
        landing = page
        AudioHapticEngine.shared.playSelectionTick()
        position = page
    }
}
