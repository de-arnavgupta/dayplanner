import SwiftUI

struct MonthlyPerspectiveView: View {
    /// The day circle, sized with the text so a large text size never cuts a date short.
    @ScaledMetric(relativeTo: .subheadline) private var dayCircle: CGFloat = 28
    let anchorDate: Date
    let allTasks: [PlannerTask]
    let onSelectDay: (Date) -> Void
    /// Set when the screen around this grid already shows the month: the grid then leaves its own
    /// title out and its arrows ask the owner to move by a month.
    var onShiftMonth: ((Int) -> Void)? = nil
    /// Set on the full month screen: the selected day's tasks are listed under the grid, tapping a
    /// day selects it, and this opens a day (from its list, or by tapping the selected day again).
    var onOpenDay: ((Date) -> Void)? = nil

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
                            .foregroundStyle(PlannerTheme.inkPrimary)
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
                            .foregroundStyle(PlannerTheme.inkSecondary)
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
                                if isSelected, let onOpenDay { onOpenDay(dayDate) } else { onSelectDay(dayDate) }
                            } label: {
                                VStack(spacing: 4) {
                                    Text("\(dayNumber)")
                                        .font(.subheadline.weight(isSelected || isToday ? .bold : .medium).monospacedDigit())
                                        .foregroundStyle(
                                            isSelected
                                                ? PlannerTheme.paperCanvas
                                                : (isToday ? accent.readable() : PlannerTheme.inkPrimary)
                                        )
                                        // Two digits always fit: the circle grows with the text up to
                                        // the column's width, then the digits shrink a little rather
                                        // than lose one (B19).
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.6)
                                        .frame(width: min(dayCircle, 42), height: min(dayCircle, 42))
                                        .background {
                                            if isSelected {
                                                Circle().fill(PlannerTheme.inkPrimary)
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
                                                        Circle().strokeBorder(PlannerTheme.paperCanvas, lineWidth: 1)
                                                    )
                                            }
                                        }
                                    }
                                    .frame(height: 8)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .accessibilityShowsLargeContentViewer {
                                Text(dayDate.formatted(.dateTime.day().month(.wide)))
                            }
                            .accessibilityLabel(dayDate.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }

                if let onOpenDay {
                    dayList(for: anchorDate, accent: accent, onOpenDay: onOpenDay)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 110)
        }
    }

    // MARK: Selected day

    private struct DayRow: Identifiable {
        let id: UUID
        let title: String
        let detail: String
        let iconName: String
        let colorToken: String
        let isCompleted: Bool
    }

    private func dayRows(for day: Date) -> [DayRow] {
        let allDay = allTasks
            .filter { $0.isAllDay && !$0.isHiddenLocally && $0.occurs(on: day, calendar: calendar) }
            .map {
                DayRow(
                    id: $0.id, title: $0.title, detail: "All day", iconName: $0.iconName,
                    colorToken: $0.colorToken, isCompleted: $0.isCompleted(on: DayKeyFormatter.string(from: day, calendar: calendar))
                )
            }
        let timed = TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
            .filter { !$0.isBookendAnchor }
            .sorted { $0.startMinute < $1.startMinute }
            .map {
                DayRow(
                    id: $0.id, title: $0.title,
                    detail: DayKeyFormatter.formatTimeRange(startMinute: $0.startMinute, durationMinutes: $0.durationMinutes),
                    iconName: $0.iconName, colorToken: $0.colorToken, isCompleted: $0.isCompleted
                )
            }
        return allDay + timed
    }

    /// The selected day's plan, drawn like the day timeline: a line with each task's pill on it.
    private func dayList(for day: Date, accent: Color, onOpenDay: @escaping (Date) -> Void) -> some View {
        let rows = dayRows(for: day)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.headline)
                    .foregroundStyle(PlannerTheme.inkPrimary)

                Spacer()

                Button("Open Day") { onOpenDay(day) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent.readable())
                    .frame(minHeight: 44)
            }

            if rows.isEmpty {
                Text("Nothing planned. Open the day to add a task.")
                    .font(.subheadline)
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    let style = TaskColorStyle(token: row.colorToken)
                    Button {
                        onOpenDay(day)
                    } label: {
                        HStack(spacing: 14) {
                            Capsule()
                                .fill(style.badgeColor.opacity(row.isCompleted ? 0.45 : 1))
                                .frame(width: 30, height: 40)
                                .overlay {
                                    Image(systemName: row.iconName)
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                                }
                                .padding(.vertical, 6)
                                // The line that joins one task to the next.
                                .background {
                                    Rectangle()
                                        .fill(PlannerTheme.spineLine)
                                        .frame(width: 1.5)
                                        .padding(.top, index == 0 ? 26 : 0)
                                        .padding(.bottom, index == rows.count - 1 ? 26 : 0)
                                }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.detail)
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(PlannerTheme.inkSecondary)
                                Text(row.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(row.isCompleted ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                                    .strikethrough(row.isCompleted, color: PlannerTheme.inkSecondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens this day")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private var weekdayHeaderSymbols: [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        let shift = (calendar.firstWeekday - 1) % symbols.count
        return Array(symbols[shift...] + symbols[..<shift])
    }

}

struct MonthCalendarSheet: View {
    @Binding var selectedDate: Date
    let allTasks: [PlannerTask]
    /// Called once the picked day is set, when it is opened.
    var onOpenDay: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    /// The day picked in the sheet, shown with its plan beneath the month until it is opened.
    @State private var picked: Date?

    var body: some View {
        let shown = picked ?? selectedDate
        NavigationStack {
            VStack(spacing: 8) {
                MonthlyPerspectiveView(
                    anchorDate: shown,
                    allTasks: allTasks,
                    onSelectDay: { day in
                        // A tap picks the day and shows its plan; a second tap, or Open Day, opens it.
                        AudioHapticEngine.shared.playSelectionTick()
                        picked = Calendar.current.startOfDay(for: day)
                    },
                    // The sheet keeps the month: the arrows pick the same day a month over.
                    onShiftMonth: { delta in
                        picked = Calendar.current.date(byAdding: .month, value: delta, to: shown)
                    },
                    onOpenDay: { day in
                        selectedDate = Calendar.current.startOfDay(for: day)
                        onOpenDay()
                        dismiss()
                    }
                )
            }
            .background(PlannerTheme.elevatedSurface.ignoresSafeArea())
            .toolbar {
                if !Calendar.current.isDateInToday(shown) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Today") {
                            AudioHapticEngine.shared.playSelectionTick()
                            picked = Calendar.current.startOfDay(for: Date())
                        }
                        .tint(TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor.readable())
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    // A plain close, not the accent: in coral it read as a delete.
                    .tint(PlannerTheme.inkPrimary)
                    .accessibilityLabel("Close")
                }
            }
            // The month on screen is the title, as the grid leaves its own out.
            .navigationTitle(shown.formatted(.dateTime.month(.wide).year()))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
