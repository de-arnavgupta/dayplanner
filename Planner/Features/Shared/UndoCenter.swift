import Observation
import SwiftData
import SwiftUI

/// Everything stored on a task (and its subtasks) at one moment, so a move or delete can be put back.
struct PlannerTaskSnapshot: Equatable {
    struct Subtask: Equatable {
        let id: UUID
        let title: String
        let isCompleted: Bool
        let sortOrder: Int
        let startMinuteOfDay: Int?
    }

    let id: UUID
    let title: String
    let notes: String
    let iconName: String
    let colorToken: String
    let categoryRaw: String
    let dayKey: String?
    let startMinuteOfDay: Int?
    let durationMinutes: Int
    let isCompleted: Bool
    let isAllDay: Bool
    let isBookendAnchor: Bool
    let allDayOrder: Int
    let inboxOrder: Int
    let recurrenceRaw: String
    let recurrenceEndDayKey: String?
    let recurrenceWeekdays: [Int]
    let excludedDayKeys: [String]
    let completedDayKeys: [String]
    let energyImpactRaw: String
    let alertOffsets: [Int]
    let alertAtEnd: Bool
    let allDayAlertOn: Bool
    let allDayAlertMinute: Int?
    let customSoundName: String
    let location: String?
    let externalSourceRaw: String
    let externalIdentifier: String?
    let externalFingerprint: String?
    let isHiddenLocally: Bool
    let createdAt: Date
    let subtasks: [Subtask]

    init(_ task: PlannerTask) {
        id = task.id
        title = task.title
        notes = task.notes
        iconName = task.iconName
        colorToken = task.colorToken
        categoryRaw = task.categoryRaw
        dayKey = task.dayKey
        startMinuteOfDay = task.startMinuteOfDay
        durationMinutes = task.durationMinutes
        isCompleted = task.isCompleted
        isAllDay = task.isAllDay
        isBookendAnchor = task.isBookendAnchor
        allDayOrder = task.allDayOrder
        inboxOrder = task.inboxOrder
        recurrenceRaw = task.recurrenceRaw
        recurrenceEndDayKey = task.recurrenceEndDayKey
        recurrenceWeekdays = task.recurrenceWeekdays
        excludedDayKeys = task.excludedDayKeys
        completedDayKeys = task.completedDayKeys
        energyImpactRaw = task.energyImpactRaw
        alertOffsets = task.alertOffsets
        alertAtEnd = task.alertAtEnd
        allDayAlertOn = task.allDayAlertOn
        allDayAlertMinute = task.allDayAlertMinute
        customSoundName = task.customSoundName
        location = task.location
        externalSourceRaw = task.externalSourceRaw
        externalIdentifier = task.externalIdentifier
        externalFingerprint = task.externalFingerprint
        isHiddenLocally = task.isHiddenLocally
        createdAt = task.createdAt
        subtasks = task.subtasks.map {
            Subtask(id: $0.id, title: $0.title, isCompleted: $0.isCompleted, sortOrder: $0.sortOrder, startMinuteOfDay: $0.startMinuteOfDay)
        }
    }

