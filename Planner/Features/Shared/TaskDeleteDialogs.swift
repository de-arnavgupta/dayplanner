import SwiftData
import SwiftUI

/// How much of a repeating task to delete, seen from one of its days.
enum RecurringDeleteScope: CaseIterable {
    case thisOccurrence
    case futureOccurrences
    case entireSeries

    var title: String {
        switch self {
        case .thisOccurrence: "Delete This Occurrence Only"
        case .futureOccurrences: "Delete All Future Occurrences"
        case .entireSeries: "Delete Entire Series"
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
            "Delete Recurring Task",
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
