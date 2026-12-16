import Foundation
import SwiftData

/// Removes copies that should never exist twice:
/// - two imported items with the same calendar/reminder identifier (from overlapping imports), and
/// - more than one repeating wake-up or bedtime anchor (e.g. a second "Wind Down" every night).
/// The oldest copy is kept so edits and completion history on the original survive.
enum TaskDeduplicator {
    @MainActor
    @discardableResult
    static func removeDuplicates(in context: ModelContext) -> Int {
        let tasks = (try? context.fetch(FetchDescriptor<PlannerTask>())) ?? []
        let doomed = duplicates(among: tasks)
        for task in doomed {
            context.delete(task)
        }
        if !doomed.isEmpty {
            try? context.save()
        }
        return doomed.count
    }

    @MainActor
    static func duplicates(among tasks: [PlannerTask]) -> [PlannerTask] {
        var groups: [String: [PlannerTask]] = [:]
        for task in tasks {
            guard let key = duplicateKey(for: task) else { continue }
            groups[key, default: []].append(task)
        }
        return groups.values.flatMap { group -> [PlannerTask] in
            guard group.count > 1 else { return [] }
            let sorted = group.sorted { $0.createdAt < $1.createdAt }
            return Array(sorted.dropFirst())
        }
    }

    @MainActor
    private static func duplicateKey(for task: PlannerTask) -> String? {
        if let external = task.externalIdentifier, !external.isEmpty {
            return "ext|\(external)"
        }
        if task.isBookendAnchor, task.recurrence != .none {
            // One morning anchor and one evening anchor; identified by their symbol.
            return "bookend|\(task.iconName)"
        }
        return nil
    }
}
