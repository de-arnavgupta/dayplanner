import SwiftData
import SwiftUI

/// The week: seven days, each a straight line across the waking hours, one under the other on one
/// even scale, so days can be compared at a glance. A task is a pill on its day's line, drawn as on
/// the dial: gray while ahead, its own color once done, muted when missed.
///
/// Tap a day's line to open its tasks beneath it, in place. On the open day, tap a task's pill to
/// find its row, or free time to add a task there. Tap a date to go to that day on Today.
struct WeekStripsView: View {
    let anchorDate: Date
    let allTasks: [PlannerTask]
    /// Go to the day on Today, scrolled to the task if one is given.
    let onOpenDay: (Date, UUID?) -> Void
    /// Add a task on the day at the minute.
    let onAdd: (Date, Int) -> Void
    /// The day picked in the week, which becomes the app's selected date.
    let onPickDay: (Date) -> Void
    let onShiftWeek: (Int) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    /// The open day's list is closed (by tapping its line again).
    @State private var isClosed = false
    /// The task found from its pill, whose row is marked.
    @State private var markedBlockID: UUID?

    private var calendar: Calendar { .current }
    private var preferences: AppPreferences { .shared }

    /// Width of the dates column, and of the strip's ends inside its row.
    private static let dateWidth: CGFloat = 46

    var body: some View {
        let days = Self.days(of: anchorDate, calendar: calendar)
        let blocksByDay = days.map { day in
            TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
                .sorted { ($0.startMinute, $0.durationMinutes) < ($1.startMinute, $1.durationMinutes) }
        }
        let scale = WeekStripScale(
            spans: blocksByDay.flatMap { $0 }.map { ($0.startMinute, $0.startMinute + max($0.durationMinutes, 0)) },
            fallbackWake: preferences.wakeMinuteOfDay,
            fallbackSleep: preferences.sleepMinuteOfDay
        )
        let tasksByID = Dictionary(allTasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let openDay = isClosed ? nil : days.first { calendar.isDate($0, inSameDayAs: anchorDate) }

        TimelineView(.periodic(from: .now, by: 30)) { context in
            let nowSecond = DayKeyFormatter.secondOfDay(from: context.date, calendar: calendar)
            List {
                Section {
                    axis(scale)
                        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 0, trailing: 16))
                    ForEach(Array(days.enumerated()), id: \.element) { index, day in
                        let blocks = blocksByDay[index]
                        let relation = TimelineLayoutEngine.dayRelation(for: day, relativeTo: context.date, calendar: calendar)
                        dayRow(day, blocks: blocks, scale: scale, relation: relation, nowSecond: nowSecond, isOpen: day == openDay)
                        if day == openDay {
                            dayList(day, blocks: blocks, tasksByID: tasksByID, relation: relation)
                        }
                    }
                } footer: {
                    Text("Tap a day to see its tasks. On an open day, tap a task to name it, or free time to add one there.")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 4, for: .scrollContent)
            .simultaneousGesture(weekSwipe)
        }
        .onChange(of: anchorDate) { old, new in
            // Another day picked opens it; the week stays as it was otherwise.
            if !calendar.isDate(old, inSameDayAs: new) { isClosed = false; markedBlockID = nil }
        }
    }

    // MARK: Hours

