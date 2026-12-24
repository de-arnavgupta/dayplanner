import SwiftUI

/// How much of the screen's top the day gives to its bars, as Safari does with its own.
enum ScrollChrome: Equatable {
    /// At the top: the bar, the week strip and the All-day row.
    case top
    /// Scrolled down, then a little back up: the bar alone, with the small dial in it.
    case bar
    /// Scrolling down: nothing but the list.
    case hidden
}

/// Keeps `chrome` in step with the list. Going down hides the bars, going back up brings the bar
/// back, and reaching the top brings everything back.
///
/// The bars sit over the list, never above it, and the list keeps the same room at its top while
/// they come and go, so hiding or showing them does not move it: what the person is reading stays
/// where it is, and the bars can never move the list into hiding or showing them again. Should
/// the inset change anyway (text size), that moment is not counted as scrolling.
///
/// The room for the bars is part of the list's content, so an offset of 0 is the list at rest at
/// its top, and the list's own top is in sight while the offset is within that room. A little
/// travel is needed before a direction counts, so a finger resting on the screen does not flicker
/// the bars.
private struct ScrollChromeReport: ViewModifier {
    @Binding var chrome: ScrollChrome
    /// False on an iPad, which keeps everything.
    let hides: Bool
    /// The room kept at the top of the list for the bars and strips: scrolled up to within it, the
    /// list's top is coming into sight.
    let room: CGFloat

    /// How far the list has gone in one direction since it last turned.
    @State private var travel: CGFloat = 0
    /// When the bars last changed: for a moment after, the list wobbles as they settle (18
    /// points, measured), which is not the person scrolling.
    @State private var changedAt = Date.distantPast

    private func set(_ new: ScrollChrome) {
        guard chrome != new else { return }
        chrome = new
        changedAt = .now
        travel = 0
    }

    private struct Place: Equatable {
        let offset: CGFloat
        let inset: CGFloat
        let deepest: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Place.self) { geometry in
                Place(
                    offset: geometry.contentOffset.y,
                    inset: geometry.contentInsets.top,
                    deepest: geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height
                )
            } action: { old, new in
                guard hides else {
                    set(.top)
                    return
                }
                // A bar came or went: the list did not move.
                guard old.inset == new.inset else { return }

                // Resting at the top (or sent there): everything is back.
                if new.offset <= 0 {
                    travel = 0
                    set(.top)
                    return
                }
                guard Date.now.timeIntervalSince(changedAt) > 0.35 else { return }
                // Springing back from below its end is not the person scrolling up.
                guard new.offset <= new.deepest, old.offset <= old.deepest else { return }

                let step = new.offset - old.offset
                guard step != 0 else { return }
                // Counted afresh each time the direction turns.
                travel = (travel >= 0) == (step >= 0) ? travel + step : step

                // Going down, a little way from the top: everything goes, for the most room.
                if travel > 30, chrome != .hidden, new.offset > 32 {
                    set(.hidden)
                } else if travel < -12, new.offset < room {
                    // On the way up, the list's top coming into sight: everything slides back in
                    // while the list is still moving, not once it has arrived.
                    set(.top)
                } else if travel < -12, chrome == .hidden {
                    set(.bar)
                }
            }
    }
}

extension View {
    /// - Parameters:
    ///   - chrome: kept up to date as the list is scrolled.
    ///   - hides: whether the bars hide at all; an iPad keeps them.
    ///   - room: the room kept at the top of the list for them.
    func reportsScrollChrome(_ chrome: Binding<ScrollChrome>, hides: Bool, room: CGFloat) -> some View {
        modifier(ScrollChromeReport(chrome: chrome, hides: hides, room: room))
    }
}
