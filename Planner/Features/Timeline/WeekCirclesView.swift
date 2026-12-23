import SwiftUI

/// The week: seven small copies of Today's circle, one per day, two to a row. Each is drawn as the
/// day is on Today (the same stretch, the same pills and symbols, gray while ahead and coloured as
/// tasks happen), so the week reads as seven days of the same thing.
///
/// Tap a day and it zooms open into that day's full page, which goes back to the week. Hold a day
/// to open it on Today or add a task on it. The weeks either side are a swipe away, in a pager.
struct WeekCirclesView: View {
    let anchorDate: Date
    let allTasks: [PlannerTask]
    /// Shared with the day page the circles zoom into.
    let zoom: Namespace.ID
    /// Go to the day on the Today tab.
    let onOpenOnToday: (Date) -> Void
    /// Add a task on the day.
    let onAdd: (Date) -> Void
    /// Whether this is the week on screen, of those in the pager.
    var isCurrent = true
    /// Told when the grid leaves its top and when it comes back, so the title can shrink.
    var onScrolledChange: ((Bool) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var width: CGFloat = 0

    private var calendar: Calendar { .current }
    private var preferences: AppPreferences { .shared }

    private static let spacing: CGFloat = 12
    private static let margin: CGFloat = 16
    /// Room round a circle inside its card.
    private static let inset: CGFloat = 10

    /// Two to a row on a phone, more where there is room.
    private var columns: Int { width >= 640 ? 4 : width >= 480 ? 3 : 2 }

    private var cellWidth: CGFloat {
        let usable = width - Self.margin * 2 - Self.spacing * CGFloat(columns - 1)
        return max(120, usable / CGFloat(columns))
    }

    var body: some View {
        let days = Self.days(of: anchorDate, calendar: calendar)

        TimelineView(.periodic(from: .now, by: 30)) { context in
            let nowSecond = DayKeyFormatter.secondOfDay(from: context.date, calendar: calendar)
            let summaries = days.map { summary(of: $0, now: context.date, nowSecond: nowSecond) }

            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columns),
                    spacing: Self.spacing
                ) {
                    ForEach(summaries) { day in
                        cell(day)
                    }
                    weekTotal(summaries)
                }
                .padding(.horizontal, Self.margin)
                .padding(.vertical, 8)
            }
            .reportsScrolled(isCurrent: isCurrent, onScrolledChange)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
    }

    // MARK: A day

    /// One day as it will be drawn.
    struct DaySummary: Identifiable {
        let day: Date
        let pills: [DayDialPill]
        let window: (wake: Int, sleep: Int)
        let tasks: Int
        let done: Int
        let allDay: Int
        var id: Date { day }
    }

    private func summary(of day: Date, now: Date, nowSecond: Int) -> DaySummary {
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
            .sorted { ($0.startMinute, $0.durationMinutes) < ($1.startMinute, $1.durationMinutes) }
        let pills = DayDialPill.pills(
            for: blocks, on: day, now: now, nowSecond: nowSecond, colorScheme: colorScheme, calendar: calendar
        )
        let window = SpatialDragCoordinator.dayWindow(
            in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
            draggedTaskID: nil,
            fallbackWake: preferences.wakeMinuteOfDay,
            fallbackSleep: preferences.sleepMinuteOfDay
        )
        let tasks = blocks.filter { !$0.isBookendAnchor }
        let allDay = allTasks.filter { $0.isAllDay && !$0.isHiddenLocally && $0.occurs(on: day, calendar: calendar) }.count
        return DaySummary(
            day: day,
            pills: pills,
            window: window,
            tasks: tasks.count,
            done: tasks.filter(\.isCompleted).count,
            allDay: allDay
        )
    }

    private func cell(_ day: DaySummary) -> some View {
        let isToday = calendar.isDateInToday(day.day)
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let diameter = cellWidth - Self.inset * 2

        return NavigationLink(value: WeekDayRoute(day: day.day)) {
            VStack(spacing: 6) {
                DayDial(
                    pills: day.pills,
                    wakeMinute: day.window.wake,
                    sleepMinute: day.window.sleep,
                    diameter: diameter,
                    showsHours: false
                ) { _ in
                    VStack(spacing: 0) {
                        Text(day.day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isToday ? accent.readable() : PlannerTheme.inkSecondary)
                        Text(day.day.formatted(.dateTime.day()))
                            .font(.title2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(isToday ? accent.readable() : PlannerTheme.inkPrimary)
                    }
                    // Inside a small fixed circle: it grows as far as the circle has room.
                    .railTextSize()
                }
                .frame(width: diameter, height: diameter)
                // The circle is only a picture here: the whole card is the button.
                .allowsHitTesting(false)

                Text(Self.caption(day))
                    .font(.caption)
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .railTextSize()
            }
            .padding(.vertical, Self.inset)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
            .overlay {
                if isToday {
                    RoundedRectangle(cornerRadius: 22)
                        .strokeBorder(accent.readable(), lineWidth: 2)
                }
            }
            .contentShape(.rect(cornerRadius: 22))
            .matchedTransitionSource(id: day.day, in: zoom)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open on Today", systemImage: "circle.circle") { onOpenOnToday(day.day) }
            Button("Add a Task", systemImage: "plus") { onAdd(day.day) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((isToday ? "Today, " : "") + day.day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(Self.caption(day))
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            Button("Open on Today") { onOpenOnToday(day.day) }
            Button("Add a task") { onAdd(day.day) }
        }
    }

    /// "3 of 5 done, 1 all-day", "5 tasks", or "Nothing planned".
    static func caption(_ day: DaySummary) -> String {
        var parts: [String] = []
        if day.tasks > 0 {
            parts.append(day.done > 0 ? "\(day.done) of \(day.tasks) done" : day.tasks == 1 ? "1 task" : "\(day.tasks) tasks")
        }
        if day.allDay > 0 { parts.append("\(day.allDay) all-day") }
        return parts.isEmpty ? "Nothing planned" : parts.joined(separator: ", ")
    }

    /// The eighth place in the grid: the week in one line.
    private func weekTotal(_ days: [DaySummary]) -> some View {
        let tasks = days.map(\.tasks).reduce(0, +)
        let done = days.map(\.done).reduce(0, +)
        return VStack(spacing: 4) {
            Text(tasks == 1 ? "1 task" : "\(tasks) tasks")
                .font(.title3.weight(.semibold))
                .foregroundStyle(PlannerTheme.inkPrimary)
            Text(tasks == 0 ? "this week" : "\(done) done this week")
                .font(.subheadline)
                .foregroundStyle(PlannerTheme.inkSecondary)
        }
        .multilineTextAlignment(.center)
        .railTextSize()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Weeks

    static func days(of date: Date, calendar: Calendar) -> [Date] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else { return [calendar.startOfDay(for: date)] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
    }
}

/// A day opened from the week.
struct WeekDayRoute: Hashable {
    let day: Date
}

extension DayDialPill {
    /// A day's timed tasks as pills, coloured as far as the day has got.
    static func pills(
        for blocks: [TimelineRenderBlock],
        on day: Date,
        now: Date,
        nowSecond: Int,
        colorScheme: ColorScheme,
        calendar: Calendar = .current
    ) -> [DayDialPill] {
        let relation = TimelineLayoutEngine.dayRelation(for: day, relativeTo: now, calendar: calendar)
        return blocks.map { block in
            let style = TaskColorStyle(token: block.colorToken)
            return DayDialPill(
                id: block.id.uuidString,
                startMinute: block.startMinute,
                endMinute: min(1440, block.startMinute + max(1, block.durationMinutes)),
                color: style.badgeColor,
                onColor: style.onBadgeColor(colorScheme: colorScheme),
                symbol: block.iconName,
                state: DayDialDayView.state(of: block, relation: relation, nowSecond: nowSecond)
            )
        }
    }
}
