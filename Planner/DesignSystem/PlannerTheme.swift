import SwiftUI
import UIKit

enum PlannerTheme {
    // Dark values follow the HIG: dimmer, slightly warm base backgrounds with brighter "elevated"
    // surfaces on top, and label colors that stay legible (>= 4.5:1) without glaring white-on-black.
    static let paperCanvas = dynamicColor(lightHex: "FAF7F3", darkHex: "121110")
    static let elevatedSurface = dynamicColor(lightHex: "FFFFFF", darkHex: "1E1D1B")
    static let secondarySurface = dynamicColor(lightHex: "F1ECE5", darkHex: "2A2826")
    static let inkPrimary = dynamicColor(lightHex: "1C1B19", darkHex: "ECE9E4")
    static let inkSecondary = dynamicColor(lightHex: "6E6963", darkHex: "A29D96")
    static let inkTertiary = dynamicColor(lightHex: "9F988F", darkHex: "726D66")
    static let spineLine = dynamicColor(lightHex: "E4DDD4", darkHex: "34312D")
    /// A task pill that hasn't started, and the part of a running one still to come: a plain gray
    /// that stands off the canvas in both appearances, where a pale tint of the task colour sank in.
    static let pillWaiting = dynamicColor(lightHex: "D6D0C8", darkHex: "4A4743")
    /// "Now": the current-time marker, a running task's times, the drop time. It is the app colour,
    /// so it changes with the theme. It used to be a fixed coral, which looked like a leftover of
    /// the default theme once another colour was chosen.
    @MainActor static var liveIndicator: Color {
        TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor
    }
    static let energyRecharge = dynamicColor(lightHex: "5BA37A", darkHex: "6AB389")
    static let energyNeutral = dynamicColor(lightHex: "8B8379", darkHex: "8F8A83")
    static let destructiveRed = dynamicColor(lightHex: "D9534F", darkHex: "FF5F57")

    static let cardCornerRadius: CGFloat = 20
    static let pillCornerRadius: CGFloat = 14
    static let spineLeadingPadding: CGFloat = 68

    private static func dynamicColor(lightHex: String, darkHex: String) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: darkHex) : UIColor(hex: lightHex)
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
    /// blocks (spine pills, the editor banner) don't glow against the dark canvas.
    var badgeColor: Color {
        let base = UIColor(hex: hex)
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? base.dimmedForDarkMode() : base
        })
    }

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
        content.tint(TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor)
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

extension Color {
    /// The same hue at the nearest shade that reads at `minimumContrast` (WCAG, 4.5:1 for text)
    /// against `background`: mixed toward black on a light background, toward white on a dark one.
    /// The palette's pastels are meant for fills and icons; use this wherever one becomes text, or
    /// sits behind white text (pass `.white` as the background).
    func readable(against background: Color = PlannerTheme.paperCanvas, minimumContrast: CGFloat = 4.5) -> Color {
        Color(uiColor: UIColor { traits in
            let base = UIColor(self).resolvedColor(with: traits)
            let back = UIColor(background).resolvedColor(with: traits)
            return base.adjusted(toContrast: minimumContrast, against: back)
        })
    }
}

extension UIColor {
    /// WCAG relative luminance.
    var relativeLuminance: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ c: CGFloat) -> CGFloat {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func contrastRatio(with other: UIColor) -> CGFloat {
        let l1 = relativeLuminance, l2 = other.relativeLuminance
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    fileprivate func adjusted(toContrast minimum: CGFloat, against background: UIColor) -> UIColor {
        guard contrastRatio(with: background) < minimum else { return self }
        let target: CGFloat = background.relativeLuminance > 0.4 ? 0 : 1
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        // Step toward black or white until it reads; 5% steps keep the hue recognisable.
        var mix: CGFloat = 0
        var candidate = self
        while mix < 1 && candidate.contrastRatio(with: background) < minimum {
            mix += 0.05
            candidate = UIColor(
                red: r + (target - r) * mix,
                green: g + (target - g) * mix,
                blue: b + (target - b) * mix,
                alpha: a
            )
        }
        return candidate
    }
}
