import Foundation
import SwiftData

/// Putting one task inside another as a subtask. The editor's Move Into menu and VoiceOver both
/// go through here, so they behave the same. (Dragging a task onto another no longer does this:
/// it kept catching tasks that were only being carried past.)
@MainActor
/// Another task on the same day that this one can go inside.
struct NestTarget: Equatable, Identifiable {
    let id: UUID
    let title: String
}

enum TaskNesting {
    /// Whether a task can go inside another: a different task, not the wake-up or bedtime anchor,
    /// and longer than the one going in (a subtask is a step of something bigger).
    nonisolated static func canNest(
        childID: UUID,
        childDuration: Int,
        parentID: UUID,
        parentDuration: Int,
        parentIsBookend: Bool
    ) -> Bool {
        !parentIsBookend && parentID != childID && parentDuration > childDuration
    }

    /// The timed tasks on `date` that `child` could go inside, earliest first.
    static func candidates(for child: PlannerTask, on date: Date, among tasks: [PlannerTask]) -> [PlannerTask] {
        tasks
            .filter { parent in
                !parent.isAllDay
                    && parent.startMinuteOfDay != nil
                    && !parent.isHiddenLocally
                    && parent.occurs(on: date)
                    && canNest(
                        childID: child.id,
                        childDuration: child.durationMinutes,
                        parentID: parent.id,
                        parentDuration: parent.durationMinutes,
                        parentIsBookend: parent.isBookendAnchor
                    )
            }
            .sorted { ($0.startMinuteOfDay ?? 0) < ($1.startMinuteOfDay ?? 0) }
    }

    /// Adds `child` to `parent` as a subtask and takes it off the timeline. A repeating task gives up
    /// only the occurrence on `dayKey`, not the whole series; a calendar event is hidden, not deleted.
    /// The subtask keeps the task's start time as data rather than in its name.
    static func nest(_ child: PlannerTask, into parent: PlannerTask, on dayKey: String?, in context: ModelContext) {
        guard child.id != parent.id else { return }
        UndoCenter.shared.record("Added \(child.title) to \(parent.title)", before: [child, parent])
        let isDone = dayKey.map { child.isCompleted(on: $0) } ?? child.isCompleted
        parent.subtasks.append(
            TaskSubtask(
                title: child.title,
                isCompleted: isDone,
                sortOrder: parent.sortedSubtasks.count,
                startMinuteOfDay: child.startMinuteOfDay
            )
        )
        if child.isExternal {
            child.isHiddenLocally = true
        } else if child.recurrence != .none, let dayKey {
            if !child.excludedDayKeys.contains(dayKey) { child.excludedDayKeys.append(dayKey) }
        } else {
            context.delete(child)
        }
        try? context.save()
    }
}
