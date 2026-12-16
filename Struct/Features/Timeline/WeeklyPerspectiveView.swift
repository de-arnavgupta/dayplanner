import SwiftUI

/// The week on one linear hour scale: each task is a block as tall as it is long, so a glance shows
/// how full each day is. Rise & Shine and Wind Down are small markers on each day's line.
struct WeeklyPerspectiveView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let anchorDate: Date
    let allTasks: [PlannerTask]
    let onSelectDay: (Date) -> Void
    /// A sideways swipe asks for the next (+1) or previous (-1) week.
    var onShiftWeek: (Int) -> Void = { _ in }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.floatingChromeClearance) private var floatingChromeClearance
    /// The task shown in the bottom card and ringed in the grid. Cards page through the week's tasks
    /// in order; swiping moves the ring, tapping a block scrolls the card.
    @State private var selectedItemID: String?
    /// How far the grid has followed a sideways drag.
    @State private var dragX: CGFloat = 0
    private var calendar: Calendar { .current }
    private var preferences: AppPreferences { .shared }

    private let leadingRailWidth: CGFloat = 40
    /// A 5-minute task still has to be seen and tapped.
    /// Tall enough for the task's icon, so every block shows one.
    private let minBlockHeight: CGFloat = 18
    /// What a short task shrinks to when the next one starts right after it, so the two stay in
    /// one column on the day's line instead of stepping aside for each other.
    private let tightBlockHeight: CGFloat = 12

    var body: some View {
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: anchorDate)?.start ?? calendar.startOfDay(for: anchorDate)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let blocksByDay = days.map { TimelineLayoutEngine.dayBlocks(from: allTasks, on: $0, calendar: calendar) }
        let items = weekItems(days: days, blocksByDay: blocksByDay)
        let baseScale = WeekTimeScale(
            blocks: blocksByDay.flatMap { $0 }.map { ($0.startMinute, $0.durationMinutes) },
            wakeMinute: preferences.wakeMinuteOfDay,
            sleepMinute: preferences.sleepMinuteOfDay
        )

        VStack(spacing: 0) {
            dayHeaderStrip(days: days, accent: accent)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 8)

            GeometryReader { proxy in
                // The whole day fits the screen when it can; a long day scrolls instead of squashing.
                let scale = baseScale.fitted(to: proxy.size.height - 12)
                let columnWidth = max(24, (proxy.size.width - 24 - leadingRailWidth) / 7)

                ScrollView(.vertical, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        hourGrid(scale, showsNow: days.contains(where: calendar.isDateInToday))

                        HStack(alignment: .top, spacing: 0) {
                            Spacer().frame(width: leadingRailWidth)

                            ForEach(Array(days.enumerated()), id: \.element) { index, day in
                                dayColumn(day: day, blocks: blocksByDay[index], scale: scale, width: columnWidth)
                            }
                        }
                        .padding(.horizontal, 12)

                        if days.contains(where: calendar.isDateInToday) {
                            nowLabel(scale)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .offset(x: dragX)
                .contentShape(.rect)
                .simultaneousGesture(weekSwipe(width: proxy.size.width))
            }

            if items.isEmpty {
                Text("Nothing planned this week. Tap + to plan a task.")
                    .font(.subheadline)
                    .foregroundStyle(StructTheme.inkSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
                    .padding(.bottom, 22 + floatingChromeClearance)
            } else {
                previewPager(items: items)
                    .padding(.top, 8)
                    .padding(.bottom, 8 + floatingChromeClearance)
            }
        }
        .clipped()
        .onAppear {
            if selectedItemID == nil { selectedItemID = defaultItemID(items: items) }
        }
        .onChange(of: weekStart) { _, _ in
            selectedItemID = defaultItemID(items: items)
        }
    }

    // MARK: Changing week

    /// The grid follows the finger sideways; past a third of the way it carries on to the next week.
    /// Mostly-vertical drags stay with the scroll.
    private func weekSwipe(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                let dx = value.translation.width, dy = value.translation.height
                guard abs(dx) > abs(dy) * 1.4 else { return }
                dragX = reduceMotion ? 0 : dx
            }
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                let projected = value.predictedEndTranslation.width
                let committed = abs(dx) > abs(dy) * 1.4 && (abs(dx) > width / 3 || abs(projected) > width * 0.6)
                guard committed else {
                    withAnimation(reduceMotion ? nil : StructMotion.snappy) { dragX = 0 }
                    return
                }
                shiftWeek(dx < 0 ? 1 : -1, width: width)
            }
    }

    private func shiftWeek(_ direction: Int, width: CGFloat) {
        AudioHapticEngine.shared.playSelectionTick()
        guard !reduceMotion else {
            dragX = 0
            onShiftWeek(direction)
            return
        }
        // Out one side, then the new week in from the other.
        withAnimation(.easeOut(duration: 0.14)) {
            dragX = -CGFloat(direction) * width
        } completion: {
            onShiftWeek(direction)
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { dragX = CGFloat(direction) * width }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(20))
                withAnimation(StructMotion.snappy) { dragX = 0 }
            }
        }
    }

    // MARK: Header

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
                .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .accessibilityHint("Opens this day")
            }
        }
    }

    // MARK: Grid

    private func hourGrid(_ scale: WeekTimeScale, showsNow: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            hourGrid(scale, nowMinute: showsNow ? minuteOfDay(context.date) : nil)
        }
    }

    private func hourGrid(_ scale: WeekTimeScale, nowMinute: Int?) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(scale.hourMarks, id: \.self) { hour in
                // The current time takes the place of an hour label it would sit on.
                let isUnderNow = nowMinute.map { abs(scale.y(forMinute: $0) - scale.y(forMinute: hour * 60)) < 13 } ?? false
                HStack(spacing: 4) {
                    Text(DayKeyFormatter.formatTime(minuteOfDay: hour % 24 * 60))
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(StructTheme.inkTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: leadingRailWidth - 4, alignment: .trailing)
                        .opacity(isUnderNow ? 0 : 1)

                    Rectangle()
                        .fill(StructTheme.spineLine.opacity(0.45))
                        .frame(height: 0.5)
                }
                .frame(height: 14)
                .offset(y: scale.y(forMinute: hour * 60) - 7)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: scale.totalHeight, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The current time, in the hour rail.
    private func nowLabel(_ scale: WeekTimeScale) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let minute = minuteOfDay(context.date)
            if minute >= scale.startMinute && minute <= scale.endMinute {
                Text(DayKeyFormatter.formatTime(minuteOfDay: minute))
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(StructTheme.liveIndicator)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: leadingRailWidth - 4, height: 16, alignment: .trailing)
                    .offset(y: scale.y(forMinute: minute) - 8)
            }
        }
        .padding(.horizontal, 12)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func minuteOfDay(_ date: Date) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    private func dayColumn(day: Date, blocks: [TimelineRenderBlock], scale: WeekTimeScale, width: CGFloat) -> some View {
        let timed = blocks.filter { !$0.isBookendAnchor }.sorted { $0.startMinute < $1.startMinute }
        let anchors = blocks.filter(\.isBookendAnchor)
        // Lanes are worked out on what is drawn, so two short tasks back to back sit side by side
        // instead of one covering the other.
        let minVisibleMinutes = Int((tightBlockHeight / scale.hourHeight * 60).rounded(.up))
        let lanes = WeekTimeScale.lanes(for: timed.map {
            ($0.startMinute, $0.startMinute + max($0.durationMinutes, minVisibleMinutes))
        })

        return ZStack(alignment: .top) {
            // Every day has its line for the whole day, whether or not anything is planned.
            Rectangle()
                .fill(StructTheme.spineLine)
                .frame(width: 1.5, height: max(0, scale.totalHeight - WeekTimeScale.topInset))
                .offset(y: WeekTimeScale.topInset)

            ForEach(anchors) { anchor in
                Image(systemName: anchor.iconName)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(TaskColorStyle(token: anchor.colorToken).badgeColor.readable())
                    .frame(width: 16, height: 16)
                    .background(StructTheme.paperCanvas, in: .circle)
                    .offset(y: scale.y(forMinute: anchor.startMinute) - 8)
                    .accessibilityHidden(true)
            }

            ForEach(Array(timed.enumerated()), id: \.element.id) { index, block in
                let lane = lanes[index]
                // One pill width for every block; only overlapping tasks share it out.
                let laneWidth = min(26, (width - 6) / CGFloat(lane.of))
                let x = laneWidth * (CGFloat(lane.lane) + 0.5) - laneWidth * CGFloat(lane.of) / 2
                let top = scale.y(forMinute: block.startMinute)
                let realHeight = scale.y(forMinute: block.startMinute + block.durationMinutes) - top - 2
                let nextStart = timed.dropFirst(index + 1)
                    .first { $0.startMinute >= block.startMinute + block.durationMinutes }?.startMinute
                let room = nextStart.map { scale.y(forMinute: $0) - top - 2 } ?? .infinity
                let height = max(realHeight, min(minBlockHeight, max(tightBlockHeight, room)))
                weekBlock(block, day: day, width: laneWidth - 2, height: height)
                    .offset(x: x, y: top + 1)
            }

            if calendar.isDateInToday(day) {
                // Where today is now, over the blocks; redrawn once a minute.
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let minute = minuteOfDay(context.date)
                    if minute >= scale.startMinute && minute <= scale.endMinute {
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(StructTheme.liveIndicator)
                                .frame(height: 2)
                            Circle()
                                .fill(StructTheme.liveIndicator)
                                .frame(width: 8, height: 8)
                        }
                        .frame(height: 8)
                        .offset(y: scale.y(forMinute: minute) - 4)
                    }
                }
                .frame(height: scale.totalHeight, alignment: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .frame(width: width, height: scale.totalHeight, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectDay(day)
        }
    }

    private func weekBlock(_ block: TimelineRenderBlock, day: Date, width: CGFloat, height: CGFloat) -> some View {
        let style = TaskColorStyle(token: block.colorToken)
        let itemID = Self.itemID(day: day, block: block)
        let isSelected = selectedItemID == itemID
        // The timeline's pill: fully rounded ends, the icon in the middle.
        let shape = Capsule(style: .continuous)
        let iconSize: CGFloat = width >= 20 && height >= 16 ? 10 : 8

        return Button {
            StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) { selectedItemID = itemID }
        } label: {
            shape
                .fill(style.badgeColor.opacity(block.isCompleted ? 0.45 : 1))
                .overlay {
                    if width >= 11 {
                        Image(systemName: block.iconName)
                            .font(.system(size: iconSize, weight: .bold))
                            .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                            .frame(width: width - 2, height: height - 2)
                            .clipped()
                    }
                }
                // Separates neighbours from each other and from the day's line.
                .overlay(shape.strokeBorder(StructTheme.paperCanvas, lineWidth: 1))
                .overlay {
                    if isSelected {
                        shape.strokeBorder(StructTheme.inkPrimary, lineWidth: 2)
                    }
                }
                .frame(width: width, height: height)
                .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(block.title), \(day.formatted(.dateTime.weekday(.wide))), \(DayKeyFormatter.formatTimeRange(startMinute: block.startMinute, durationMinutes: block.durationMinutes))"
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Preview cards

    private struct WeekItem: Identifiable {
        let id: String
        let day: Date
        let block: TimelineRenderBlock
    }

    static func itemID(day: Date, block: TimelineRenderBlock) -> String {
        "\(DayKeyFormatter.string(from: day))-\(block.id.uuidString)"
    }

    /// Every timed task of the week, day by day and in time order: the order the card pages through.
    /// Rise & Shine and Wind Down are the same every day, so they are left out.
    private func weekItems(days: [Date], blocksByDay: [[TimelineRenderBlock]]) -> [WeekItem] {
        zip(days, blocksByDay).flatMap { day, blocks in
            blocks
                .filter { !$0.isBookendAnchor }
                .sorted { $0.startMinute < $1.startMinute }
                .map { WeekItem(id: Self.itemID(day: day, block: $0), day: day, block: $0) }
        }
    }

    /// Start on the first task of the focused day, or the week's first task if that day is empty.
    private func defaultItemID(items: [WeekItem]) -> String? {
        (items.first { calendar.isDate($0.day, inSameDayAs: anchorDate) } ?? items.first)?.id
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
                // The same pill the day timeline draws on its spine.
                Capsule()
                    .fill(style.badgeColor)
                    .frame(width: 32, height: 42)
                    .overlay {
                        Image(systemName: block.iconName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(day.formatted(.dateTime.weekday(.abbreviated))), \(DayKeyFormatter.formatTimeRange(startMinute: block.startMinute, durationMinutes: block.durationMinutes))")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(StructTheme.inkSecondary)

                    Text(block.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(StructTheme.inkPrimary)
                        .lineLimit(1)
                }

                Spacer()

                Text("\(position) of \(count)")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(StructTheme.inkSecondary)
                    .accessibilityLabel("Task \(position) of \(count) this week")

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

/// The week view's time axis: one linear scale from wake-up (or the week's earliest task) to bedtime
/// (or the latest task's end), on whole hours. Equal heights are equal amounts of time.
struct WeekTimeScale: Equatable {
    static let minimumHourHeight: CGFloat = 26
    /// Room above the first hour so its label isn't clipped.
    static let topInset: CGFloat = 10

    let startMinute: Int
    let endMinute: Int
    var hourHeight: CGFloat = WeekTimeScale.minimumHourHeight

    init(blocks: [(startMinute: Int, durationMinutes: Int)], wakeMinute: Int, sleepMinute: Int) {
        let earliest = blocks.map(\.startMinute).min() ?? wakeMinute
        let bedtime = DayWindow.sleepMinuteAfterWake(wake: wakeMinute, sleep: sleepMinute)
        let latest = blocks.map { $0.startMinute + $0.durationMinutes }.max() ?? bedtime
        startMinute = max(0, min(wakeMinute, earliest)) / 60 * 60
        endMinute = min(24 * 60, (max(bedtime, latest) + 59) / 60 * 60)
    }

    /// The same axis, stretched so it fills `availableHeight` when it would otherwise fall short.
    func fitted(to availableHeight: CGFloat) -> WeekTimeScale {
        let hours = CGFloat(max(1, endMinute - startMinute)) / 60
        var copy = self
        copy.hourHeight = max(Self.minimumHourHeight, (availableHeight - Self.topInset * 2) / hours)
        return copy
    }

    /// Vertical position of a minute, measured from the top of the axis.
    func y(forMinute minute: Int) -> CGFloat {
        let clamped = max(startMinute, min(endMinute, minute))
        return Self.topInset + CGFloat(clamped - startMinute) / 60 * hourHeight
    }

    var totalHeight: CGFloat { y(forMinute: endMinute) + Self.topInset }

    /// Whole hours inside the axis, for the hour labels.
    var hourMarks: [Int] { Array((startMinute / 60)...(endMinute / 60)) }

    /// Side-by-side placement for tasks that overlap in time. `spans` are sorted by start. Each task
    /// gets its lane and the number of lanes in its group of overlapping tasks, so a task with no
    /// overlap keeps the full width.
    static func lanes(for spans: [(start: Int, end: Int)]) -> [(lane: Int, of: Int)] {
        var result = Array(repeating: (lane: 0, of: 1), count: spans.count)
        var laneEnds: [Int] = []
        var groupStart = 0
        var groupEnd = Int.min

        func closeGroup(before index: Int) {
            for i in groupStart..<index { result[i].of = max(1, laneEnds.count) }
        }

        for (index, span) in spans.enumerated() {
            if span.start >= groupEnd {
                closeGroup(before: index)
                groupStart = index
                laneEnds = []
            }
            let lane = laneEnds.firstIndex { $0 <= span.start } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(span.end) } else { laneEnds[lane] = span.end }
            result[index].lane = lane
            groupEnd = max(groupEnd, span.end)
        }
        closeGroup(before: spans.count)
        return result
    }
}