    /// Puts the task back as it was: updates it if it still exists, or inserts it again if it was deleted.
    func restore(in context: ModelContext) {
        let taskID = id
        let task: PlannerTask
        if let existing = try? context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.id == taskID })).first {
            task = existing
        } else {
            task = PlannerTask(id: id, title: title)
            context.insert(task)
            // Only for a task that was gone. One still here keeps its own, which says what Calendar
            // has now: a move already written there must be seen as changed again once undone.
            task.externalFingerprint = externalFingerprint
        }
        task.title = title
        task.notes = notes
        task.iconName = iconName
        task.colorToken = colorToken
        task.categoryRaw = categoryRaw
        task.dayKey = dayKey
        task.startMinuteOfDay = startMinuteOfDay
        task.durationMinutes = durationMinutes
        task.isCompleted = isCompleted
        task.isAllDay = isAllDay
        task.isBookendAnchor = isBookendAnchor
        task.allDayOrder = allDayOrder
        task.inboxOrder = inboxOrder
        task.recurrenceRaw = recurrenceRaw
        task.recurrenceEndDayKey = recurrenceEndDayKey
        task.recurrenceWeekdays = recurrenceWeekdays
        task.excludedDayKeys = excludedDayKeys
        task.completedDayKeys = completedDayKeys
        task.energyImpactRaw = energyImpactRaw
        task.alertOffsets = alertOffsets
        task.alertAtEnd = alertAtEnd
        task.allDayAlertOn = allDayAlertOn
        task.allDayAlertMinute = allDayAlertMinute
        task.customSoundName = customSoundName
        task.location = location
        task.externalSourceRaw = externalSourceRaw
        task.externalIdentifier = externalIdentifier
        task.isHiddenLocally = isHiddenLocally
        task.createdAt = createdAt

        // Subtasks: drop ones added since, put back changed or removed ones.
        let keep = Set(subtasks.map(\.id))
        for subtask in task.subtasks where !keep.contains(subtask.id) {
            context.delete(subtask)
        }
        task.subtasks.removeAll { !keep.contains($0.id) }
        for saved in subtasks {
            if let subtask = task.subtasks.first(where: { $0.id == saved.id }) {
                subtask.title = saved.title
                subtask.isCompleted = saved.isCompleted
                subtask.sortOrder = saved.sortOrder
                subtask.startMinuteOfDay = saved.startMinuteOfDay
            } else {
                task.subtasks.append(TaskSubtask(
                    id: saved.id,
                    title: saved.title,
                    isCompleted: saved.isCompleted,
                    sortOrder: saved.sortOrder,
                    startMinuteOfDay: saved.startMinuteOfDay
                ))
            }
        }
    }
}

/// The last move or delete that can be undone, shown as a short-lived bar above the tab bar.
/// Views record the tasks they're about to change; Undo puts those tasks back as they were.
@MainActor
@Observable
final class UndoCenter {
    static let shared = UndoCenter()

    struct Entry: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let snapshots: [PlannerTaskSnapshot]
        /// Tasks the change made (a duplicate, one day of a repeating task moved on its own),
        /// which Undo deletes.
        var insertedIDs: [UUID] = []
    }

    private(set) var entry: Entry?

    /// Call before changing `tasks`, with what the change will say once done ("Moved to 08:00").
    func record(_ message: String, before tasks: [PlannerTask], inserting insertedIDs: [UUID] = []) {
        entry = Entry(message: message, snapshots: tasks.map(PlannerTaskSnapshot.init), insertedIDs: insertedIDs)
    }

    func undo(in context: ModelContext) {
        guard let entry else { return }
        for snapshot in entry.snapshots {
            snapshot.restore(in: context)
        }
        if !entry.insertedIDs.isEmpty {
            let ids = entry.insertedIDs
            let made = (try? context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
            for task in made { context.delete(task) }
        }
        try? context.save()
        self.entry = nil
    }

    /// No Undo for the last change: it reached somewhere Undo can't reach (Calendar).
    func clear() {
        entry = nil
    }

    /// Clears the bar, unless a newer change has replaced it in the meantime.
    func dismiss(_ id: Entry.ID) {
        if entry?.id == id { entry = nil }
    }
}

/// "Moved to 08:00 · Undo", in glass above the tab bar. Leaves after a few seconds on its own.
struct UndoToast: View {
    let entry: UndoCenter.Entry
    let onUndo: () -> Void
    let onExpire: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(entry.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PlannerTheme.inkPrimary)
                .lineLimit(1)
            Button("Undo", action: onUndo)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PlannerTheme.accentText)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 2)
        .adaptiveGlass(in: .capsule)
        .accessibilityElement(children: .contain)
        .task(id: entry.id) {
            // VoiceOver users get longer to reach the button.
            let seconds = UIAccessibility.isVoiceOverRunning ? 12 : 6
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { onExpire() }
        }
    }
}
