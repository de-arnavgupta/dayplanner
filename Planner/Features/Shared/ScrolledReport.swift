import SwiftUI

/// Keeps `scrolled` saying whether a list has been scrolled down from its top: on Today, past the
/// dial, so the week strip and the All-day row fold away and a small dial shows in the bar.
///
/// It changes at two different depths, so a list resting near the line does not flicker between
/// the two: it counts as scrolled once it is 64 points down, and as back at the top within 32
/// (where a list brought back to its first row comes to rest, just under its top margin).
///
/// Folding the strip away gives the list more room, and a list at its bottom then comes to rest
/// nearer its top. So only a list that could still be scrolled past the line once given that
/// room (`room`) counts as scrolled: a short one keeps the strip, instead of folding it, opening
/// it and folding it again for ever. And it counts as scrolled only on the way down: a list on
/// its way up to the top is never newly scrolled.
private struct ScrolledReport: ViewModifier {
    @Binding var scrolled: Bool
    let room: CGFloat

    /// How far down the list is, and how far down it can go.
    private struct Depth: Equatable {
        let now: CGFloat
        let deepest: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Depth.self) { geometry in
                let insets = geometry.contentInsets.top + geometry.contentInsets.bottom
                return Depth(
                    now: geometry.contentOffset.y + geometry.contentInsets.top,
                    deepest: geometry.contentSize.height + insets - geometry.containerSize.height
                )
            } action: { old, depth in
                let now = scrolled
                    ? depth.now > 32
                    : depth.now > 64 && depth.deepest > 64 + room && depth.now > old.now
                if now != scrolled { scrolled = now }
            }
    }
}

extension View {
    /// - Parameters:
    ///   - scrolled: kept up to date as the list is scrolled; the screen may set it too.
    ///   - room: how much taller the list's window grows once it counts as scrolled (what folds
    ///     away), less the 32 it may then rest within.
    func reportsScrolled(_ scrolled: Binding<Bool>, room: CGFloat) -> some View {
        modifier(ScrolledReport(scrolled: scrolled, room: room))
    }
}
