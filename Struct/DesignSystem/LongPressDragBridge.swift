import SwiftUI
import UIKit

/// UIKit-backed tap + long-press drag bridge that never blocks ancestor ScrollView pans.
struct LongPressDragSurface: UIViewRepresentable {
    var minimumPressDuration: TimeInterval = 0.24
    let onTap: () -> Void
    let onDragChanged: (CGPoint) -> Void
    let onDragEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap, onDragChanged: onDragChanged, onDragEnded: onDragEnded)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isOpaque = false

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = minimumPressDuration
        longPress.allowableMovement = 12
        longPress.cancelsTouchesInView = true
        longPress.delaysTouchesBegan = false

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tap.cancelsTouchesInView = false
        tap.require(toFail: longPress)

        view.addGestureRecognizer(longPress)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onDragChanged = onDragChanged
        context.coordinator.onDragEnded = onDragEnded
    }

    final class Coordinator: NSObject {
        var onTap: () -> Void
        var onDragChanged: (CGPoint) -> Void
        var onDragEnded: () -> Void

        init(
            onTap: @escaping () -> Void,
            onDragChanged: @escaping (CGPoint) -> Void,
            onDragEnded: @escaping () -> Void
        ) {
            self.onTap = onTap
            self.onDragChanged = onDragChanged
            self.onDragEnded = onDragEnded
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            if recognizer.state == .ended {
                onTap()
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            let globalPoint: CGPoint
            if let window = recognizer.view?.window {
                globalPoint = recognizer.location(in: window)
            } else {
                globalPoint = recognizer.location(in: nil)
            }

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
}
