import SwiftUI
import Synchronization
import UIKit

enum PlannerTheme {
    // Dark values follow the HIG: dimmer, slightly warm base backgrounds with brighter "elevated"
    // surfaces on top, and label colors that stay legible (>= 4.5:1) without glaring white-on-black.
    // Each has a stronger version for Increase Contrast (the last two values), as the system's
    // own colours do. Secondary ink reads at 5:1 on the canvas, 7:1 or more with Increase Contrast.
    static let paperCanvas = dynamicColor(lightHex: "FAF7F3", darkHex: "121110")
    static let elevatedSurface = dynamicColor(lightHex: "FFFFFF", darkHex: "1E1D1B", highDarkHex: "242321")
    static let secondarySurface = dynamicColor(lightHex: "F1ECE5", darkHex: "2A2826", highLightHex: "E6DFD5", highDarkHex: "35322F")
    static let inkPrimary = dynamicColor(lightHex: "1C1B19", darkHex: "ECE9E4", highLightHex: "0C0B0A", highDarkHex: "FFFFFF")
    static let inkSecondary = dynamicColor(lightHex: "6E6963", darkHex: "A29D96", highLightHex: "4E4A45", highDarkHex: "C9C4BD")
    /// For marks, not text: it is under the 4.5:1 that text needs.
    static let inkTertiary = dynamicColor(lightHex: "9F988F", darkHex: "726D66", highLightHex: "6E6963", highDarkHex: "A29D96")
    static let spineLine = dynamicColor(lightHex: "E4DDD4", darkHex: "34312D", highLightHex: "B9AFA3", highDarkHex: "5C5853")
    /// A task pill that hasn't started, and the part of a running one still to come: a plain gray
    /// that stands off the canvas in both appearances, where a pale tint of the task colour sank in.
    static let pillWaiting = dynamicColor(lightHex: "D6D0C8", darkHex: "4A4743", highLightHex: "B3AA9F", highDarkHex: "65615B")
    /// "Now": the current-time marker, a running task's times, the drop time. It is the app colour,
    /// so it changes with the theme. It used to be a fixed coral, which looked like a leftover of
    /// the default theme once another colour was chosen.
    @MainActor static var liveIndicator: Color {
        TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor
    }
    /// The app colour as text, or as the tint of links and text buttons.
    @MainActor static var accentText: Color { liveIndicator.readable() }
    /// The parts of the day, for their headings and a faint tint on their cards, so a day can be
    /// scanned by when: amber morning, sky-blue afternoon, indigo evening. Each reads as text
    /// (4.5:1 or more) on the canvas; tasks keep their own category colours.
    static let morningTint = dynamicColor(lightHex: "A86500", darkHex: "E6B450", highLightHex: "7F4C00", highDarkHex: "F2C66A")
    static let afternoonTint = dynamicColor(lightHex: "1E6AA0", darkHex: "6FB6E8", highLightHex: "154F79", highDarkHex: "8FC8F0")
    static let eveningTint = dynamicColor(lightHex: "5A4FCF", darkHex: "A59BF5", highLightHex: "4339A8", highDarkHex: "BDB5FA")
    /// Saturday and Sunday in the week view: their own card, with a faint plum tint.
    static let weekendTint = dynamicColor(lightHex: "8A4F9E", darkHex: "CC9BE0", highLightHex: "6C3A7E", highDarkHex: "DDB5EC")
    /// Their cards: the card surface washed with the part's colour, set per appearance so each
    /// stands off the paper (a see-through wash of amber all but vanished on it in light).
    static let morningCard = dynamicColor(lightHex: "FBF0D9", darkHex: "2C281F")
    static let afternoonCard = dynamicColor(lightHex: "EAF2F9", darkHex: "242829")
    static let eveningCard = dynamicColor(lightHex: "EFEDFB", darkHex: "28262A")
    static let weekendCard = dynamicColor(lightHex: "F6EDF9", darkHex: "2A2629")
    static let energyRecharge = dynamicColor(lightHex: "5BA37A", darkHex: "6AB389")
    static let energyNeutral = dynamicColor(lightHex: "8B8379", darkHex: "8F8A83")
    /// The system's own red, as every destructive button and swipe uses: one red in the app,
    /// which follows Increase Contrast and the light and dark appearances as Apple's apps do.
    static let destructiveRed = Color(uiColor: .systemRed)

