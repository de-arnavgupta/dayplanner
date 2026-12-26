import SwiftUI
import UIKit

extension View {
    /// Marks a list row that has swipe buttons, in a list that lies on pages turned sideways: a
    /// sideways swipe begun on the row is the row's, and the pages wait. Left to themselves the
    /// pages take every swipe, and the row's buttons never show.
    func keepsSwipesFromPages(_ isOn: Bool = true) -> some View {
        background {
            if isOn {
                RowSwipeMarker()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// An empty view in the row, by which the list's guard knows the row has buttons to show.
private struct RowSwipeMarker: UIViewRepresentable {
    func makeUIView(context: Context) -> MarkerView { MarkerView() }
    func updateUIView(_ view: MarkerView, context: Context) {}

    final class MarkerView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, let list = firstAncestor(UICollectionView.self) else { return }
            let existing = list.gestureRecognizers?.lazy.compactMap { $0 as? RowSwipeGuard }.first
            let swipeGuard = existing ?? RowSwipeGuard(list: list)
            swipeGuard.markers.add(self)
        }
    }
}

/// Recognizes a sideways swipe begun on a marked row, and does nothing with it but hold back the
/// scroll views the list lies in. The list's own gestures run beside it untouched.
private final class RowSwipeGuard: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    let markers = NSHashTable<UIView>.weakObjects()

    init(list: UICollectionView) {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delegate = self
        list.addGestureRecognizer(self)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        markers.allObjects.contains { marker in
            guard marker.window != nil, marker.isDescendant(of: view ?? marker),
                  let cell = marker.firstAncestor(UICollectionViewCell.self), !cell.isHidden else { return false }
            return cell.bounds.contains(touch.location(in: cell))
        }
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        let speed = velocity(in: view)
        return abs(speed.x) > abs(speed.y)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        !isPages(other)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        isPages(other)
    }

    /// The drag of a scroll view the list lies in.
    private func isPages(_ other: UIGestureRecognizer) -> Bool {
        guard let pages = other.view as? UIScrollView, let list = view, pages !== list else { return false }
        return other === pages.panGestureRecognizer && list.isDescendant(of: pages)
    }
}

private extension UIView {
    func firstAncestor<T: UIView>(_ type: T.Type) -> T? {
        var next = superview
        while let current = next {
            if let match = current as? T { return match }
            next = current.superview
        }
        return nil
    }
}
