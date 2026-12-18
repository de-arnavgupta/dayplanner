import Foundation
import SwiftData

/// Gives every task a category, and its category's colour. Tasks made before categories have
/// none: they get the one their title suggests. Runs at launch, after the day's backup, so the
/// backup still holds the colours they had.
@MainActor
enum TaskCategorizing {
    /// The tasks that have no category yet, or whose colour is not their category's.
    static func needingCategory(in tasks: [PlannerTask]) -> [PlannerTask] {
        tasks.filter { $0.categoryRaw.isEmpty || $0.colorToken != $0.category.colorToken }
    }

    /// Sets each one's category (keeping one already chosen) and saves. Returns how many changed.
    @discardableResult
    static func assignMissing(_ tasks: [PlannerTask], in context: ModelContext) -> Int {
        let changing = needingCategory(in: tasks)
        guard !changing.isEmpty else { return 0 }
        for task in changing { task.category = task.category }
        try? context.save()
        return changing.count
    }
}
