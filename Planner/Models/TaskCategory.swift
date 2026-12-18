import Foundation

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

    /// Seven hues spread round the wheel at one lightness, so no two are confused and none is
    /// the gray of a task still ahead.
    var palette: TaskPaletteColor {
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

    /// Shown beside the name in the category picker.
    var symbol: String {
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
