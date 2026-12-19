import Foundation
import Observation

/// The kind of thing a task is. Every task and calendar event has one, and it alone sets the
/// colour, so a colour means one kind of task everywhere: on the circle, in the list, in widgets.
/// A new task's category is guessed from its title as it is typed; it can be changed in the task.
nonisolated enum TaskCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case productivity
    case health
    case social
    case home
    case leisure
    case routines
    case misc

    var id: String { rawValue }

    var name: String {
        switch self {
        case .productivity: "Productivity"
        case .health: "Health"
        case .social: "Social & Meals"
        case .home: "Home & Errands"
        case .leisure: "Leisure & Travel"
        case .routines: "Routines"
        case .misc: "Miscellaneous"
        }
    }

    /// The category's colour: the one picked in Settings › Categories, else its own.
    var palette: TaskPaletteColor {
        CategoryStyle.color(for: self) ?? standardPalette
    }

    /// Seven hues spread round the wheel at one lightness, so no two are confused and none is
    /// the gray of a task still ahead.
    var standardPalette: TaskPaletteColor {
        switch self {
        case .productivity: .sky
        case .health: .sage
        case .social: .peach
        case .home: .clay
        case .leisure: .plum
        case .routines: .butter
        case .misc: .slate
        }
    }

    var colorToken: String { palette.rawValue }

    /// Shown beside the name in the category picker: the one picked in Settings, else its own.
    var symbol: String {
        CategoryStyle.symbol(for: self) ?? standardSymbol
    }

    var standardSymbol: String {
        switch self {
        case .productivity: "laptopcomputer"
        case .health: "figure.run"
        case .social: "person.2.fill"
        case .home: "cart.fill"
        case .leisure: "airplane"
        case .routines: "sun.max.fill"
        case .misc: "circle.grid.2x2.fill"
        }
    }

    init(_ iconCategory: IconCategory) {
        switch iconCategory {
        case .routines: self = .routines
        case .work: self = .productivity
        case .wellness: self = .health
        case .home: self = .home
        case .food: self = .social
        case .creative: self = .leisure
        }
    }

    /// The category a title suggests: Wake Up and Bedtime are routines; anything that matches no
    /// type is miscellaneous.
    static func guess(title: String, isBookendAnchor: Bool = false) -> TaskCategory {
        if isBookendAnchor { return .routines }
        return IconSuggestionEngine.suggestion(for: title).map { TaskCategory($0.category) } ?? .misc
    }
}

/// The colours and symbols picked for categories in Settings. Kept in the app's settings, read
/// wherever a category is drawn; a task keeps its own copy of the colour, which is brought in
/// line when the colour changes (`TaskCategorizing`).
nonisolated enum CategoryStyle {
    private static let colorsKey = "categoryColors"
    private static let symbolsKey = "categorySymbols"
    private static var defaults: UserDefaults { SharedContainer.sharedDefaults }

    static func color(for category: TaskCategory) -> TaskPaletteColor? {
        (defaults.dictionary(forKey: colorsKey) as? [String: String])?[category.rawValue]
            .flatMap(TaskPaletteColor.init(rawValue:))
    }

    static func symbol(for category: TaskCategory) -> String? {
        (defaults.dictionary(forKey: symbolsKey) as? [String: String])?[category.rawValue]
    }

    /// Gives `category` this colour. A colour is one kind of task's, so the category that had it
    /// takes the one `category` gave up: the two swap.
    static func setColor(_ color: TaskPaletteColor, for category: TaskCategory) {
        var colors = (defaults.dictionary(forKey: colorsKey) as? [String: String]) ?? [:]
        let previous = category.palette
        if let other = TaskCategory.allCases.first(where: { $0 != category && $0.palette == color }) {
            colors[other.rawValue] = previous == other.standardPalette ? nil : previous.rawValue
        }
        colors[category.rawValue] = color == category.standardPalette ? nil : color.rawValue
        defaults.set(colors, forKey: colorsKey)
    }

    static func setSymbol(_ symbol: String, for category: TaskCategory) {
        var symbols = (defaults.dictionary(forKey: symbolsKey) as? [String: String]) ?? [:]
        symbols[category.rawValue] = symbol == category.standardSymbol ? nil : symbol
        defaults.set(symbols, forKey: symbolsKey)
    }

    /// Every category back to its own colour and symbol.
    static func reset() {
        defaults.removeObject(forKey: colorsKey)
        defaults.removeObject(forKey: symbolsKey)
    }

    static var isChanged: Bool {
        !((defaults.dictionary(forKey: colorsKey) ?? [:]).isEmpty && (defaults.dictionary(forKey: symbolsKey) ?? [:]).isEmpty)
    }
}

/// Counts changes to the categories' colours and symbols, so views that draw them (read from the
/// settings, which SwiftUI does not watch) redraw when one changes.
@MainActor
@Observable
final class CategoryStyleChanges {
    static let shared = CategoryStyleChanges()
    private(set) var count = 0
    func changed() { count += 1 }
}
