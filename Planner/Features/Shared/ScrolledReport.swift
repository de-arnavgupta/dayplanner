import SwiftUI

/// Tells whether a scroll view has left its top, for screens whose list sits inside a sideways
/// pager: the navigation bar cannot see such a list, so the screen tells it when to shrink its
/// large title (and Today, when to fold its strip away).
///
/// It changes at two different depths, so a list resting near the line does not flicker between
/// the two: it counts as scrolled once it is 40 points down, and as back at the top within 4.
private struct ScrolledReport: ViewModifier {
    let isCurrent: Bool
    let onChange: (Bool) -> Void
    @State private var scrolled = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, depth in
                let now = scrolled ? depth > 4 : depth > 40
                guard now != scrolled else { return }
                scrolled = now
                if isCurrent { onChange(now) }
            }
            // A page swiped to says where its own list is.
            .onChange(of: isCurrent) { _, current in
                if current { onChange(scrolled) }
            }
    }
}

extension View {
    func reportsScrolled(isCurrent: Bool = true, _ onChange: ((Bool) -> Void)?) -> some View {
        Group {
            if let onChange {
                modifier(ScrolledReport(isCurrent: isCurrent, onChange: onChange))
            } else {
                self
            }
        }
    }
}
