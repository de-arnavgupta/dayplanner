import SwiftData
import SwiftUI

/// A day and a time for one Inbox task: the short way to plan it, beside dragging it to the timeline.
struct InboxPlanSheet: View {
    let task: PlannerTask

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var date = InboxPlanSheet.nextQuarterHour()
    @State private var durationMinutes: Int

    init(task: PlannerTask) {
        self.task = task
        _durationMinutes = State(initialValue: max(5, task.durationMinutes))
    }

    /// Opens on today's first free time, rather than the next quarter hour, which may be taken (B14).
    private func proposeFreeTime() {
        let today = Date()
        let everything = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        let minute = FreeTime.start(for: task, on: today, among: everything)
        let start = Calendar.current.startOfDay(for: today)
        date = Calendar.current.date(byAdding: .minute, value: minute, to: start) ?? date
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Day", selection: $date, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                    DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                    Stepper(value: $durationMinutes, in: 5...720, step: 5) {
                        Text("Length: \(DayKeyFormatter.formatDuration(minutes: durationMinutes))")
                    }
                } footer: {
                    Text("The task moves from the Inbox to that day's timeline.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            .onAppear(perform: proposeFreeTime)
            .navigationTitle(task.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .tint(PlannerTheme.inkPrimary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetConfirmButton(title: "Plan", action: plan)
                }
            }
        }
    }

    private func plan() {
        let minute = TimelineLayoutEngine.snap(minute: DayKeyFormatter.minuteOfDay(from: date))
        let dayName = Calendar.current.isDateInToday(date)
            ? "today"
            : date.formatted(.dateTime.weekday(.wide))
        UndoCenter.shared.record(
            "Planned for \(dayName), \(DayKeyFormatter.formatTime(minuteOfDay: minute))",
            before: [task]
        )
        task.dayKey = DayKeyFormatter.string(from: date)
        task.isAllDay = false
        task.startMinuteOfDay = minute
        task.durationMinutes = durationMinutes
        try? modelContext.save()
        AudioHapticEngine.shared.playSelectionTick()
        dismiss()
    }

    /// The next quarter hour from now, so the sheet opens on a time that is still ahead.
    static func nextQuarterHour(after now: Date = Date(), calendar: Calendar = .current) -> Date {
        // Drop the seconds first: `date(bySetting: .second ...)` searches forward and would land
        // a minute late.
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let onTheMinute = calendar.date(from: parts) ?? now
        let add = 15 - (parts.minute ?? 0) % 15
        return calendar.date(byAdding: .minute, value: add, to: onTheMinute) ?? onTheMinute
    }
}
