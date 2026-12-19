import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

enum SpotlightIndexer {
    static let domainIdentifier = "com.arnavgupta.dayplanner.tasks"

    /// What each task looked like when it was last indexed in this run, to index only what changed.
    @MainActor private static var indexedSignatures: [UUID: Int]?

    @MainActor
    static func reindex(tasks: [PlannerTask]) async {
        let index = CSSearchableIndex.default()
        let visible = Array(tasks.filter { !$0.isHiddenLocally }.prefix(200))
        var signatures: [UUID: Int] = [:]
        for task in visible {
            signatures[task.id] = signature(of: task)
        }

        guard let previous = indexedSignatures else {
            // First sync of this run: start from a clean domain, since the last run may have left items.
            try? await index.deleteSearchableItems(withDomainIdentifiers: [domainIdentifier])
            let items = visible.map(searchableItem(for:))
            if !items.isEmpty {
                try? await index.indexSearchableItems(items)
            }
            indexedSignatures = signatures
            return
        }

        let changed = visible.filter { previous[$0.id] != signatures[$0.id] }
        let removed = previous.keys.filter { signatures[$0] == nil }.map(\.uuidString)
        if !removed.isEmpty {
            try? await index.deleteSearchableItems(withIdentifiers: removed)
        }
        if !changed.isEmpty {
            try? await index.indexSearchableItems(changed.map(searchableItem(for:)))
        }
        indexedSignatures = signatures
    }

    /// The fields the Spotlight entry shows.
    @MainActor
    private static func signature(of task: PlannerTask) -> Int {
        var hasher = Hasher()
        hasher.combine(task.title)
        hasher.combine(task.notes)
        hasher.combine(task.startMinuteOfDay)
        hasher.combine(task.isAllDay)
        hasher.combine(task.durationMinutes)
        hasher.combine(task.dayKey)
        hasher.combine(task.recurrence)
        // "Today" turns into "Yesterday" overnight.
        hasher.combine(DayKeyFormatter.string(from: Date()))
        return hasher.finalize()
    }

    @MainActor
    private static func searchableItem(for task: PlannerTask) -> CSSearchableItem {
        let attrs = CSSearchableItemAttributeSet(contentType: .item)
        attrs.title = task.title
        var subtitleParts: [String] = []
        // With its day: "Today, 20:00" (MIN-15.1).
        subtitleParts.append(TaskWhen.describe(task))
        subtitleParts.append(DayKeyFormatter.formatDuration(minutes: task.durationMinutes))
        if !task.notes.isEmpty {
            subtitleParts.append(task.notes)
        }
        attrs.contentDescription = subtitleParts.joined(separator: ", ")

        return CSSearchableItem(
            uniqueIdentifier: task.id.uuidString,
            domainIdentifier: domainIdentifier,
            attributeSet: attrs
        )
    }
}