    /// The hour labels above the days, every three hours, on the days' scale.
    private func axis(_ scale: WeekStripScale) -> some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: Self.dateWidth, height: 1)
            GeometryReader { proxy in
                ForEach(scale.labelledHours, id: \.self) { hour in
                    Text(Self.hourLabel(hour))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(PlannerTheme.inkSecondary)
                        .fixedSize()
                        .position(x: scale.x(hour * 60, width: proxy.size.width), y: proxy.size.height / 2)
                }
            }
            .frame(height: 18)
        }
        .accessibilityHidden(true)
    }

    // MARK: A day

    private func dayRow(
        _ day: Date,
        blocks: [TimelineRenderBlock],
        scale: WeekStripScale,
        relation: DayRelation,
        nowSecond: Int,
        isOpen: Bool
    ) -> some View {
        let isToday = calendar.isDateInToday(day)
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let allDay = allTasks.filter { $0.isAllDay && !$0.isHiddenLocally && $0.occurs(on: day, calendar: calendar) }.count
        let tasks = blocks.filter { !$0.isBookendAnchor }
        let done = tasks.filter(\.isCompleted).count

        return HStack(spacing: 8) {
            // The date: a tap goes to the day on Today.
            Button {
                onOpenDay(day, nil)
            } label: {
                VStack(spacing: 0) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isToday ? accent.readable() : PlannerTheme.inkSecondary)
                    Text(day.formatted(.dateTime.day()))
                        .font(.title3.weight(isToday ? .bold : .semibold).monospacedDigit())
                        .foregroundStyle(isToday ? accent.readable() : PlannerTheme.inkPrimary)
                    if allDay > 0 {
                        Text("\(allDay) all-day")
                            .font(.caption2)
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(width: Self.dateWidth)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { proxy in
                    strip(blocks, scale: scale, width: proxy.size.width, height: proxy.size.height,
                          relation: relation, nowSecond: nowSecond)
                        .contentShape(.rect)
                        .onTapGesture { location in
                            tapStrip(day, x: location.x, width: proxy.size.width, blocks: blocks, scale: scale, isOpen: isOpen)
                        }
                }
                .frame(height: Self.stripHeight(lanes: WeekStripScale.laneCount(for: blocks)))

                // The pill tapped, named in place: tap it again to open it on Today.
                if isOpen, let marked = blocks.first(where: { $0.id == markedBlockID }) {
                    Text("\(marked.title), \(DayKeyFormatter.formatTimeRange(startMinute: marked.startMinute, durationMinutes: marked.durationMinutes))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(PlannerTheme.inkPrimary)
                        .lineLimit(1)
                        .padding(.bottom, 4)
                        .transition(.opacity)
                }
            }
        }
        .listRowBackground(isOpen ? Color(uiColor: .tertiarySystemFill) : nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(Self.summary(tasks: tasks.count, done: done, allDay: allDay))
        .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(isOpen ? "Shows its tasks below." : "Shows its tasks.")
        .accessibilityAction { pick(day) }
        .accessibilityActions {
            Button("Open \(day.formatted(.dateTime.weekday(.wide))) on Today") { onOpenDay(day, nil) }
            Button("Add a task on \(day.formatted(.dateTime.weekday(.wide)))") {
                onAdd(day, Self.firstFreeMinute(in: blocks, scale: scale))
            }
        }
    }

    private static func summary(tasks: Int, done: Int, allDay: Int) -> String {
        var parts: [String] = []
        parts.append(tasks == 0 ? "Nothing planned" : tasks == 1 ? "1 task" : "\(tasks) tasks")
        if done > 0 { parts.append("\(done) done") }
        if allDay > 0 { parts.append("\(allDay) all-day") }
        return parts.joined(separator: ", ")
    }

    /// The day's line, its tasks as pills (a second row above for tasks at the same time), calendar
    /// events as thin bands, and on today a mark for now.
    private func strip(
        _ blocks: [TimelineRenderBlock],
        scale: WeekStripScale,
        width: CGFloat,
        height: CGFloat,
        relation: DayRelation,
        nowSecond: Int
    ) -> some View {
        let tasks = blocks.filter { !$0.isBookendAnchor }
        let lanes = WeekStripScale.lanes(for: tasks.map { ($0.startMinute, $0.startMinute + $0.durationMinutes) })
        let wake = blocks.first { $0.isBookendAnchor && $0.startMinute < 720 }?.startMinute ?? scale.startMinute
        let sleep = blocks.last { $0.isBookendAnchor && $0.startMinute >= 720 }?.startMinute ?? scale.endMinute
        let baseY = height - Self.pillHeight / 2 - 2
        let wakeX = scale.x(wake, width: width), sleepX = scale.x(min(sleep, scale.endMinute), width: width)

        return ZStack(alignment: .topLeading) {
            // The waking day, as the dial's line.
            Capsule()
                .fill(Color(.systemGray4))
                .frame(width: max(2, sleepX - wakeX), height: 2)
                .offset(x: wakeX, y: baseY - 1)

            ForEach(Array(tasks.enumerated()), id: \.element.id) { index, block in
                let lane = lanes[index]
                let start = scale.x(block.startMinute, width: width)
                let end = scale.x(block.startMinute + block.durationMinutes, width: width)
                let pillWidth = max(Self.pillHeight * 0.6, end - start - 1.5)
                let y = baseY - CGFloat(lane) * (Self.pillHeight + Self.laneGap)
                if block.isExternal {
                    // A calendar event: a thin band, as inside the dial's line.
                    Capsule()
                        .fill(TaskColorStyle(token: block.colorToken).badgeColor.opacity(0.7))
                        .frame(width: pillWidth, height: 4)
                        .offset(x: start, y: y - 2)
                } else {
                    pill(block, state: DayDialDayView.state(of: block, relation: relation, nowSecond: nowSecond),
                         width: pillWidth, marked: block.id == markedBlockID)
                        .offset(x: start, y: y - Self.pillHeight / 2)
                }
            }

            // Now, on today, while it is inside the hours shown.
            if relation == .today, (scale.startMinute...scale.endMinute).contains(nowSecond / 60) {
                let x = scale.x(nowSecond / 60, width: width)
                Capsule()
                    .fill(PlannerTheme.inkPrimary)
                    .frame(width: 2, height: height)
                    .offset(x: x - 1)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .animation(reduceMotion ? nil : PlannerMotion.snappy, value: blocks.map(\.startMinute))
    }

    /// One task on its day's line, colored by the same rule as the dial.
    private func pill(_ block: TimelineRenderBlock, state: DayDialPill.State, width: CGFloat, marked: Bool) -> some View {
        let color = TaskColorStyle(token: block.colorToken).badgeColor
        let gray = Color(.systemGray3)
        return ZStack(alignment: .leading) {
            Capsule().fill(gray)
            switch state {
            case .done:
                Capsule().fill(color)
            case .missed:
                Capsule().fill(color.opacity(0.5))
            case .running(let fraction):
                Capsule().fill(color)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: width * max(0, min(1, fraction)))
                    }
            case .upcoming:
                EmptyView()
            }
        }
        .frame(width: width, height: Self.pillHeight)
        .overlay {
            if marked {
                Capsule().strokeBorder(PlannerTheme.inkPrimary, lineWidth: 2)
            }
        }
    }

    private static let pillHeight: CGFloat = 18
    private static let laneGap: CGFloat = 3

    private static func stripHeight(lanes: Int) -> CGFloat {
        max(44, CGFloat(max(1, lanes)) * (pillHeight + laneGap) + 10)
    }

    // MARK: Tapping a line

    private func tapStrip(_ day: Date, x: CGFloat, width: CGFloat, blocks: [TimelineRenderBlock], scale: WeekStripScale, isOpen: Bool) {
        AudioHapticEngine.shared.playSelectionTick()
        guard isOpen else {
            pick(day)
            return
        }
        let minute = scale.minute(atX: x, width: width)
        // A pill under the finger (with a little room for small ones): mark its row.
        let slack = Int((8 / max(1, width)) * CGFloat(scale.endMinute - scale.startMinute))
        if let hit = blocks
            .filter({ !$0.isBookendAnchor && !$0.isExternal })
            .first(where: { $0.startMinute - slack <= minute && minute <= $0.startMinute + $0.durationMinutes + slack }) {
            if markedBlockID == hit.id {
                onOpenDay(day, hit.taskID)
            } else {
                withAnimation(reduceMotion ? nil : PlannerMotion.snappy) { markedBlockID = hit.id }
            }
            return
        }
        // Free time: add a task there, on the quarter hour.
        onAdd(day, min(1440 - 15, max(0, (minute / 15) * 15)))
    }

    private func pick(_ day: Date) {
        withAnimation(reduceMotion ? nil : PlannerMotion.snappy) {
            if calendar.isDate(day, inSameDayAs: anchorDate) {
                isClosed.toggle()
            } else {
                isClosed = false
                onPickDay(day)
            }
            markedBlockID = nil
        }
    }

    /// The start of the first free quarter hour from wake, for adding without a tap on the line.
    private static func firstFreeMinute(in blocks: [TimelineRenderBlock], scale: WeekStripScale) -> Int {
        var minute = ((scale.startMinute + 14) / 15) * 15
        let busy = blocks.filter { !$0.isBookendAnchor }.map { ($0.startMinute, $0.startMinute + $0.durationMinutes) }
        while minute < scale.endMinute - 15 {
            if !busy.contains(where: { $0.0 < minute + 15 && minute < $0.1 }) { return minute }
            minute += 15
        }
        return scale.startMinute
    }

    // MARK: The open day's tasks

    @ViewBuilder
    private func dayList(_ day: Date, blocks: [TimelineRenderBlock], tasksByID: [UUID: PlannerTask], relation: DayRelation) -> some View {
        let dayKey = DayKeyFormatter.string(from: day, calendar: calendar)
        let tasks = blocks.filter { !$0.isBookendAnchor }
        if tasks.isEmpty {
            Text("Nothing planned. Tap the line to add a task.")
                .font(.subheadline)
                .foregroundStyle(PlannerTheme.inkSecondary)
                .padding(.leading, Self.dateWidth + 8)
        }
        ForEach(tasks) { block in
            let style = TaskColorStyle(token: block.colorToken)
            let canTick = !block.isExternal
            Button {
                onOpenDay(day, block.taskID)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: block.iconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                        .frame(width: 26, height: 34)
                        .background(style.badgeColor.opacity(block.isCompleted ? 0.5 : 1), in: .capsule)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(block.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(block.isCompleted ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                            .strikethrough(block.isCompleted)
                        Text(DayKeyFormatter.formatTimeRange(startMinute: block.startMinute, durationMinutes: block.durationMinutes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(PlannerTheme.inkSecondary)
                    }
                    Spacer(minLength: 0)
                    if canTick, let task = tasksByID[block.taskID] {
                        Button {
                            PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
                                task.toggleCompleted(on: dayKey)
                                try? modelContext.save()
                            }
                            if task.isCompleted(on: dayKey) {
                                AudioHapticEngine.shared.playCompletionFeedback()
                            } else {
                                AudioHapticEngine.shared.playSelectionTick()
                            }
                        } label: {
                            Image(systemName: block.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(block.isCompleted ? style.badgeColor : Color(uiColor: .tertiaryLabel))
                                .contentTransition(.symbolEffect(.replace))
                                .contentShape(.circle.inset(by: -10))
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(block.isCompleted ? "Mark incomplete" : "Mark complete")
                    }
                }
                .padding(.leading, Self.dateWidth + 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .listRowBackground(block.id == markedBlockID ? style.badgeColor.opacity(0.18) : nil)
            .accessibilityHint("Opens the day on Today.")
        }
        Button("Open \(day.formatted(.dateTime.weekday(.wide)))") {
            onOpenDay(day, nil)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.leading, Self.dateWidth + 8)
    }

    // MARK: Swiping weeks

    private var weekSwipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                guard abs(dx) > 70, abs(dx) > abs(dy) * 1.5 else { return }
                AudioHapticEngine.shared.playSelectionTick()
                onShiftWeek(dx < 0 ? 1 : -1)
            }
    }

    // MARK: Helpers

    static func days(of date: Date, calendar: Calendar) -> [Date] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else { return [calendar.startOfDay(for: date)] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
    }

    private static func hourLabel(_ hour: Int) -> String {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour % 24
        let date = Calendar.current.date(from: components) ?? Date()
        let label = date.formatted(.dateTime.hour())
        // A 24-hour phone gets plain numbers, "7" not "07", as on the dial.
        return Int(label).map(String.init) ?? label
    }
}

/// The week's one time scale: every hour the same width, from the week's earliest start to its
/// latest end, whole hours either side.
struct WeekStripScale: Equatable {
    let startMinute: Int
    let endMinute: Int

    init(spans: [(Int, Int)], fallbackWake: Int, fallbackSleep: Int) {
        let sleep = fallbackSleep <= fallbackWake ? 1440 : fallbackSleep
        let earliest = min(fallbackWake, spans.map(\.0).min() ?? fallbackWake)
        let latest = max(sleep, spans.map(\.1).max() ?? sleep)
        startMinute = max(0, (earliest / 60) * 60)
        endMinute = min(1440, max(startMinute + 60, ((latest + 59) / 60) * 60))
    }

    func x(_ minute: Int, width: CGFloat) -> CGFloat {
        let span = CGFloat(max(1, endMinute - startMinute))
        return width * CGFloat(min(endMinute, max(startMinute, minute)) - startMinute) / span
    }

    func minute(atX x: CGFloat, width: CGFloat) -> Int {
        guard width > 0 else { return startMinute }
        let fraction = min(1, max(0, x / width))
        return startMinute + Int((fraction * CGFloat(endMinute - startMinute)).rounded())
    }

    /// Hours to label, every three, inside the scale and clear of its ends.
    var labelledHours: [Int] {
        let first = (startMinute / 60 + 2) / 3 * 3
        return stride(from: max(first, startMinute / 60 + 1), to: endMinute / 60, by: 3).map { $0 }
    }

    /// The row each task takes: the first in which it overlaps nothing already there.
    static func lanes(for spans: [(Int, Int)]) -> [Int] {
        var ends: [Int] = []
        return spans.map { start, end in
            if let free = ends.firstIndex(where: { $0 <= start }) {
                ends[free] = max(end, start + 1)
                return free
            }
            ends.append(max(end, start + 1))
            return ends.count - 1
        }
    }

    static func laneCount(for blocks: [TimelineRenderBlock]) -> Int {
        let tasks = blocks.filter { !$0.isBookendAnchor }
        return (lanes(for: tasks.map { ($0.startMinute, $0.startMinute + $0.durationMinutes) }).max() ?? 0) + 1
    }
}
