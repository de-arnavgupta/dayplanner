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

    /// iOS 26 lightens the list under the bar and draws a line there, which made the bar another
    /// shade than the page. The bar has the page's own paper already.
    @ViewBuilder
    func withoutTopScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }

    /// Buttons at the foot of a sheet (a stage's Next, a task's quick moves). On iOS 26 they sit in
    /// the system's own bar, which fades what scrolls beneath it; before that, on the sheet's
    /// paper, so words passing under them at large text sizes never show through.
    @ViewBuilder
    func sheetFooterBar<Bar: View>(@ViewBuilder _ bar: @escaping () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, content: bar)
        } else {
            safeAreaInset(edge: .bottom) {
                bar().background(PlannerTheme.paperCanvas)
            }
        }
    }
}

/// The confirming button of every sheet (Add, Done, Plan): one look everywhere (W-10). On iOS 26
/// the system's own confirm button, a checkmark in the app colour; before it, the title in semibold.
/// The title is what VoiceOver says.
struct SheetConfirmButton: View {
    let title: String
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                Button(title, systemImage: "checkmark", role: .confirm, action: action)
            } else {
                Button(title, action: action)
                    .fontWeight(.semibold)
            }
        }
        // The app colour, whatever the sheet's own tint: a task-coloured form keeps the same Done.
        .tint(Color.plannerAppTint)
        .disabled(isDisabled)
    }
}
