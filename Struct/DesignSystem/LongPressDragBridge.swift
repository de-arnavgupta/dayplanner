import SwiftUI
import UIKit

/// UIKit long-press recognizer bridged through SwiftUI's own gesture system (iOS 18+).
///
/// Because it is attached with `.gesture(...)` instead of an overlaid `UIView`, SwiftUI hit-testing
/// still applies: buttons inside the card (the completion tick, the subtask toggle, Focus) receive
/// their own taps first, and the long press never blocks the ancestor ScrollView's pan.
struct LongPressDragRecognizer: UIGestureRecognizerRepresentable {
    var minimumPressDuration: TimeInterval = 0.24
    var onDragChanged: (CGPoint) -> Void
    var onDragEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = minimumPressDuration
        recognizer.allowableMovement = 12
        recognizer.cancelsTouchesInView = true
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.minimumPressDuration = minimumPressDuration
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        // Window coordinates match SwiftUI's `.global` space used by SpatialDragCoordinator.
        let globalPoint = recognizer.location(in: recognizer.view?.window)
        switch recognizer.state {
        case .began, .changed:
            onDragChanged(globalPoint)
        case .ended, .cancelled, .failed:
            onDragEnded()
        default:
            break
        }
    }
}

extension View {
    /// Tap to open, long-press then drag to move. Child buttons keep priority over both.
    func tapAndLongPressDrag(
        onTap: @escaping () -> Void,
        onDragChanged: @escaping (CGPoint) -> Void,
        onDragEnded: @escaping () -> Void
    ) -> some View {
        self
            .onTapGesture(perform: onTap)
            .gesture(LongPressDragRecognizer(onDragChanged: onDragChanged, onDragEnded: onDragEnded))
    }
}
