import SwiftUI

struct AdaptiveGlassModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let shape: S
    let isInteractive: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if isInteractive {
                content.glassEffect(.regular.interactive(), in: shape)
            } else {
                content.glassEffect(.regular, in: shape)
            }
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.55),
                        lineWidth: 0.8
                    )
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08),
                    radius: 12,
                    x: 0,
                    y: 4
                )
        }
    }
}

struct AdaptiveGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

struct NativeProminentButtonModifier: ViewModifier {
    let tint: Color

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                // Its label is white: the colour is deepened until the label reads.
                .tint(tint.fillUnderWhite)
        } else {
            content
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(tint.fillUnderWhite)
        }
    }
}

struct NativeSecondaryButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
        } else {
            content
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
    }
}

extension View {
    func adaptiveGlass<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(AdaptiveGlassModifier(shape: shape, isInteractive: interactive))
    }

    func nativeProminentButton(tint: Color) -> some View {
        modifier(NativeProminentButtonModifier(tint: tint))
    }

    /// Style for a sheet's confirming toolbar action (Done/Add): prominent on iOS 26, as Apple's sheets do.
    @ViewBuilder
    func confirmationToolbarButton() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.fontWeight(.semibold)
        }
    }

    func nativeSecondaryButton() -> some View {
        modifier(NativeSecondaryButtonModifier())
    }
}

/// The confirming button of every sheet (Add, Done): one look everywhere, ink with the page colour
/// on it, so it reads the same on a plain sheet and on a task-coloured bar.
struct SheetConfirmButton: View {
    let title: String
    var ink: Color = PlannerTheme.inkPrimary
    var onInk: Color = PlannerTheme.paperCanvas
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Set on the label: the prominent style otherwise picks its own text colour per mode.
            Text(title)
                .foregroundStyle(isDisabled ? onInk.opacity(0.5) : onInk)
        }
        .confirmationToolbarButton()
        .tint(ink)
        .disabled(isDisabled)
    }
}
