import SwiftUI

/// The week as a list you can read: a row a day, each with a small copy of the day's dial (gray
/// while ahead, coloured as tasks happen, and on today the hand) and the day's tasks by name, each
/// with its symbol in its colour and struck through once done. The week's total is beneath.
///
/// Tap a day and it zooms open into that day's full page, which goes back to the week. Hold a day
/// to open it on Today or add a task on it. The weeks either side are a swipe away, in a pager.
struct WeekCirclesView: View {
    let anchorDate: Date
    let allTasks: [PlannerTask]
    /// Shared with the day page the rows zoom into.
    let zoom: Namespace.ID
    /// Go to the day on the Today tab.
    let onOpenOnToday: (Date) -> Void
    /// Add a task on the day.
    let onAdd: (Date) -> Void
    /// Whether this is the week on screen, of those in the pager.
    var isCurrent = true

    private var calendar: Calendar { .current }
    private var preferences: AppPreferences { .shared }

    var body: some View {
        let days = Self.days(of: anchorDate, calendar: calendar)

        TimelineView(.everyMinute) { _ in
            let summaries = days.map(summary(of:))

            // The weekdays in one card and the weekend in its own, tinted and headed, so it stands
            // apart. Runs of days, in the week's order: where a week starts on Sunday, that
            // Sunday and the Saturday at the end each make a weekend card.
            let runs = Self.runs(summaries, calendar: calendar)
            List {
                ForEach(runs.indices, id: \.self) { index in
                    let run = runs[index]
                    let isLast = index == runs.count - 1
                    Section {
                        ForEach(run.days) { day in
                            row(day, weekend: run.isWeekend)
                                .listRowBackground(run.isWeekend ? PlannerTheme.weekendCard : PlannerTheme.elevatedSurface)
                        }
                    } header: {
                        if run.isWeekend {
                            Label("Weekend", systemImage: "beach.umbrella.fill")
                                .fontWeight(.semibold)
                                .foregroundStyle(PlannerTheme.weekendTint)
                        }
                    } footer: {
                        if isLast {
                            Text(Self.weekTotal(summaries))
                        }
                    }
                }
            }
            .listSectionSpacing(.compact)
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 4, for: .scrollContent)
            .contentMargins(.bottom, 96, for: .scrollContent)
        }
    }

    // MARK: A day

    /// One of the day's tasks, by name.
    struct Entry: Identifiable {
        let id: UUID
        let title: String
        let symbol: String
        let colorToken: String
        let isDone: Bool
    }

    /// One day as it will be drawn.
    struct DaySummary: Identifiable {
        let day: Date
        /// The all-day ones first, then the rest in the order they happen; Wake Up and Bedtime left out.
        let entries: [Entry]
        var id: Date { day }
        /// Every task of the day, all-day ones too, and how many of them are done.
        var tasks: Int { entries.count }
        var done: Int { entries.filter(\.isDone).count }
    }

    private func summary(of day: Date) -> DaySummary {
        let dayKey = DayKeyFormatter.string(from: day)
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
            .sorted { ($0.startMinute, $0.durationMinutes) < ($1.startMinute, $1.durationMinutes) }
            .filter { !$0.isBookendAnchor }
        let allDay = allTasks
            .filter { $0.isAllDay && !$0.isHiddenLocally && $0.occurs(on: day, calendar: calendar) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let entries = allDay.map {
            Entry(id: $0.id, title: $0.title, symbol: $0.iconName, colorToken: $0.colorToken, isDone: $0.isCompleted(on: dayKey))
        } + blocks.map {
            Entry(id: $0.id, title: $0.title, symbol: $0.iconName, colorToken: $0.colorToken, isDone: $0.isCompleted)
        }
        return DaySummary(day: day, entries: entries)
    }

    /// Days in a row that are all weekdays, or all weekend.
    struct Run {
        let isWeekend: Bool
        var days: [DaySummary]
    }

    static func runs(_ days: [DaySummary], calendar: Calendar) -> [Run] {
        var runs: [Run] = []
        for day in days {
            let weekend = calendar.isDateInWeekend(day.day)
            if let last = runs.indices.last, runs[last].isWeekend == weekend {
                runs[last].days.append(day)
            } else {
                runs.append(Run(isWeekend: weekend, days: [day]))
            }
        }
        return runs
    }

    private func row(_ day: DaySummary, weekend: Bool = false) -> some View {
        let isToday = calendar.isDateInToday(day.day)
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor.readable()

        return NavigationLink(value: WeekDayRoute(day: day.day)) {
            HStack(alignment: .top, spacing: 14) {
                MiniDayDial(date: day.day, allTasks: allTasks, diameter: 44)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(day.day.formatted(.dateTime.weekday(.wide)))
                            .font(.headline)
                            .foregroundStyle(isToday ? accent : weekend ? PlannerTheme.weekendTint : PlannerTheme.inkPrimary)
                            .fixedSize()
                        Text(day.day.formatted(.dateTime.day().month(.abbreviated)))
                            .font(.subheadline)
                            .foregroundStyle(PlannerTheme.inkSecondary)
                        Spacer(minLength: 8)
                        if !day.entries.isEmpty {
                            Text(Self.caption(day))
                                .font(.footnote)
                                .foregroundStyle(PlannerTheme.inkSecondary)
                                .lineLimit(1)
                        }
                    }
                    if day.entries.isEmpty {
                        Text("Nothing planned")
                            .font(.subheadline)
                            .foregroundStyle(PlannerTheme.inkSecondary)
                    } else {
                        names(day.entries)
                            .font(.subheadline)
                            .lineLimit(2)
                    }
                }
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
            .matchedTransitionSource(id: day.day, in: zoom)
        }
        .contextMenu {
            Button("Open on Today", systemImage: "circle.circle") { onOpenOnToday(day.day) }
            Button("Add a Task", systemImage: "plus") { onAdd(day.day) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((isToday ? "Today, " : "") + day.day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(([Self.caption(day)] + day.entries.map { $0.isDone ? "\($0.title), done" : $0.title }).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            Button("Open on Today") { onOpenOnToday(day.day) }
            Button("Add a task") { onAdd(day.day) }
        }
    }

    /// The day's tasks in a line that wraps: each with its symbol in its colour, a done one
    /// struck through and quieter.
    private func names(_ entries: [Entry]) -> Text {
        entries.enumerated().reduce(Text(verbatim: "")) { line, item in
            let (index, entry) = item
            let color = TaskColorStyle(token: entry.colorToken).badgeColor.readable()
            let symbol = Text(Image(systemName: entry.symbol)).foregroundStyle(color.opacity(entry.isDone ? 0.6 : 1))
            // A short name is kept whole on its line; a long one may break where it must.
            let title = entry.title.count <= 24 ? entry.title.replacingOccurrences(of: " ", with: "\u{00A0}") : entry.title
            let name = Text(verbatim: title)
                .strikethrough(entry.isDone)
                .foregroundStyle(entry.isDone ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
            // A wide gap between tasks and a no-break space inside one, so a line breaks between them.
            let gap = index == 0 ? "" : "\u{2003}"
            return Text("\(line)\(gap)\(symbol)\u{00A0}\(name)")
        }
    }

    /// "3 of 5 done", "5 tasks", "1 task" or "Nothing planned". The all-day ones count too: they
    /// are named in the row with the rest.
    static func caption(_ day: DaySummary) -> String {
        if day.tasks == 0 { return "Nothing planned" }
        if day.done > 0 { return "\(day.done) of \(day.tasks) done" }
        return day.tasks == 1 ? "1 task" : "\(day.tasks) tasks"
    }

    /// The week in one line, beneath the days.
    static func weekTotal(_ days: [DaySummary]) -> String {
        let tasks = days.map(\.tasks).reduce(0, +)
        let done = days.map(\.done).reduce(0, +)
        if tasks == 0 { return "Nothing planned this week" }
        return (tasks == 1 ? "1 task" : "\(tasks) tasks") + " this week, \(done) done"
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
