import SwiftData
import SwiftUI

/// A day's energy in words (7.10): what is planned, the longest tiring stretch, whether it is
/// more than the person wants, and which tasks are tiring and which restful. No points.
struct EnergySheet: View {
    let date: Date

    @Environment(\.dismiss) private var dismiss
    /// The day's own tasks plus repeating ones (which may fall on it), not every task in the store.
    @Query private var allTasks: [PlannerTask]

    init(date: Date) {
        self.date = date
        let dayKey = DayKeyFormatter.string(from: date)
        let oneOff = RecurrenceFrequency.none.rawValue
        _allTasks = Query(filter: #Predicate<PlannerTask> { $0.dayKey == dayKey || $0.recurrenceRaw != oneOff })
    }
    @State private var preferences = AppPreferences.shared

    var body: some View {
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: date).filter { !$0.isBookendAnchor }
        let day = EnergyDay.make(blocks: blocks, limitHours: preferences.tiringHoursLimit)
        let tiring = blocks.filter { $0.energyImpact.feel == .tiring }
        let restful = blocks.filter { $0.energyImpact.feel == .restful }

        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(day.plannedSentence)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(PlannerTheme.inkPrimary)
                        if let stretch = day.stretchSentence {
                            Text(stretch)
                                .foregroundStyle(PlannerTheme.inkPrimary)
                        }
                        if day.isOver {
                            Label("More than your \(day.limitHours) tiring hours. A restful task between them, or moving one to another day, would help.", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline)
                                .foregroundStyle(PlannerTheme.destructiveRed.readable(against: PlannerTheme.elevatedSurface))
                        }
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                } header: {
                    Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                } footer: {
                    if tiring.isEmpty && restful.isEmpty {
                        Text("Mark a task Restful or Tiring under Energy in the task.")
                    } else {
                        Text("You are told when a day has more than \(day.limitHours) tiring hours; change that in Settings, under Energy.")
                    }
                }

                if !tiring.isEmpty {
                    Section("Tiring") {
                        ForEach(tiring) { row($0) }
                    }
                }
                if !restful.isEmpty {
                    Section("Restful") {
                        ForEach(restful) { row($0) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas.ignoresSafeArea())
            .navigationTitle("Energy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetConfirmButton(title: "Done") { dismiss() }
                }
            }
        }
    }

    private func row(_ block: TimelineRenderBlock) -> some View {
        HStack(spacing: 12) {
            Image(systemName: block.iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(TaskColorStyle(token: block.colorToken).badgeColor, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(block.title)
                    .foregroundStyle(PlannerTheme.inkPrimary)
                Text("\(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute)) to \(DayKeyFormatter.formatTime(minuteOfDay: (block.startMinute + block.durationMinutes) % 1440))")
                    .font(.subheadline)
                    .foregroundStyle(PlannerTheme.inkSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
