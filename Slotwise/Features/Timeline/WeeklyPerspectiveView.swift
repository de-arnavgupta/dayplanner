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
    /// The card or a tapped block moved to another day: make it the focused day, staying in the week view.
    var onFocusDay: (Date) -> Void = { _ in }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.floatingChromeClearance) private var floatingChromeClearance
    /// The task picked on the focused day, shown in the card and ringed in the grid. Nil, or a task
    /// of another day, means "the nearest task to `referenceMinute`" (see `currentIndex`).
    @State private var selectedItemID: String?
    /// The start of the last task picked. Changing day keeps the ring near the same time of day.
    @State private var referenceMinute: Int?
    /// How far the grid has followed a sideways drag.
    @State private var dragX: CGFloat = 0
    /// How far the card's content has followed a swipe, and its fade while it changes.
    @State private var cardOffset: CGSize = .zero
    @State private var cardOpacity: Double = 1
    @State private var gridWidth: CGFloat = 0
    @State private var gridScroll = ScrollPosition()
    /// Where the grid is scrolled to. Read when the selection moves, never drawn, so not observed.
    @State private var gridOffset = GridOffset()

    private final class GridOffset {
        var y: CGFloat = 0
    }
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
        let focusIndex = days.firstIndex { calendar.isDate($0, inSameDayAs: anchorDate) } ?? 0
        let focusDay = days.indices.contains(focusIndex) ? days[focusIndex] : anchorDate
        let dayItems = blocksByDay.indices.contains(focusIndex)
            ? weekItems(day: focusDay, blocks: blocksByDay[focusIndex])
            : []
        let currentIndex = currentIndex(in: dayItems)
        let current = currentIndex.map { dayItems[$0] }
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
                                dayColumn(
                                    day: day,
                                    blocks: blocksByDay[index],
                                    scale: scale,
                                    width: columnWidth,
                                    selectedID: current?.id
                                )
                            }
                        }
                        .padding(.horizontal, 12)

                        if days.contains(where: calendar.isDateInToday) {
                            nowLabel(scale)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .scrollPosition($gridScroll)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
                    gridOffset.y = y
                }
                .offset(x: dragX)
                .contentShape(.rect)
                .simultaneousGesture(weekSwipe(width: proxy.size.width))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
                // The grid follows the card: a task picked off screen on a long day is scrolled to.
                .onChange(of: current?.id) { _, _ in
                    guard let block = current?.block else { return }
                    let top = scale.y(forMinute: block.startMinute)
                    let bottom = scale.y(forMinute: block.startMinute + block.durationMinutes)
                    let visible = gridOffset.y...(gridOffset.y + proxy.size.height)
                    guard top < visible.lowerBound + 8 || bottom > visible.upperBound - 8 else { return }
                    let target = max(0, min(scale.totalHeight + 12 - proxy.size.height, top - proxy.size.height / 3))
                    withAnimation(reduceMotion ? nil : SlotwiseMotion.gentle) {
                        gridScroll.scrollTo(y: target)
                    }
                }
            }

            dayCard(day: focusDay, items: dayItems, index: currentIndex)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 8 + floatingChromeClearance)
        }
        .clipped()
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
                    withAnimation(reduceMotion ? nil : SlotwiseMotion.snappy) { dragX = 0 }
                    return
                }
                let direction = dx < 0 ? 1 : -1
                slide(gridDirection: direction) { onShiftWeek(direction) }
            }
    }

    /// One move for the grid and the card: out one side, the change, then in from the other.
    /// `card` is how far the card's content travels on its way out; `gridDirection` slides the grid
    /// to the next (+1) or previous (-1) week.
    private func slide(card: CGSize = .zero, gridDirection: Int = 0, change: @escaping () -> Void) {
        AudioHapticEngine.shared.playSelectionTick()
        guard !reduceMotion else {
            dragX = 0
            cardOffset = .zero
            change()
            return
        }
        let width = gridWidth
        withAnimation(.easeOut(duration: 0.14)) {
            if gridDirection != 0 { dragX = -CGFloat(gridDirection) * width }
            if card != .zero {
                cardOffset = card
                cardOpacity = 0
            }
        } completion: {
            change()
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                if gridDirection != 0 { dragX = CGFloat(gridDirection) * width }
                cardOffset = CGSize(width: -card.width, height: -card.height)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(20))
                withAnimation(SlotwiseMotion.snappy) {
                    dragX = 0
                    cardOffset = .zero
                    cardOpacity = 1
                }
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
                            .foregroundStyle(isToday ? accent.readable() : SlotwiseTheme.inkSecondary)

                        Text(day.formatted(.dateTime.day()))
                            .font(.subheadline.weight(isSelected || isToday ? .bold : .semibold).monospacedDigit())
                            .foregroundStyle(
                                isSelected
                                    ? SlotwiseTheme.paperCanvas
                                    : (isToday ? accent.readable() : SlotwiseTheme.inkPrimary)
                            )
                            .frame(width: 28, height: 28)
                            .background {
                                if isSelected {
                                    Circle().fill(SlotwiseTheme.inkPrimary)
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
                        .foregroundStyle(SlotwiseTheme.inkTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: leadingRailWidth - 4, alignment: .trailing)
                        .opacity(isUnderNow ? 0 : 1)

                    Rectangle()
                        .fill(SlotwiseTheme.spineLine.opacity(0.45))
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
                    .foregroundStyle(SlotwiseTheme.liveIndicator)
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

    private func dayColumn(
        day: Date,
        blocks: [TimelineRenderBlock],
        scale: WeekTimeScale,
        width: CGFloat,
        selectedID: String?
    ) -> some View {
        // Drawing order: by start, the longer first, so a task inside another is drawn on top of it.
        let timed = blocks.filter { !$0.isBookendAnchor }.sorted {
            $0.startMinute == $1.startMinute ? $0.durationMinutes > $1.durationMinutes : $0.startMinute < $1.startMinute
        }
        let anchors = blocks.filter(\.isBookendAnchor)
        // One column per day: a task that overlaps an earlier one is drawn over it, as on the day's
        // timeline, so every pill keeps a width that can be read and tapped.
        let minVisibleMinutes = Int(((tightBlockHeight + 2) / scale.hourHeight * 60).rounded(.up))
        let placements = WeekTimeScale.stack(
            for: timed.map { ($0.startMinute, $0.startMinute + $0.durationMinutes) },
            minMinutes: minVisibleMinutes
        )
        let pillWidth = min(26, width - 6)

        return ZStack(alignment: .top) {
            // Every day has its line for the whole day, whether or not anything is planned.
            Rectangle()
                .fill(SlotwiseTheme.spineLine)
                .frame(width: 1.5, height: max(0, scale.totalHeight - WeekTimeScale.topInset))
                .offset(y: WeekTimeScale.topInset)

            ForEach(anchors) { anchor in
                Image(systemName: anchor.iconName)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(TaskColorStyle(token: anchor.colorToken).badgeColor.readable())
                    .frame(width: 16, height: 16)
                    .background(SlotwiseTheme.paperCanvas, in: .circle)
                    .offset(y: scale.y(forMinute: anchor.startMinute) - 8)
                    .accessibilityHidden(true)
            }

            ForEach(Array(timed.enumerated()), id: \.element.id) { index, block in
                let placement = placements[index]
                let top = scale.y(forMinute: placement.drawStart)
                let drawnHeight = scale.y(forMinute: placement.drawEnd) - top - 2
                // A short task grows to the icon's height when nothing starts right under it.
                let nextStart = placements.dropFirst(index + 1).first { $0.drawStart >= placement.drawEnd }?.drawStart
                let room = nextStart.map { scale.y(forMinute: $0) - top - 2 } ?? .infinity
                let height = max(drawnHeight, min(minBlockHeight, room))
                // The icon sits in the part no later task covers.
                let clearTop = scale.y(forMinute: placement.clearStart) - top
                let clearBottom = placement.clearEnd == placement.drawEnd
                    ? height
                    : scale.y(forMinute: placement.clearEnd) - top - 2
                weekBlock(
                    block,
                    day: day,
                    width: max(10, pillWidth - CGFloat(placement.depth) * 8),
                    height: height,
                    iconTop: clearTop,
                    iconRoom: clearBottom - clearTop,
                    coversEarlier: placement.coversEarlier,
                    isSelected: selectedID == Self.itemID(day: day, block: block)
                )
                .offset(y: top + 1)
            }

            if calendar.isDateInToday(day) {
                // Where today is now, over the blocks; redrawn once a minute.
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let minute = minuteOfDay(context.date)
                    if minute >= scale.startMinute && minute <= scale.endMinute {
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(SlotwiseTheme.liveIndicator)
                                .frame(height: 2)
                            Circle()
                                .fill(SlotwiseTheme.liveIndicator)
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

    private func weekBlock(
        _ block: TimelineRenderBlock,
        day: Date,
        width: CGFloat,
        height: CGFloat,
        iconTop: CGFloat,
        iconRoom: CGFloat,
        coversEarlier: Bool,
        isSelected: Bool
    ) -> some View {
        let style = TaskColorStyle(token: block.colorToken)
        // The timeline's pill: fully rounded ends, the icon in the middle.
        let shape = Capsule(style: .continuous)
        let iconSize: CGFloat = width >= 20 && iconRoom >= 16 ? 10 : 8

        return Button {
            AudioHapticEngine.shared.playSelectionTick()
            SlotwiseMotion.run(SlotwiseMotion.snappy, reduceMotion: reduceMotion) {
                selectedItemID = Self.itemID(day: day, block: block)
                referenceMinute = block.startMinute
                if !calendar.isDate(day, inSameDayAs: anchorDate) { onFocusDay(day) }
            }
        } label: {
            shape
                .fill(style.badgeColor.opacity(block.isCompleted ? 0.45 : 1))
                .overlay(alignment: .top) {
                    if width >= 11 && iconRoom >= 10 {
                        Image(systemName: block.iconName)
                            .font(.system(size: iconSize, weight: .bold))
                            .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                            .frame(width: width - 2, height: iconRoom - 2)
                            .clipped()
                            .offset(y: iconTop + 1)
                    }
                }
                // Separates neighbours from each other and from the day's line.
                .overlay(shape.strokeBorder(SlotwiseTheme.paperCanvas, lineWidth: 1))
                .overlay {
                    if isSelected {
                        shape.strokeBorder(SlotwiseTheme.inkPrimary, lineWidth: 2)
                    }
                }
                .frame(width: width, height: height)
                // Over an earlier task: a ring of the page colour parts the two pills.
                .background {
                    if coversEarlier {
                        shape.fill(SlotwiseTheme.paperCanvas).padding(-2)
                    }
                }
                .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(block.title), \(day.formatted(.dateTime.weekday(.wide))), \(DayKeyFormatter.formatTimeRange(startMinute: block.startMinute, durationMinutes: block.durationMinutes))"
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Day card

    private struct WeekItem: Identifiable {
        let id: String
        let day: Date
        let block: TimelineRenderBlock
    }

    static func itemID(day: Date, block: TimelineRenderBlock) -> String {
        "\(DayKeyFormatter.string(from: day))-\(block.id.uuidString)"
    }

    /// One day's timed tasks in time order: the order the card steps through.
    /// Rise & Shine and Wind Down are the same every day, so they are left out.
    private func weekItems(day: Date, blocks: [TimelineRenderBlock]) -> [WeekItem] {
        blocks
            .filter { !$0.isBookendAnchor }
            .sorted { $0.startMinute < $1.startMinute }
            .map { WeekItem(id: Self.itemID(day: day, block: $0), day: day, block: $0) }
    }

    /// Which of the focused day's tasks the card shows: the one picked, or else the one nearest the
    /// time last picked, so a move to another day lands beside where the ring was. With nothing
    /// picked yet, today starts on the task running now or coming next, and other days on their first.
    private func currentIndex(in items: [WeekItem]) -> Int? {
        if let selectedItemID, let index = items.firstIndex(where: { $0.id == selectedItemID }) {
            return index
        }
        if let referenceMinute {
            return WeekCardNavigation.closestIndex(toMinute: referenceMinute, starts: items.map(\.block.startMinute))
        }
        if calendar.isDateInToday(anchorDate) {
            return WeekCardNavigation.indexForNow(
                minuteOfDay(Date()),
                spans: items.map { ($0.block.startMinute, $0.block.startMinute + $0.block.durationMinutes) }
            )
        }
        return items.isEmpty ? nil : 0
    }

    /// The focused day's card. Swipe sideways for the next or previous day, up or down for the
    /// day's next or previous task; tap to open the day.
    private func dayCard(day: Date, items: [WeekItem], index: Int?) -> some View {
        let item = index.map { items[$0] }
        let style = item.map { TaskColorStyle(token: $0.block.colorToken) }
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let dayName = day.formatted(.dateTime.weekday(.abbreviated).day())

        return HStack(spacing: 12) {
            // The same pill the day timeline draws on its spine.
            Capsule()
                .fill(style?.badgeColor ?? SlotwiseTheme.pillWaiting)
                .frame(width: 32, height: 42)
                .overlay {
                    Image(systemName: item?.block.iconName ?? "calendar")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(style?.onBadgeColor(colorScheme: colorScheme) ?? SlotwiseTheme.inkPrimary)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.map {
                    "\(dayName), \(DayKeyFormatter.formatTimeRange(startMinute: $0.block.startMinute, durationMinutes: $0.block.durationMinutes))"
                } ?? day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(SlotwiseTheme.inkSecondary)
                    .lineLimit(1)

                Text(item?.block.title ?? "Nothing planned")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(item == nil ? SlotwiseTheme.inkSecondary : SlotwiseTheme.inkPrimary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let index, items.count > 1 {
                Text("\(index + 1) of \(items.count)")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(SlotwiseTheme.inkSecondary)

                // Up and down: the day has more tasks either side.
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SlotwiseTheme.inkTertiary)
            }
        }
        // The card stays put; what it shows slides with the finger and changes inside it.
        .offset(cardOffset)
        .opacity(cardOpacity)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(shape)
        .adaptiveGlass(in: shape, interactive: true)
        .contentShape(shape)
        // One gesture, so a touch is a swipe or a tap and never both: as two separate gestures, a
        // quick flick up was also taken as a tap and opened the day.
        .gesture(
            cardSwipe(day: day, items: items, index: index)
                .exclusively(before: TapGesture().onEnded { onSelectDay(day) })
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.map {
            "\(day.formatted(.dateTime.weekday(.wide).day().month(.wide))), \($0.block.title), \(DayKeyFormatter.formatTimeRange(startMinute: $0.block.startMinute, durationMinutes: $0.block.durationMinutes))"
        } ?? "\(day.formatted(.dateTime.weekday(.wide).day().month(.wide))), nothing planned")
        .accessibilityValue(index.map { "Task \($0 + 1) of \(items.count)" } ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens this day. Swipe up or down for the day's other tasks.")
        .accessibilityAction { onSelectDay(day) }
        .accessibilityAdjustableAction { direction in
            stepTask(direction == .increment ? 1 : -1, items: items, index: index)
        }
        .accessibilityAction(named: "Next Day") { stepDay(1, from: day, item: item) }
        .accessibilityAction(named: "Previous Day") { stepDay(-1, from: day, item: item) }
    }

    private func cardSwipe(day: Date, items: [WeekItem], index: Int?) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !reduceMotion else { return }
                let move = value.translation
                if abs(move.width) > abs(move.height) {
                    cardOffset = CGSize(width: move.width * 0.35, height: 0)
                } else {
                    // The content gives less when the day has no task that way.
                    let hasTask = index.flatMap {
                        WeekCardNavigation.step($0, count: items.count, by: move.height < 0 ? 1 : -1)
                    } != nil
                    cardOffset = CGSize(width: 0, height: move.height * (hasTask ? 0.35 : 0.1))
                }
            }
            .onEnded { value in
                switch WeekCardNavigation.swipe(translation: value.translation, predicted: value.predictedEndTranslation) {
                case .day(let delta):
                    stepDay(delta, from: day, item: index.map { items[$0] })
                case .task(let delta):
                    stepTask(delta, items: items, index: index)
                case nil:
                    settleCard()
                }
            }
    }

    private func settleCard() {
        withAnimation(reduceMotion ? nil : SlotwiseMotion.snappy) {
            cardOffset = .zero
            cardOpacity = 1
        }
    }

    /// The day's next (+1) or previous (-1) task. At either end the card springs back.
    private func stepTask(_ delta: Int, items: [WeekItem], index: Int?) {
        guard let index, let next = WeekCardNavigation.step(index, count: items.count, by: delta) else {
            settleCard()
            return
        }
        slide(card: CGSize(width: 0, height: delta > 0 ? -26 : 26)) {
            selectedItemID = items[next].id
            referenceMinute = items[next].block.startMinute
        }
    }

    /// The next (+1) or previous (-1) day. Past the end of the week the grid moves on with it.
    private func stepDay(_ delta: Int, from day: Date, item: WeekItem?) {
        guard let target = calendar.date(byAdding: .day, value: delta, to: day) else {
            settleCard()
            return
        }
        let staysInWeek = calendar.isDate(target, equalTo: day, toGranularity: .weekOfYear)
        slide(card: CGSize(width: delta > 0 ? -72 : 72, height: 0), gridDirection: staysInWeek ? 0 : delta) {
            if let item { referenceMinute = item.block.startMinute }
            selectedItemID = nil
            onFocusDay(target)
        }
    }
}

/// The rules behind the week card's swipes, apart from the view so they can be tested.
enum WeekCardNavigation {
    enum Swipe: Equatable {
        /// The next (+1) or previous (-1) day.
        case day(Int)
        /// The day's next (+1) or previous (-1) task.
        case task(Int)
    }

    /// What a finished drag on the card asks for. The longer axis decides between day and task.
    /// A swipe left or up moves forward, as content moves under a finger. A short drag counts
    /// only when it was thrown.
    static func swipe(translation: CGSize, predicted: CGSize) -> Swipe? {
        let sideways = abs(translation.width) > abs(translation.height)
        let distance = sideways ? translation.width : translation.height
        let thrown = sideways ? predicted.width : predicted.height
        guard abs(distance) > 32 || (abs(distance) > 12 && abs(thrown) > 110) else { return nil }
        let delta = distance < 0 ? 1 : -1
        return sideways ? .day(delta) : .task(delta)
    }

    /// The place `delta` steps away, or nil past either end: a day's tasks do not wrap around.
    static func step(_ index: Int, count: Int, by delta: Int) -> Int? {
        let next = index + delta
        return (0..<count).contains(next) ? next : nil
    }

    /// The task starting nearest to `minute`; the earlier of two equally near.
    static func closestIndex(toMinute minute: Int, starts: [Int]) -> Int? {
        starts.indices.min { abs(starts[$0] - minute) < abs(starts[$1] - minute) }
    }

    /// The task running at `minute` or, failing that, the next to start; the last once all are over.
    static func indexForNow(_ minute: Int, spans: [(start: Int, end: Int)]) -> Int? {
        guard !spans.isEmpty else { return nil }
        return spans.firstIndex { $0.end > minute } ?? spans.count - 1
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

    /// Where one task is drawn in its day's single column, in minutes on the axis.
    struct Placement: Equatable {
        var drawStart: Int
        var drawEnd: Int
        /// 0 is the full width. A task that sits wholly inside an earlier one is drawn narrower on
        /// top of it (1, then 2), so the one underneath stays visible on both sides.
        var depth = 0
        /// Drawn over part of an earlier task: it gets a ring of the page colour to part the two.
        var coversEarlier = false
        /// The longest stretch that no later task covers, where the icon goes. Empty when a later
        /// task covers all of it.
        var clearStart: Int
        var clearEnd: Int
    }

    /// One column per day. `spans` are in drawing order: by start, the longer first. A task that
    /// overlaps an earlier one is drawn over it. A task shorter than `minMinutes` is still drawn
    /// that tall: it grows down into the free time after it, or, when the next task starts too
    /// soon, up into the free time before it, so the next task keeps its own start and length.
    /// Only a run of short tasks with no free time on either side pushes what follows down.
    static func stack(for spans: [(start: Int, end: Int)], minMinutes: Int) -> [Placement] {
        var result: [Placement] = []
        for (index, span) in spans.enumerated() {
            // Where the tasks that ended before this one starts have been drawn to.
            var floor = Int.min
            for earlier in 0..<index where spans[earlier].end <= span.start {
                floor = max(floor, result[earlier].drawEnd)
            }
            var drawStart = max(span.start, floor)
            var drawEnd = max(span.end, drawStart + minMinutes)
            if let next = spans[(index + 1)...].first(where: { $0.start >= span.end })?.start, drawEnd > next {
                let grownUp = max(floor, next - minMinutes)
                if next - grownUp >= minMinutes {
                    drawStart = grownUp
                    drawEnd = next
                }
            }
            var placement = Placement(drawStart: drawStart, drawEnd: drawEnd, clearStart: drawStart, clearEnd: drawEnd)
            for earlier in result where earlier.drawStart < drawEnd && drawStart < earlier.drawEnd {
                placement.coversEarlier = true
                if earlier.drawStart <= drawStart && earlier.drawEnd >= drawEnd {
                    placement.depth = min(2, max(placement.depth, earlier.depth + 1))
                }
            }
            result.append(placement)
        }
        for index in result.indices {
            var clear = [(start: result[index].drawStart, end: result[index].drawEnd)]
            for later in result[(index + 1)...] {
                clear = clear.flatMap { piece -> [(start: Int, end: Int)] in
                    guard later.drawStart < piece.end && piece.start < later.drawEnd else { return [piece] }
                    var parts: [(start: Int, end: Int)] = []
                    if piece.start < later.drawStart { parts.append((piece.start, later.drawStart)) }
                    if later.drawEnd < piece.end { parts.append((later.drawEnd, piece.end)) }
                    return parts
                }
            }
            var best = (start: result[index].drawStart, end: result[index].drawStart)
            for piece in clear where piece.end - piece.start > best.end - best.start { best = piece }
            result[index].clearStart = best.start
            result[index].clearEnd = best.end
        }
        return result
    }
}