    static let cardCornerRadius: CGFloat = 20
    static let pillCornerRadius: CGFloat = 14
    static let spineLeadingPadding: CGFloat = 68

    private static func dynamicColor(lightHex: String, darkHex: String, highLightHex: String? = nil, highDarkHex: String? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return UIColor(hex: high ? (highDarkHex ?? darkHex) : darkHex)
            }
            return UIColor(hex: high ? (highLightHex ?? lightHex) : lightHex)
        })
    }
}

enum TaskPaletteColor: String, CaseIterable, Codable, Identifiable, Sendable {
    case coral
    case peach
    case butter
    case sage
    case sky
    case lavender
    case clay
    case plum
    /// A warm neutral for tasks that fit no type, so they don't take the app colour and read as controls.
    case stone
    /// The cool gray-blue of miscellaneous tasks: a hue of its own, never the gray of a task ahead.
    case slate

    var id: String { rawValue }

    /// The app colour until the person picks another, and the colour of a task given none.
    static let appDefault: TaskPaletteColor = .sage

    /// The colours offered as the app colour; the neutral is for tasks only.
    static var appColorChoices: [TaskPaletteColor] { allCases.filter { $0 != .stone && $0 != .slate } }

    var displayName: String {
        switch self {
        case .coral: "Coral Rose"
        case .peach: "Soft Peach"
        case .butter: "Butter Amber"
        case .sage: "Sage Mint"
        case .sky: "Sky Cerulean"
        case .lavender: "Dusty Lilac"
        case .clay: "Warm Clay"
        case .plum: "Muted Plum"
        case .stone: "Warm Stone"
        case .slate: "Slate"
        }
    }

    var hexString: String {
        switch self {
        case .coral: "E67A6E"
        case .peach: "EA9A6D"
        case .butter: "DFB054"
        case .sage: "6EA986"
        case .sky: "639CD1"
        case .lavender: "9386CF"
        case .clay: "B68E71"
        case .plum: "B974A4"
        case .stone: "B89F86"
        case .slate: "8E9AAF"
        }
    }

    var baseColor: Color {
        Color(hex: hexString)
    }
}

struct TaskColorStyle: Sendable {
    let hex: String

    init(token: String) {
        if let palette = TaskPaletteColor(rawValue: token) {
            self.hex = palette.hexString
        } else {
            self.hex = token.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        }
    }

    /// Task color. In Dark Mode the pastel is dimmed and slightly desaturated so large color
    /// blocks (pills, the editor banner) don't glow against the dark canvas. With Increase Contrast
    /// it moves far enough from the symbol drawn on it (white, or dark ink in Dark Mode) for the
    /// symbol to read as text would.
    /// Made once per colour and kept: a colour made anew on every redraw never equals the last
    /// one, so SwiftUI could never tell that a pill or a row had not changed, and redrew it all.
    var badgeColor: Color {
        Self.badgeColors.withLock { made in
            if let color = made[hex] { return color }
            let base = UIColor(hex: hex)
            let color = Color(uiColor: UIColor { traits in
                let dark = traits.userInterfaceStyle == .dark
                let color = dark ? base.dimmedForDarkMode() : base
                guard traits.accessibilityContrast == .high else { return color }
                return color.adjusted(toContrast: 4.5, against: dark ? UIColor(red: 0.10, green: 0.09, blue: 0.09, alpha: 1) : .white)
            })
            made[hex] = color
            return color
        }
    }

