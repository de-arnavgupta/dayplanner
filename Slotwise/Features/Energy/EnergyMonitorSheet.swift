import SwiftData
import SwiftUI

struct EnergyMonitorSheet: View {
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
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: date)
        let summary = TimelineLayoutEngine.computeEnergySummary(
            forTimedBlocks: blocks,
            dailyLimit: preferences.dailyEnergyLimit
        )
        let draining = blocks.filter { $0.energyPoints > 0 }
        let recharging = blocks.filter { $0.energyPoints < 0 }

        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        Gauge(value: min(Double(summary.dailyLimit), Double(summary.netUsedPoints)), in: 0...Double(summary.dailyLimit)) {
                            Text("Energy Used Today")
                                .slotwiseText(.headline, weight: .bold)
                        } currentValueLabel: {
                            Text("\(summary.netUsedPoints) of \(summary.dailyLimit)")
                                .slotwiseText(.title3, weight: .bold, monospacedDigits: true)
                        }
                        .gaugeStyle(.accessoryLinearCapacity)
                        .tint(summary.isOverloaded ? SlotwiseTheme.destructiveRed : TaskPaletteColor.sage.baseColor)

                        // How the number is reached, so "0 of 100" beside a recharge isn't a riddle.
                        if summary.isOverloaded {
                            Label("Today takes more than your daily limit. Add a break, or move a task to the Inbox.", systemImage: "exclamationmark.triangle.fill")
                                .slotwiseText(.caption, weight: .medium)
                                .foregroundStyle(SlotwiseTheme.destructiveRed)
                        } else if draining.isEmpty && recharging.isEmpty {
                            Text("No task today has an energy level. New tasks get one from their type, such as work or exercise; set it for any task under Energy.")
                                .slotwiseText(.caption)
                                .foregroundStyle(SlotwiseTheme.inkSecondary)
                        } else {
                            Text("Tasks that take effort use energy; breaks and rest give it back. Today's tasks use \(summary.drainedPoints) and give back \(summary.rechargedPoints), which leaves \(summary.netUsedPoints) of your \(summary.dailyLimit) used.")
                                .slotwiseText(.caption, monospacedDigits: true)
                                .foregroundStyle(SlotwiseTheme.inkSecondary)
                        }

                        Text("Your daily limit is set in Settings, under Day.")
                            .slotwiseText(.caption)
                            .foregroundStyle(SlotwiseTheme.inkTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(SlotwiseTheme.elevatedSurface, in: .rect(cornerRadius: 20, style: .continuous))

                    if !draining.isEmpty {
                        energyBreakdownSection(title: "Uses Energy", blocks: draining, isRecharge: false)
                    }

                    if !recharging.isEmpty {
                        energyBreakdownSection(title: "Gives Energy Back", blocks: recharging, isRecharge: true)
                    }
                }
                .padding(18)
            }
            .background(SlotwiseTheme.paperCanvas.ignoresSafeArea())
            .navigationTitle("Energy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetConfirmButton(title: "Done") { dismiss() }
                }
            }
        }
    }

    private func energyBreakdownSection(title: String, blocks: [TimelineRenderBlock], isRecharge: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .slotwiseText(.subheadline, weight: .bold)
                .foregroundStyle(SlotwiseTheme.inkSecondary)

            ForEach(blocks) { block in
                HStack(spacing: 12) {
                    Capsule()
                        .fill(TaskColorStyle(token: block.colorToken).badgeColor)
                        .frame(width: 28, height: 36)
                        .overlay {
                            Image(systemName: block.iconName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                        }

                    Text(block.title)
                        .slotwiseText(.subheadline, weight: .semibold)
                        .foregroundStyle(SlotwiseTheme.inkPrimary)

                    Spacer()

                    HStack(spacing: 3) {
                        Text(isRecharge ? "+\(abs(block.energyPoints))" : "-\(block.energyPoints)")
                        Image(systemName: "bolt.fill")
                            .imageScale(.small)
                    }
                    .slotwiseText(.subheadline, weight: .bold, monospacedDigits: true)
                    .foregroundStyle(isRecharge ? SlotwiseTheme.energyRecharge : SlotwiseTheme.liveIndicator)
                }
                .padding(12)
                .background(SlotwiseTheme.elevatedSurface, in: .rect(cornerRadius: 16, style: .continuous))
            }
        }
    }
}
