import SwiftUI

struct WeeklyPerspectiveView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let anchorDate: Date
    let allTasks: [PlannerTask]
    let onSelectDay: (Date) -> Void
    /// A sideways swipe asks for the next (+1) or previous (-1) week.
    var onShiftWeek: (Int) -> Void = { _ in }

    @State private var lastShiftForward = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.floatingChromeClearance) private var floatingChromeClearance
    /// The task shown in the bottom card and ringed on its spine. Cards page through the week's tasks
    /// in order; swiping moves the ring, tapping a node scrolls the card.
    @State private var selectedItemID: String?
    private var calendar: Calendar { .current }
    private var preferences: AppPreferences { .shared }

    private let leadingRailWidth: CGFloat = 40
    private let nodeSize: CGFloat = 26
    /// Minimum vertical distance between two task nodes in one column so their icons never overlap.
    private let minNodeSpacing: CGFloat = 30

    var body: some View {
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: anchorDate)?.start ?? calendar.startOfDay(for: anchorDate)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let scale = weekScale(days: days)

        let items = weekItems(days: days)

        VStack(spacing: 0) {
          VStack(spacing: 0) {
            dayHeaderStrip(days: days, accent: accent)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 8)

            if items.isEmpty {
                // An empty grid of hour lines says nothing; say what to do instead.
                ContentUnavailableView {
                    Label("Nothing planned this week", systemImage: "calendar")
                } description: {
                    Text("Tap + to plan a task, or drag one here from the Inbox.")
                }
                .frame(maxHeight: .infinity)
                .padding(.bottom, floatingChromeClearance)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        hourRail(scale)

                        HStack(alignment: .top, spacing: 0) {
                            Spacer().frame(width: leadingRailWidth)

                            ForEach(days, id: \.self) { day in
                                daySpineColumn(for: day, accent: accent, scale: scale)
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                    .padding(.top, 6)
                    // The preview card below already clears the tab bar.
                    .padding(.bottom, 16)
                }

            }
          }
          // The week slides in from the side it was swiped from.
          .id(weekStart)
          .transition(reduceMotion ? .opacity : .push(from: lastShiftForward ? .trailing : .leading))
          .contentShape(.rect)
          // Swipe sideways for the next or previous week. Mostly-vertical drags stay with the scroll.
          .simultaneousGesture(
              DragGesture(minimumDistance: 30)
                  .onEnded { value in
                      let dx = value.translation.width, dy = value.translation.height
                      guard abs(dx) > 70, abs(dx) > abs(dy) * 1.6 else { return }
                      lastShiftForward = dx < 0
                      AudioHapticEngine.shared.playSelectionTick()
                      onShiftWeek(dx < 0 ? 1 : -1)
                  }
          )

            if !items.isEmpty {
                previewPager(items: items)
                    .padding(.top, 8)
                    .padding(.bottom, 8 + floatingChromeClearance)
            }
        }
        .clipped()
        .onAppear {
            if selectedItemID == nil { selectedItemID = defaultItemID(days: days) }
        }
        .onChange(of: weekStart) { _, _ in
            selectedItemID = defaultItemID(days: days)
        }
    }

    /// The week's shared time axis: from wake-up (or an earlier task) to bedtime, with empty hours
    /// compressed, so the week isn't mostly blank space before each day starts.
    private func weekScale(days: [Date]) -> WeekTimeScale {
        let blocks = days.flatMap { TimelineLayoutEngine.dayBlocks(from: allTasks, on: $0, calendar: calendar) }
        return WeekTimeScale(
            blocks: blocks.map { ($0.startMinute, $0.durationMinutes) },
            wakeMinute: preferences.wakeMinuteOfDay,
            sleepMinute: preferences.sleepMinuteOfDay
        )
    }

    private func dayHeaderStrip(days: [Date], accent: Color) -> some View {
        HStack(spacing: 0) {
            Spacer().frame(width: leadingRailWidth)

            ForEach(days, id: \.self) { day in
                let isToday = calendar.isDateInToday(day)
                let isSelected = calendar.isDate(day, inSameDayAs: anchorDate)

                Button {
                    onSelectDay(day)
                } label: {
                    VStack(spacing: 4) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(isToday ? accent.readable() : StructTheme.inkSecondary)

                        Text(day.formatted(.dateTime.day()))
                            .font(.subheadline.weight(isSelected || isToday ? .bold : .semibold).monospacedDigit())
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
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func hourRail(_ scale: WeekTimeScale) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(scale.hourMarks, id: \.self) { hour in
                Text(DayKeyFormatter.formatTime(minuteOfDay: hour % 24 * 60))
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(StructTheme.inkTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: leadingRailWidth - 4, alignment: .trailing)
                    .offset(y: scale.y(forMinute: hour * 60) - 7)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: scale.totalHeight, alignment: .top)
        .allowsHitTesting(false)
    }

    private func daySpineColumn(for day: Date, accent: Color, scale: WeekTimeScale) -> some View {
        let totalHeight = scale.totalHeight
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
        let positions = nodePositions(for: blocks, scale: scale)
        // The day's line starts at its first item (normally wake-up), or at wake-up on an empty day,
        // not at the top of the week.
        let spineTop = positions.values.min() ?? scale.y(forMinute: preferences.wakeMinuteOfDay)

        return ZStack(alignment: .top) {
            Rectangle()
                .fill(StructTheme.spineLine)
                .frame(width: 1.5, height: max(0, totalHeight - spineTop))
                .offset(y: spineTop)

            if calendar.isDateInToday(day) {
                // Where today is now, under the nodes; redrawn once a minute.
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let minute = calendar.component(.hour, from: context.date) * 60
                        + calendar.component(.minute, from: context.date)
                    if minute >= scale.startMinute && minute <= scale.endMinute {
                        ZStack {
                            Capsule()
                                .fill(StructTheme.liveIndicator)
                                .frame(height: 2)
                            Circle()
                                .fill(StructTheme.liveIndicator)
                                .frame(width: 8, height: 8)
                        }
                        .padding(.horizontal, 4)
                        .offset(y: scale.y(forMinute: minute) - 4)
                        .accessibilityHidden(true)
                    }
                }
                .frame(height: totalHeight, alignment: .top)
                .allowsHitTesting(false)
            }

            ForEach(blocks) { block in
                let style = TaskColorStyle(token: block.colorToken)
                let y = positions[block.id] ?? 0
                let itemID = Self.itemID(day: day, block: block)
                let isSelectedNode = selectedItemID == itemID

                Button {
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) { selectedItemID = itemID }
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(StructTheme.inkPrimary, lineWidth: 2)
                            .frame(width: nodeSize + 6, height: nodeSize + 6)
                            .scaleEffect(isSelectedNode ? 1 : 0.6)
                            .opacity(isSelectedNode ? 1 : 0)
                            .animation(reduceMotion ? nil : StructMotion.snappy, value: isSelectedNode)

                        Circle()
                            .fill(style.badgeColor.opacity(block.isCompleted ? 0.55 : 1))
                            .frame(width: nodeSize, height: nodeSize)
                            .overlay {
                                Image(systemName: block.iconName)
                                    .font(.caption2.weight(.bold))
                                    .imageScale(.small)
                                    .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                            }
                            // Separates adjacent nodes from the spine and from each other.
                            .overlay(Circle().strokeBorder(StructTheme.paperCanvas, lineWidth: 2))
                    }
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(block.title), \(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute))")
                .accessibilityAddTraits(isSelectedNode ? .isSelected : [])
                .offset(y: y - 17)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: totalHeight, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectDay(day)
        }
    }

    /// Places each node at its true time, then nudges later nodes down just enough that no two icons
    /// in the same column overlap (tasks 15–30 minutes apart used to stack on top of each other).
    private func nodePositions(for blocks: [TimelineRenderBlock], scale: WeekTimeScale) -> [UUID: CGFloat] {
        var result: [UUID: CGFloat] = [:]
        var lastY: CGFloat = -.infinity
        for block in blocks.sorted(by: { $0.startMinute < $1.startMinute }) {
            let trueY = scale.y(forMinute: block.startMinute)
            let y = max(trueY, lastY + minNodeSpacing, nodeSize / 2)
            result[block.id] = y
            lastY = y
        }
        return result
    }

    private struct WeekItem: Identifiable {
        let id: String
        let day: Date
        let block: TimelineRenderBlock
    }

    static func itemID(day: Date, block: TimelineRenderBlock) -> String {
        "\(DayKeyFormatter.string(from: day))-\(block.id.uuidString)"
    }

    /// Every timed task of the week, day by day and in time order: the order the card pages through.
    private func weekItems(days: [Date]) -> [WeekItem] {
        days.flatMap { day in
            TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
                .sorted { $0.startMinute < $1.startMinute }
                .map { WeekItem(id: Self.itemID(day: day, block: $0), day: day, block: $0) }
        }
    }

    /// Start on the first task of the focused day, or the week's first task if that day is empty.
    private func defaultItemID(days: [Date]) -> String? {
        let items = weekItems(days: days)
        return (items.first { calendar.isDate($0.day, inSameDayAs: anchorDate) } ?? items.first)?.id
    }

    private func previewPager(items: [WeekItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    bottomPreviewCard(day: item.day, block: item.block, position: index + 1, count: items.count)
                        .padding(.horizontal, 16)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $selectedItemID)
        // A horizontal scroll view is greedy vertically: without this it split the height with the
        // week above and left a blank band over the card.
        .fixedSize(horizontal: false, vertical: true)
        // A tick as each card snaps into place (not when the pager first appears).
        .sensoryFeedback(.selection, trigger: selectedItemID) { old, new in
            old != nil && new != nil && AudioHapticEngine.shared.hapticsEnabled
        }
    }

    private func bottomPreviewCard(day: Date, block: TimelineRenderBlock, position: Int, count: Int) -> some View {
        let style = TaskColorStyle(token: block.colorToken)
        return Button {
            onSelectDay(day)
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(style.badgeColor)
                    .frame(width: 34, height: 34)
                    .overlay {
                        Image(systemName: block.iconName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(day.formatted(.dateTime.weekday(.abbreviated))) · \(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute))")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(StructTheme.inkSecondary)

                    Text(block.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(StructTheme.inkPrimary)
                        .lineLimit(1)
                }

                Spacer()

                Text("\(position)/\(count)")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(StructTheme.inkTertiary)
                    .accessibilityHidden(true)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StructTheme.inkTertiary)
            }
            .padding(14)
            .background(StructTheme.elevatedSurface, in: .rect(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(StructTheme.spineLine.opacity(0.7), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens this day. Swipe left or right for other tasks this week.")
    }
}

/// The week view's time axis. It starts at wake-up (or the week's earliest task, if earlier) and ends
/// at bedtime (or the latest task). Hours with a task on any day of the week get full height; empty
/// hours are compressed, so the week reads at a glance instead of scrolling past blank evenings.
struct WeekTimeScale: Equatable {
    static let busyHourHeight: CGFloat = 48
    static let quietHourHeight: CGFloat = 18
    /// Room above the first minute so the first node (wake-up) isn't clipped.
    static let topInset: CGFloat = 17

    let startMinute: Int
    let endMinute: Int
    let busyHours: Set<Int>

    init(blocks: [(startMinute: Int, durationMinutes: Int)], wakeMinute: Int, sleepMinute: Int) {
        let earliest = blocks.map(\.startMinute).min() ?? wakeMinute
        let bedtime = DayWindow.sleepMinuteAfterWake(wake: wakeMinute, sleep: sleepMinute)
        let latest = blocks.map(\.startMinute).max() ?? bedtime
        startMinute = max(0, min(wakeMinute, earliest))
        endMinute = min(24 * 60, max(bedtime, latest) + 30)
        var busy = Set<Int>()
        for block in blocks {
            let end = block.startMinute + max(1, block.durationMinutes)
            busy.formUnion((block.startMinute / 60)...((end - 1) / 60))
        }
        busyHours = busy
    }

    func hourHeight(_ hour: Int) -> CGFloat {
        busyHours.contains(hour) ? Self.busyHourHeight : Self.quietHourHeight
    }

    /// Vertical position of a minute, measured from the top of the axis.
    func y(forMinute minute: Int) -> CGFloat {
        let target = max(startMinute, min(endMinute, minute))
        var y = Self.topInset
        var current = startMinute
        while current < target {
            let hour = current / 60
            let next = min(target, (hour + 1) * 60)
            y += CGFloat(next - current) / 60 * hourHeight(hour)
            current = next
        }
        return y
    }

    var totalHeight: CGFloat { y(forMinute: endMinute) + Self.topInset }

    /// Whole hours inside the axis, for the hour labels.
    var hourMarks: [Int] {
        let first = (startMinute + 59) / 60
        let last = endMinute / 60
        return first <= last ? Array(first...last) : []
    }
}
