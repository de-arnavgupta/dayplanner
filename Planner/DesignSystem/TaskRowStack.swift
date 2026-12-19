import SwiftUI

/// A task row's three parts: its pill, its words and its buttons. Side by side, as Reminders has
/// them; at the accessibility text sizes the words take the whole width on a line of their own,
/// under the pill and the buttons, so a title is never squeezed into a column of letters.
struct TaskRowStack<Icon: View, Words: View, Controls: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    private let icon: Icon
    private let words: Words
    private let controls: Controls

    init(
        @ViewBuilder icon: () -> Icon,
        @ViewBuilder words: () -> Words,
        @ViewBuilder controls: () -> Controls
    ) {
        self.icon = icon()
        self.words = words()
        self.controls = controls()
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    icon
                    Spacer(minLength: 0)
                    controls
                }
                words
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(spacing: 12) {
                icon
                words
                Spacer(minLength: 0)
                controls
            }
        }
    }
}

/// The line under a task's title ("Not done 9:00–10:30 · Overlaps 1/2"): one line, or one piece
/// under another at the accessibility text sizes, where a single line would break mid-word.
struct TaskRowDetails<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    private let spacing: CGFloat
    private let content: Content

    init(spacing: CGFloat = 4, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
    }
}

extension View {
    /// The pill at the start of a task row: a symbol in a 30 by 40 capsule. The capsule is a fixed
    /// shape, so the symbol stops growing where it still fits; the row's words keep growing.
    func taskRowPillSymbol() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

extension Color {
    /// Words on a small bordered capsule tinted with the app colour (Move, Plan). The capsule is a
    /// wash of the tint over a card, lighter than the page in Dark Mode, so the words are made to
    /// read against the card with room to spare over 4.5:1.
    static var plannerChipText: Color {
        TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor
            .readable(against: PlannerTheme.elevatedSurface, minimumContrast: 6)
    }
}
