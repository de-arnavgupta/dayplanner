import UIKit

// Contrast maths shared by the app and its widgets, so both deepen a pastel the same way when it
// becomes text, or sits behind white.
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

    func adjusted(toContrast minimum: CGFloat, against background: UIColor) -> UIColor {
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