    private static let badgeColors = Mutex<[String: Color]>([:])

    /// Foreground for symbols drawn on top of `badgeColor`.
    func onBadgeColor(colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(red: 0.10, green: 0.09, blue: 0.09) : .white
    }

    func cardBackground(colorScheme: ColorScheme, isCompleted: Bool) -> Color {
        let baseAlpha: Double = colorScheme == .dark ? 0.22 : 0.16
        return badgeColor.opacity(isCompleted ? baseAlpha * 0.55 : baseAlpha)
    }

    func cardBorder(colorScheme: ColorScheme, isCompleted: Bool) -> Color {
        let baseAlpha: Double = colorScheme == .dark ? 0.34 : 0.25
        return badgeColor.opacity(isCompleted ? baseAlpha * 0.45 : baseAlpha)
    }
}

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r, g, b: Double
        if clean.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        } else {
            r = 0.90; g = 0.48; b = 0.43
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    func toHexString() -> String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        let ri = max(0, min(255, Int(round(r * 255))))
        let gi = max(0, min(255, Int(round(g * 255))))
        let bi = max(0, min(255, Int(round(b * 255))))
        return String(format: "%02X%02X%02X", ri, gi, bi)
    }
}

private extension UIColor {
    func dimmedForDarkMode() -> UIColor {
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getHue(&h, saturation: &sat, brightness: &b, alpha: &a) else { return self }
        return UIColor(hue: h, saturation: sat * 0.88, brightness: b * 0.80, alpha: a)
    }

    convenience init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}

/// Sheets don't inherit the tint set on the shell, so their controls (chevrons, pickers, the text
/// cursor) fell back to system blue. Applied at each sheet's root, this tints them with the app colour.
private struct PlannerSheetTint: ViewModifier {
    func body(content: Content) -> some View {
        content.tint(Color.plannerAppTint)
    }
}

extension Color {
    /// The app colour as a tint: sheets' controls and every sheet's confirm button.
    static var plannerAppTint: Color {
        TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor.readable()
    }
}

extension View {
    func plannerSheetTint() -> some View {
        modifier(PlannerSheetTint())
    }
}

extension View {
    /// For text in fixed-width rails (the timeline's time column, the week strip): it grows with
    /// Dynamic Type up to a size that still fits, then stops, as the system Calendar's rails do.
    /// The content it labels (titles, notes, buttons) keeps growing.
    func railTextSize() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// Readable shades are kept like task colours, for the same reason.
private struct ReadableKey: Hashable {
    let color: Color
    let background: Color
    let minimumContrast: CGFloat
}

private let readableColors = Mutex<[ReadableKey: Color]>([:])

extension Color {
    /// The same hue at the nearest shade that reads at `minimumContrast` (WCAG, 4.5:1 for text)
    /// against `background`: mixed toward black on a light background, toward white on a dark one.
    /// The palette's pastels are meant for fills and icons; use this wherever one becomes text, or
    /// sits behind white text (pass `.white` as the background). With Increase Contrast on, it asks
    /// for 7:1, the enhanced level.
    func readable(against background: Color = PlannerTheme.paperCanvas, minimumContrast: CGFloat = 4.5) -> Color {
        let key = ReadableKey(color: self, background: background, minimumContrast: minimumContrast)
        return readableColors.withLock { made in
            if let color = made[key] { return color }
            let color = Color(uiColor: UIColor { traits in
                let base = UIColor(self).resolvedColor(with: traits)
                let back = UIColor(background).resolvedColor(with: traits)
                let minimum = traits.accessibilityContrast == .high ? max(minimumContrast, 7) : minimumContrast
                return base.adjusted(toContrast: minimum, against: back)
            })
            made[key] = color
            return color
        }
    }

    /// The fill for a button or tag with a white label on it: deepened until the label reads.
    var fillUnderWhite: Color { readable(against: .white) }
}
