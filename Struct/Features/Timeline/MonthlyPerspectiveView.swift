import SwiftUI

struct MonthlyPerspectiveView: View {
    let anchorDate: Date
    let allTasks: [PlannerTask]
    let onSelectDay: (Date) -> Void
    /// Set when the screen around this grid already shows the month: the grid then leaves its own
    /// title out and its arrows ask the owner to move by a month.
    var onShiftMonth: ((Int) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var displayedMonthOffset = 0
    private var calendar: Calendar { .current }
    private var preferences: AppPreferences { .shared }

    var body: some View {
        let targetMonth = calendar.date(byAdding: .month, value: displayedMonthOffset, to: anchorDate) ?? anchorDate
        let monthInterval = calendar.dateInterval(of: .month, for: targetMonth)
        let firstOfMonth = monthInterval?.start ?? targetMonth
        let daysInMonth = calendar.range(of: .day, in: .month, for: firstOfMonth)?.count ?? 30
        let firstWeekday = (calendar.component(.weekday, from: firstOfMonth) - calendar.firstWeekday + 7) % 7
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let monthDays = (0..<daysInMonth).compactMap { calendar.date(byAdding: .day, value: $0, to: firstOfMonth) }
        let dotTokens = TimelineLayoutEngine.dotColorTokens(for: monthDays, tasks: allTasks, calendar: calendar)

        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    if onShiftMonth == nil {
                        let year = Text(firstOfMonth.formatted(.dateTime.year())).foregroundStyle(accent.readable())
                        Text("\(firstOfMonth.formatted(.dateTime.month(.wide))) \(year)")
                            .foregroundStyle(StructTheme.inkPrimary)
                            .font(.title3.weight(.bold))
                    }

                    Spacer()

                    HStack(spacing: 0) {
                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            if let onShiftMonth { onShiftMonth(-1) } else { displayedMonthOffset -= 1 }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Previous month")

                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            if let onShiftMonth { onShiftMonth(1) } else { displayedMonthOffset += 1 }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Next month")
                    }
                }
                .padding(.horizontal, 4)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 12) {
                    // Index-based ids: "T" and "S" appear twice, and duplicate ids made SwiftUI drop them.
                    // Rotated to the locale's first weekday so headers line up with the date columns.
                    ForEach(Array(weekdayHeaderSymbols.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(StructTheme.inkSecondary)
                    }

                    ForEach(0..<firstWeekday, id: \.self) { _ in
                        Color.clear.frame(height: 44)
                    }

                    ForEach(1...daysInMonth, id: \.self) { dayNumber in
                        if let dayDate = calendar.date(byAdding: .day, value: dayNumber - 1, to: firstOfMonth) {
                            let isSelected = calendar.isDate(dayDate, inSameDayAs: anchorDate)
                            let isToday = calendar.isDateInToday(dayDate)
                            let dots = (dotTokens[DayKeyFormatter.string(from: dayDate, calendar: calendar)] ?? [])
                                .map { TaskColorStyle(token: $0).badgeColor }

                            Button {
                                onSelectDay(dayDate)
                            } label: {
                                VStack(spacing: 4) {
                                    Text("\(dayNumber)")
                                        .font(.subheadline.weight(isSelected || isToday ? .bold : .medium).monospacedDigit())
                                        .foregroundStyle(
                                            isSelected
                                                ? StructTheme.paperCanvas
                                                : (isToday ? accent.readable() : StructTheme.inkPrimary)
                                        )
                                        .frame(width: 28, height: 28)
                                        .background {
                                            if isSelected {
                                                Circle().fill(StructTheme.inkPrimary)
                                            }
                                        }

                                    HStack(spacing: -2) {
                                        if dots.isEmpty {
                                            Circle().fill(Color.clear).frame(width: 7, height: 7)
                                        } else {
                                            ForEach(Array(dots.prefix(3).enumerated()), id: \.offset) { _, color in
                                                Circle()
                                                    .fill(color.opacity(0.85))
                                                    .frame(width: 7, height: 7)
                                                    .overlay(
                                                        Circle().strokeBorder(StructTheme.paperCanvas, lineWidth: 1)
                                                    )
                                            }
                                        }
                                    }
                                    .frame(height: 8)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 110)
        }
    }

    private var weekdayHeaderSymbols: [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        let shift = (calendar.firstWeekday - 1) % symbols.count
        return Array(symbols[shift...] + symbols[..<shift])
    }

}

struct MonthCalendarSheet: View {
    @Binding var selectedDate: Date
    @Binding var perspective: TimelinePerspective
    let allTasks: [PlannerTask]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                // Choosing a perspective applies it to the main timeline and closes the sheet,
                // so the change is visible immediately instead of only behind the sheet.
                Picker("View", selection: Binding(
                    get: { perspective },
                    set: { newValue in
                        AudioHapticEngine.shared.playSelectionTick()
                        perspective = newValue
                        dismiss()
                    }
                )) {
                    ForEach(TimelinePerspective.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 18)
                .padding(.top, 8)

                MonthlyPerspectiveView(
                    anchorDate: selectedDate,
                    allTasks: allTasks,
                    onSelectDay: { day in
                        AudioHapticEngine.shared.playSelectionTick()
                        selectedDate = day
                        perspective = .daily
                        dismiss()
                    }
                )
            }
            .background(StructTheme.elevatedSurface.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    // A plain close, not the accent: in coral it read as a delete.
                    .tint(StructTheme.inkPrimary)
                    .accessibilityLabel("Close")
                }
            }
            .navigationTitle("Go to Date")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
