import SwiftUI
import UIKit

enum WidgetTheme {
    static let paperCanvas = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(widgetHex: "171513") : UIColor(widgetHex: "FBF8F3")
    })
    static let inkPrimary = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(widgetHex: "F4EFE8") : UIColor(widgetHex: "2B2825")
    })
    static let inkSecondary = Color(uiColor: UIColor { traits in
        let high = traits.accessibilityContrast == .high
        if traits.userInterfaceStyle == .dark { return UIColor(widgetHex: high ? "C9C4BD" : "A1998E") }
        return UIColor(widgetHex: high ? "4E4A45" : "6E6963")
    })

    /// A task colour deepened until white on it reads: the circles with a white symbol.
    static func fillUnderWhite(for token: String) -> Color {
        let base = UIColor(badgeColor(for: token))
        return Color(uiColor: UIColor { traits in
            base.adjusted(toContrast: traits.accessibilityContrast == .high ? 7 : 4.5, against: .white)
        })
    }

    /// A task colour as text, or a small mark, on the widget's background.
    static func text(for token: String) -> Color {
        let base = UIColor(badgeColor(for: token))
        let canvas = UIColor(paperCanvas)
        return Color(uiColor: UIColor { traits in
            base.adjusted(
                toContrast: traits.accessibilityContrast == .high ? 7 : 4.5,
                against: canvas.resolvedColor(with: traits)
            )
        })
    }

    static func badgeColor(for token: String) -> Color {
        switch token {
        case "coral": Color(widgetHex: "E67A6E")
        case "peach": Color(widgetHex: "EA9A6D")
        case "butter": Color(widgetHex: "DFB054")
        case "sage": Color(widgetHex: "6EA986")
        case "sky": Color(widgetHex: "639CD1")
        case "lavender": Color(widgetHex: "9386CF")
        case "clay": Color(widgetHex: "B68E71")
        case "plum": Color(widgetHex: "B974A4")
        case "stone": Color(widgetHex: "B89F86")
        case "slate": Color(widgetHex: "8E9AAF")
        default: Color(widgetHex: token)
        }
    }

    static func formatTime(minute: Int) -> String {
        let clamped = max(0, min(1439, minute))
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = clamped / 60
        comps.minute = clamped % 60
        let date = Calendar.current.date(from: comps) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Written as the app writes it, by the system: "15 min", "1 hr, 30 min".
    static func formatDuration(minutes: Int) -> String {
        Duration.seconds(max(1, minutes) * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

private extension Color {
    init(widgetHex hex: String) {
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
}

private extension UIColor {
    convenience init(widgetHex hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}
