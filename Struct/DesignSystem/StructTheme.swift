import SwiftUI
import UIKit

enum StructTheme {
    // Dark values follow the HIG: dimmer, slightly warm base backgrounds with brighter "elevated"
    // surfaces on top, and label colors that stay legible (>= 4.5:1) without glaring white-on-black.
    static let paperCanvas = dynamicColor(lightHex: "FAF7F3", darkHex: "121110")
    static let elevatedSurface = dynamicColor(lightHex: "FFFFFF", darkHex: "1E1D1B")
    static let secondarySurface = dynamicColor(lightHex: "F1ECE5", darkHex: "2A2826")
    static let inkPrimary = dynamicColor(lightHex: "1C1B19", darkHex: "ECE9E4")
    static let inkSecondary = dynamicColor(lightHex: "6E6963", darkHex: "A29D96")
    static let inkTertiary = dynamicColor(lightHex: "9F988F", darkHex: "726D66")
    static let spineLine = dynamicColor(lightHex: "E4DDD4", darkHex: "34312D")
    static let liveIndicator = dynamicColor(lightHex: "E66F5C", darkHex: "E9806F")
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

    var id: String { rawValue }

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

    func spineRemainingOpacity(colorScheme: ColorScheme) -> Double {
        colorScheme == .dark ? 0.42 : 0.30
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
private struct StructSheetTint: ViewModifier {
    func body(content: Content) -> some View {
        content.tint(TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor)
    }
}

extension View {
    func structSheetTint() -> some View {
        modifier(StructSheetTint())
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
