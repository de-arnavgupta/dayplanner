import SwiftUI

/// "Pick a Time" for a late task: a day on the calendar and, for a timed task, its start. Opens on
/// the free time the Move menu would choose, so a confirm alone does what Next Free Time does.
struct PickTimeSheet: View {
    let title: String
    /// False for an all-day task: only the day is picked.
    let pickTime: Bool
    let onPick: (_ day: Date, _ minute: Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var when: Date

    init(title: String, startingAt start: Date, pickTime: Bool, onPick: @escaping (_ day: Date, _ minute: Int) -> Void) {
        self.title = title
        self.pickTime = pickTime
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
                    Text("Moves \u{201C}\(title)\u{201D} here.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            .navigationTitle("Pick a Time")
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
                    SheetConfirmButton(title: "Move") {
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
