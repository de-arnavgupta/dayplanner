import Foundation
import SwiftData

/// Gives existing tasks their type's colour ("gym" sage, "standup" sky). Settings and the one-time
/// offer on the timeline both run this, so they change the same tasks in the same way.
@MainActor
enum TaskRecoloring {
    /// The tasks whose colour would change, with the colour each would get. Calendar items and the
    /// day's Rise & Shine and Wind Down keep theirs.
    static func changes(in tasks: [PlannerTask]) -> [(task: PlannerTask, token: String)] {
        tasks.compactMap { task in
            guard !task.isExternal, !task.isBookendAnchor else { return nil }
            let token = IconSuggestionEngine.suggestColorToken(for: task.title)
            return token == task.colorToken ? nil : (task, token)
        }
    }

    /// Recolours them and records one Undo step. Returns how many tasks changed.
    @discardableResult
    static func recolor(_ tasks: [PlannerTask], in context: ModelContext) -> Int {
        let changes = changes(in: tasks)
        guard !changes.isEmpty else { return 0 }
        UndoCenter.shared.record(
            changes.count == 1 ? "Recolored 1 task" : "Recolored \(changes.count) tasks",
            before: changes.map(\.task)
        )
        for change in changes { change.task.colorToken = change.token }
        try? context.save()
        return changes.count
    }
}
