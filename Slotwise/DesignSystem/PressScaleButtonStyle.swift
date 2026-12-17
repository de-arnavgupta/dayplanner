import SwiftUI

/// A plain button that shrinks a little while it's held, using the button's own pressed state
/// (so it lets go when the finger slides off or the list scrolls). No motion with Reduce Motion.
struct PressScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.98

    func makeBody(configuration: Configuration) -> some View {
        PressScaleBody(configuration: configuration, scale: scale)
    }

    private struct PressScaleBody: View {
        let configuration: Configuration
        let scale: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
                .animation(reduceMotion ? nil : SlotwiseMotion.crispTap, value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == PressScaleButtonStyle {
    static var pressScale: PressScaleButtonStyle { PressScaleButtonStyle() }
    static func pressScale(_ scale: CGFloat) -> PressScaleButtonStyle { PressScaleButtonStyle(scale: scale) }
}
