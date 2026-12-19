import SwiftData
import SwiftUI

/// How much of a repeating task to delete, seen from one of its days.
enum RecurringDeleteScope: CaseIterable {
    case thisOccurrence
    case futureOccurrences
    case entireSeries

    var title: String {
        switch self {
        case .thisOccurrence: "Delete This One"
        case .futureOccurrences: "Delete This and Later Ones"
        case .entireSeries: "Delete All"
        }
    }
}

extension PlannerTask {
    /// Deletes the occurrence on `date`, every occurrence from `date` on, or the whole series.
    func deleteRecurring(_ scope: RecurringDeleteScope, on date: Date, in context: ModelContext, calendar: Calendar = .current) {
        switch scope {
        case .thisOccurrence:
            let key = DayKeyFormatter.string(from: date, calendar: calendar)
            if !excludedDayKeys.contains(key) {
                excludedDayKeys.append(key)
            }
        case .futureOccurrences:
            if let dayBefore = calendar.date(byAdding: .day, value: -1, to: date) {
                recurrenceEndDayKey = DayKeyFormatter.string(from: dayBefore, calendar: calendar)
            }
        case .entireSeries:
            context.delete(self)
        }
        try? context.save()
    }
}

extension View {
    /// The one dialog for deleting a repeating task: this occurrence, the ones after it, or all of it.
    /// `onDeleted` runs after any of the three; Cancel just closes it.
    func recurringDeleteDialog(
        isPresented: Binding<Bool>,
        task: PlannerTask?,
        on date: Date,
        onDeleted: @escaping () -> Void
    ) -> some View {
        modifier(RecurringDeleteDialog(isPresented: isPresented, task: task, date: date, onDeleted: onDeleted))
    }
}

private struct RecurringDeleteDialog: ViewModifier {
    @Binding var isPresented: Bool
    let task: PlannerTask?
    let date: Date
    let onDeleted: () -> Void

    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Delete Repeating Task",
            isPresented: $isPresented,
            titleVisibility: .visible
        ) {
            if let task {
                ForEach(RecurringDeleteScope.allCases, id: \.self) { scope in
                    Button(scope.title, role: .destructive) {
                        UndoCenter.shared.record("Deleted \(task.title)", before: [task])
                        task.deleteRecurring(scope, on: date, in: modelContext)
                        AudioHapticEngine.shared.playDeleteFeedback()
                        onDeleted()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

extension PlannerTask {
    /// A copy of a Calendar event, whose deletion asks about the event too.
    var isCalendarCopy: Bool { externalSource == .appleCalendar }

    /// Deletes a copied event or reminder here only: kept out of sight rather than removed, so the
    /// next read of Calendar does not bring it back. Undo puts it back.
    @MainActor
    func hideCopy(in context: ModelContext) {
        UndoCenter.shared.record("Deleted \(title)", before: [self])
        isHiddenLocally = true
        try? context.save()
        AudioHapticEngine.shared.playDeleteFeedback()
    }
}

extension View {
    /// Deleting a copy of a Calendar event asks, each time, whether the event goes from Calendar
    /// too (user's choice, 19 Dec 2026). Here only can be undone; in Calendar too can't, and says
    /// so. A copy whose event can't be changed (a subscribed calendar) is only offered Here Only.
    func calendarDeleteDialog(task: Binding<PlannerTask?>, onDeleted: @escaping () -> Void = {}) -> some View {
        modifier(CalendarDeleteDialog(task: task, onDeleted: onDeleted))
    }
}

private struct CalendarDeleteDialog: ViewModifier {
    @Binding var task: PlannerTask?
    let onDeleted: () -> Void

    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Also delete “\(task?.title ?? "")” from Calendar?",
            isPresented: Binding(get: { task != nil }, set: { if !$0 { task = nil } }),
            titleVisibility: .visible,
            presenting: task
        ) { task in
            if EventKitImporter.shared.canDeleteEvent(of: task) {
                Button("Delete Here and in Calendar", role: .destructive) {
                    if EventKitImporter.shared.deleteEvent(of: task) {
                        UndoCenter.shared.clear()
                        modelContext.delete(task)
                        try? modelContext.save()
                        AudioHapticEngine.shared.playDeleteFeedback()
                    } else {
                        task.hideCopy(in: modelContext)
                    }
                    onDeleted()
                }
            }
            Button("Delete Here Only", role: .destructive) {
                task.hideCopy(in: modelContext)
                onDeleted()
            }
            Button("Cancel", role: .cancel) {}
        } message: { task in
            if !EventKitImporter.shared.canDeleteEvent(of: task) {
                Text("Its calendar can't be changed from this app, so it stays in Calendar.")
            } else if EventKitImporter.shared.isRepeating(task) {
                Text("It repeats in Calendar: only this time would be deleted there, on all your devices. That can't be undone.")
            } else {
                Text("In Calendar it would go on all your devices, and that can't be undone.")
            }
        }
    }
}
