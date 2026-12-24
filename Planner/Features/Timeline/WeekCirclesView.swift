import SwiftData
import SwiftUI

/// The week as a list you can read: a row a day, each with a small copy of the day's dial (gray
/// while ahead, coloured as tasks happen, and on today the hand) and the day's tasks by name, each
/// with its symbol in its colour and struck through once done. The week's total is beneath.
///
/// Tap a day and it zooms open into that day's full page, which goes back to the week. An empty
/// day is one short line with a + of its own; hold any day to open it on Today, add a
/// task on it or move one of its tasks to another day. The weeks either side are a swipe away, in a
/// pager.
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

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var modelContext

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
                                .listRowBackground(rowBackground(day.day, weekend: run.isWeekend))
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
        /// Nothing for an all-day one.
        var startMinute: Int?
        /// The task itself, where `id` may be that of its place on the day.
        var taskID: UUID?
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
            Entry(id: $0.id, title: $0.title, symbol: $0.iconName, colorToken: $0.colorToken, isDone: $0.isCompleted(on: dayKey), taskID: $0.id)
        } + blocks.map {
            Entry(id: $0.id, title: $0.title, symbol: $0.iconName, colorToken: $0.colorToken, isDone: $0.isCompleted, startMinute: $0.startMinute, taskID: $0.taskID)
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

    private func isPast(_ day: Date) -> Bool { day < calendar.startOfDay(for: .now) }

    /// Today stands out most: its row is washed with the app's colour, on a weekend too.
    @ViewBuilder
    private func rowBackground(_ day: Date, weekend: Bool) -> some View {
        if calendar.isDateInToday(day) {
            PlannerTheme.elevatedSurface.overlay(PlannerTheme.liveIndicator.opacity(0.14))
        } else {
            weekend ? PlannerTheme.weekendCard : PlannerTheme.elevatedSurface
        }
    }

    /// The day's name, date and a note on one line, or on two where the text is too large for one.
    private func heading(_ day: DaySummary, isToday: Bool, color: Color) -> some View {
        let shortDate = day.day.formatted(.dateTime.day().month(.abbreviated))
        let name = Text(day.day.formatted(.dateTime.weekday(.wide)))
            .font(.headline)
            .foregroundStyle(color)
        let date = Text(isToday ? "Today, \(shortDate)" : shortDate)
            .font(.subheadline)
            .foregroundStyle(PlannerTheme.inkSecondary)
        // A day still to come says when it starts, the names beneath showing how full it is; today
        // and the days gone by say how much of them is done.
        let isAhead = !isToday && !isPast(day.day)
        let note = Text(day.entries.isEmpty ? "" : isAhead ? Self.startText(day) : Self.caption(day, isPast: isPast(day.day)))
            .font(.footnote)
            .foregroundStyle(PlannerTheme.inkSecondary)

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                name.fixedSize()
                date.fixedSize()
                Spacer(minLength: 8)
                note.fixedSize()
            }
            VStack(alignment: .leading, spacing: 0) {
                name
                date
                if !day.entries.isEmpty { note }
            }
        }
    }

    private func row(_ day: DaySummary, weekend: Bool = false) -> some View {
        let isToday = calendar.isDateInToday(day.day)
        // A little darker than on the plain paper, to read as well on today's washed row.
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor.readable(minimumContrast: 5.5)
        // A day still to come with nothing on it has its own +, one tap from planning it.
        let invites = day.entries.isEmpty && !isPast(day.day)
        let starts = !isToday && !isPast(day.day) && !day.entries.isEmpty ? [Self.startText(day)] : []

        let isEmpty = day.entries.isEmpty
        // Days gone by are quieter, so the eye goes to today and what is ahead.
        let color = isToday ? accent
            : isPast(day.day) ? PlannerTheme.inkSecondary
            : weekend ? PlannerTheme.weekendTint : PlannerTheme.inkPrimary

        return NavigationLink(value: WeekDayRoute(day: day.day)) {
            HStack(alignment: isEmpty && !typeSize.isAccessibilitySize ? .center : .top, spacing: 14) {
                // An empty day is one short line with a plain ring, as large as the rest: smaller,
                // it looks like a box to tick. It runs into the row's margins to keep the row short.
                MiniDayDial(date: day.day, allTasks: allTasks, diameter: 44, showsBookends: !isEmpty)
                    .opacity(isPast(day.day) ? 0.7 : 1)
                    .padding(.top, isEmpty ? 0 : 2)
                    .padding(.vertical, isEmpty && !typeSize.isAccessibilitySize ? -4 : 0)

                VStack(alignment: .leading, spacing: 3) {
                    heading(day, isToday: isToday, color: color)
                    if isEmpty {
                        // Very large text needs the row's whole width, so the + goes beneath it.
                        if invites, typeSize.isAccessibilitySize { addButton(day.day, accent: accent) }
                    } else {
                        fittingNames(day.entries, isPast: isPast(day.day))
                            .font(.subheadline)
                    }
                }

                if invites, !typeSize.isAccessibilitySize { addButton(day.day, accent: accent) }
            }
            .padding(.vertical, isEmpty ? 0 : 4)
            .contentShape(.rect)
            .matchedTransitionSource(id: day.day, in: zoom)
        }
        .contextMenu {
            Button("Open on Today", systemImage: "circle.circle") { onOpenOnToday(day.day) }
            Button("Add a Task", systemImage: "plus") { onAdd(day.day) }
            if !isEmpty { moveMenu(day) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((isToday ? "Today, " : "") + day.day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(([Self.caption(day, isPast: isPast(day.day))] + starts + day.entries.map { $0.isDone ? "\($0.title), done" : $0.title }).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            Button("Open on Today") { onOpenOnToday(day.day) }
            Button("Add a task") { onAdd(day.day) }
        }
    }

    private func addButton(_ day: Date, accent: Color) -> some View {
        Button { onAdd(day) } label: {
            Image(systemName: "plus")
                .font(.body.weight(.medium))
                .foregroundStyle(accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        // The full touch area, without making the short row any taller.
        .padding(.vertical, typeSize.isAccessibilitySize ? 2 : -10)
    }

    /// Each of the day's tasks, and for each the days it can go to: today and the six after it.
    private func moveMenu(_ day: DaySummary) -> some View {
        let from = DayKeyFormatter.string(from: day.day)
        let today = calendar.startOfDay(for: .now)
        let targets: [String] = (0..<7)
            .compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .map { DayKeyFormatter.string(from: $0) }
            .filter { $0 != from }
        return Menu("Move a Task", systemImage: "arrow.right") {
            ForEach(day.entries) { entry in
                Menu(entry.title, systemImage: entry.symbol) {
                    ForEach(targets, id: \.self) { target in
                        Button(TaskQuickActions.dayName(target)) {
                            guard let task = allTasks.first(where: { $0.id == entry.taskID }) else { return }
                            TaskQuickActions.move(task, from: from, toDay: target, in: modelContext)
                        }
                    }
                }
            }
        }
    }

    /// As many of the day's tasks as fit in two lines, and how many more there are.
    private func fittingNames(_ entries: [Entry], isPast: Bool) -> some View {
        let lines = typeSize.isAccessibilitySize ? 4 : 2
        // The full line, cut at the last line allowed, gives the room; over it goes the most that
        // fits there whole.
        return names(entries, isPast: isPast)
            .lineLimit(lines)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .overlay(alignment: .topLeading) {
                ViewThatFits(in: .vertical) {
                    names(entries, isPast: isPast)
                    // Two lines never hold more than a few names, so no more are tried.
                    ForEach(Array((1..<max(1, min(entries.count, 9))).reversed()), id: \.self) { shown in
                        names(Array(entries.prefix(shown)), isPast: isPast, more: entries.count - shown)
                    }
                    names(entries, isPast: isPast).lineLimit(lines)
                }
            }
    }

    /// The day's tasks in a line that wraps: each with its symbol in its colour, a done one
    /// struck through and quieter, and all of a day gone by quieter.
    private func names(_ entries: [Entry], isPast: Bool, more: Int = 0) -> Text {
        let line = entries.enumerated().reduce(Text(verbatim: "")) { line, item in
            let (index, entry) = item
            let isQuiet = entry.isDone || isPast
            let color = TaskColorStyle(token: entry.colorToken).badgeColor.readable()
            let symbol = Text(Image(systemName: entry.symbol)).foregroundStyle(color.opacity(isQuiet ? 0.6 : 1))
            // A short name is kept whole on its line; a long one may break where it must.
            let title = entry.title.count <= 24 ? entry.title.replacingOccurrences(of: " ", with: "\u{00A0}") : entry.title
            let name = Text(verbatim: title)
                .strikethrough(entry.isDone)
                .foregroundStyle(isQuiet ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
            // A wide gap between tasks and a no-break space inside one, so a line breaks between them.
            let gap = index == 0 ? "" : "\u{2003}"
            return Text("\(line)\(gap)\(symbol)\u{00A0}\(name)")
        }
        guard more > 0 else { return line }
        let rest = Text(verbatim: "+\(more)\u{00A0}more").foregroundStyle(PlannerTheme.inkSecondary)
        return Text("\(line)\u{2003}\(rest)")
    }

    /// "From 9:30", when the day's first timed task starts, "At 9:30" where it is the only task, or
    /// "All day" where none has a time.
    static func startText(_ day: DaySummary) -> String {
        guard let first = day.entries.compactMap(\.startMinute).min() else { return "All day" }
        return (day.tasks == 1 ? "At " : "From ") + DayKeyFormatter.formatTime(minuteOfDay: first)
    }

    /// "3 of 5 done", "5 tasks", "1 task" or "Nothing planned"; "5 not done" for a day gone by
    /// with nothing ticked. The all-day ones count too: they are named in the row with the rest.
    static func caption(_ day: DaySummary, isPast: Bool = false) -> String {
        if day.tasks == 0 { return "Nothing planned" }
        if day.done > 0 { return "\(day.done) of \(day.tasks) done" }
        if isPast { return "\(day.tasks) not done" }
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

    /// "21 Dec – 27 Dec", in the order of day and month used where the person lives, and short
    /// enough to be read whole beside the bar's buttons, across a new month or year too.
    static func rangeText(_ days: [Date], calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        guard let first = days.first, let last = days.last else { return "" }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        style = style.day().month(.abbreviated)
        return "\(first.formatted(style)) – \(last.formatted(style))"
    }

    static func days(of date: Date, calendar: Calendar) -> [Date] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else { return [calendar.startOfDay(for: date)] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
    }
}

/// A day opened from the week.
struct WeekDayRoute: Hashable {
    let day: Date
}
