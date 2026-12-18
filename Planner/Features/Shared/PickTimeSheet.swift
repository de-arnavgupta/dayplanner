import SwiftUI

/// A day on the calendar and, for a timed task, its start: "Pick a Time" for a late task, and
/// "Plan" for an Inbox task. Opens on the next free time, so a confirm alone takes it.
struct PickTimeSheet: View {
    /// What the sheet does: moves a late task, or plans an Inbox one.
    enum Purpose {
        case move, plan
    }

    let title: String
    /// False for an all-day task: only the day is picked.
    let pickTime: Bool
    var purpose: Purpose = .move
    let onPick: (_ day: Date, _ minute: Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var when: Date

    init(title: String, startingAt start: Date, pickTime: Bool, purpose: Purpose = .move, onPick: @escaping (_ day: Date, _ minute: Int) -> Void) {
        self.title = title
        self.pickTime = pickTime
        self.purpose = purpose
        self.onPick = onPick
        _when = State(initialValue: start)
    }

    var body: some View {
        let today = Calendar.current.startOfDay(for: .now)

        NavigationStack {
            Form {
                Section {
                    DatePicker("Day", selection: $when, in: today..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    if pickTime {
                        DatePicker("Starts", selection: $when, displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text(purpose == .move
                         ? "Moves \u{201C}\(title)\u{201D} here."
                         : "Plans \u{201C}\(title)\u{201D} here. It leaves the Inbox.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            .navigationTitle(purpose == .move ? "Pick a Time" : "Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if #available(iOS 26.0, *) {
                        Button("Cancel", systemImage: "xmark", role: .close) { dismiss() }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetConfirmButton(title: purpose == .move ? "Move" : "Plan") {
                        let calendar = Calendar.current
                        onPick(calendar.startOfDay(for: when), DayKeyFormatter.minuteOfDay(from: when))
                        dismiss()
                    }
                }
            }
        }
        .plannerSheetTint()
        .presentationDetents([.large])
    }
}
