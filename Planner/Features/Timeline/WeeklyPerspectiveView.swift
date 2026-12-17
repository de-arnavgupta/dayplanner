import SwiftUI

/// The week as seven threads, one per day, with each task a wide pill on its thread. The hours keep
/// their order but not an equal height: hours with tasks get room and empty hours fold up, so a
/// glance shows what each day holds and roughly when, without the detail of the day's own timeline.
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
    /// The height the card and the tab bar take from the bottom of the grid. The grid scrolls under
    /// both, and is fitted to what is left above them.
    @State private var cardInset: CGFloat = 170
    @State private var gridScroll = ScrollPosition()
    /// Where the grid is scrolled to. Read when the selection moves, never drawn, so not observed.
    @State private var gridOffset = GridOffset()

    private final class GridOffset {
        var y: CGFloat = 0
    }
    private var calendar: Calendar { .current }
    private var preferences: AppPreferences { .shared }

    private let leadingRailWidth: CGFloat = 36
    private let sidePadding: CGFloat = 10
    /// Wake Up and Bedtime: smaller than a task, so they cap the thread without competing with it.
    private let markerSize: CGFloat = 22
    private let threadWidth: CGFloat = 2.5

    /// Where a day stands against the clock: all behind us, under way, or all ahead.
    private enum DayPhase {
        case past
        case today(nowMinute: Int)
        case ahead

        /// 0 before a stretch of the day starts, 1 once it is over, the share gone by in between.
        func elapsed(startMinute: Int, durationMinutes: Int) -> Double {
            switch self {
            case .past: 1
            case .ahead: 0
            case .today(let now):
                max(0, min(1, Double(now - startMinute) / Double(max(1, durationMinutes))))
            }
        }
    }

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

        VStack(spacing: 0) {
            dayHeaderStrip(days: days, accent: accent)
                .padding(.horizontal, sidePadding)
                .padding(.top, 4)
                .padding(.bottom, 8)

            GeometryReader { proxy in
                let columnWidth = max(24, (proxy.size.width - sidePadding * 2 - leadingRailWidth) / 7)
                let pillWidth = min(36, (columnWidth - 12).rounded(.down))
                let visibleHeight = max(160, proxy.size.height - cardInset)
                // The week fits above the card when it can; a full week scrolls under it instead.
                let scale = WeekTimeScale(
                    spans: blocksByDay.flatMap { $0 }.map {
                        WeekTimeScale.Span(
                            start: $0.startMinute,
                            end: $0.startMinute + $0.durationMinutes,
                            // Every task is at least a circle; a marker needs only its own size.
                            minHeight: $0.isBookendAnchor ? markerSize + 6 : pillWidth
                        )
                    },
                    wakeMinute: preferences.wakeMinuteOfDay,
                    sleepMinute: preferences.sleepMinuteOfDay
                )
                .fitted(to: visibleHeight - 8)

                ScrollView(.vertical, showsIndicators: false) {
                    // Redrawn once a minute: today's thread, pills and time label follow the clock.
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        let today = calendar.startOfDay(for: context.date)
                        let nowMinute = minuteOfDay(context.date)
                        let showsNow = days.contains { calendar.isDate($0, inSameDayAs: today) }
                            && nowMinute >= scale.startMinute && nowMinute <= scale.endMinute

                        ZStack(alignment: .topLeading) {
                            hourLabels(scale, nowMinute: showsNow ? nowMinute : nil)

                            HStack(alignment: .top, spacing: 0) {
                                Spacer().frame(width: leadingRailWidth)

                                ForEach(Array(days.enumerated()), id: \.element) { index, day in
                                    let start = calendar.startOfDay(for: day)
                                    dayColumn(
                                        day: day,
                                        blocks: blocksByDay[index],
                                        scale: scale,
                                        width: columnWidth,
                                        pillWidth: pillWidth,
                                        selectedID: current?.id,
                                        phase: start < today ? .past : (start == today ? .today(nowMinute: nowMinute) : .ahead)
                                    )
                                }
                            }
                            .padding(.horizontal, sidePadding)

                            if showsNow {
                                nowLabel(scale, minute: nowMinute)
                            }
                        }
                    }
                    .offset(x: dragX)
                    .padding(.bottom, 8)
                }
                .scrollPosition($gridScroll)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
                    gridOffset.y = y
                }
                .contentShape(.rect)
                .simultaneousGesture(weekSwipe(width: proxy.size.width))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
                // The grid follows the card: a task picked off screen on a long day is scrolled to.
                .onChange(of: current?.id) { _, _ in
                    guard let block = current?.block else { return }
                    let top = scale.y(forMinute: block.startMinute)
                    let bottom = scale.y(forMinute: block.startMinute + block.durationMinutes)
                    let visible = gridOffset.y...(gridOffset.y + visibleHeight)
                    guard top < visible.lowerBound + 8 || bottom > visible.upperBound - 8 else { return }
                    let target = max(0, min(scale.totalHeight + 8 - visibleHeight, top - visibleHeight / 3))
                    withAnimation(reduceMotion ? nil : PlannerMotion.gentle) {
                        gridScroll.scrollTo(y: target)
                    }
                }
                // A full week opens on the present, not on the morning that is already over.
                .onAppear {
                    guard days.contains(where: calendar.isDateInToday) else { return }
                    let nowY = scale.y(forMinute: minuteOfDay(Date()))
                    guard nowY > visibleHeight * 0.7 else { return }
                    gridScroll.scrollTo(y: max(0, min(scale.totalHeight + 8 - visibleHeight, nowY - visibleHeight / 3)))
                }
                // The card floats over the grid as glass: a full week scrolls on beneath it.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    dayCard(day: focusDay, items: dayItems, index: currentIndex)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 8 + floatingChromeClearance)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardInset = $0 }
                }
            }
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
                    withAnimation(reduceMotion ? nil : PlannerMotion.snappy) { dragX = 0 }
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
                withAnimation(PlannerMotion.snappy) {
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
                            .foregroundStyle(isToday ? accent.readable() : PlannerTheme.inkSecondary)

                        Text(day.formatted(.dateTime.day()))
                            .font(.subheadline.weight(isSelected || isToday ? .bold : .semibold).monospacedDigit())
                            .foregroundStyle(
                                isSelected
                                    ? PlannerTheme.paperCanvas
                                    : (isToday ? accent.readable() : PlannerTheme.inkPrimary)
                            )
                            .frame(width: 28, height: 28)
                            .background {
                                if isSelected {
                                    Circle().fill(PlannerTheme.inkPrimary)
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

    /// The hours down the leading edge. There are no rules across the week: the threads carry the
    /// structure, and where hours crowd together only those with room are named.
    private func hourLabels(_ scale: WeekTimeScale, nowMinute: Int?) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(scale.labelledHours(minSpacing: 13), id: \.self) { hour in
                let y = scale.y(forMinute: hour * 60)
                // The current time takes the place of an hour label it would sit on.
                let isUnderNow = nowMinute.map { abs(scale.y(forMinute: $0) - y) < 13 } ?? false
                Text(DayKeyFormatter.formatTime(minuteOfDay: hour % 24 * 60))
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(PlannerTheme.inkTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: leadingRailWidth - 6, height: 14, alignment: .trailing)
                    .opacity(isUnderNow ? 0 : 1)
                    .offset(y: y - 7)
            }
        }
        .padding(.horizontal, sidePadding)
        .frame(height: scale.totalHeight, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The current time, in the hour rail.
    private func nowLabel(_ scale: WeekTimeScale, minute: Int) -> some View {
        Text(DayKeyFormatter.formatTime(minuteOfDay: minute))
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(PlannerTheme.liveIndicator)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: leadingRailWidth - 6, height: 16, alignment: .trailing)
            .offset(y: scale.y(forMinute: minute) - 8)
            .padding(.horizontal, sidePadding)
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
        pillWidth: CGFloat,
        selectedID: String?,
        phase: DayPhase
    ) -> some View {
        // Drawing order: by start, the longer first, so a task inside another is drawn on top of it.
        let timed = blocks.filter { !$0.isBookendAnchor }.sorted {
            $0.startMinute == $1.startMinute ? $0.durationMinutes > $1.durationMinutes : $0.startMinute < $1.startMinute
        }
        let anchors = blocks.filter(\.isBookendAnchor)
        // One column per day: a task that overlaps an earlier one is drawn over it, as on the day's
        // timeline, so every pill keeps a width that can be read and tapped.
        let placements = WeekTimeScale.stack(for: timed.map { ($0.startMinute, $0.startMinute + $0.durationMinutes) })
        // The thread runs from the day's first thing to its last: Wake Up to Bedtime, as a rule.
        let threadTop = blocks.map(\.startMinute).min().map { scale.y(forMinute: $0) } ?? WeekTimeScale.topInset
        let threadBottom = blocks.map { $0.startMinute + $0.durationMinutes }.max().map { scale.y(forMinute: $0) }
            ?? scale.totalHeight - WeekTimeScale.topInset
        // The part of the day already behind us is drawn in the app's color, as on the day's spine.
        let elapsedBottom: CGFloat = switch phase {
        case .past: threadBottom
        case .today(let nowMinute): max(threadTop, min(threadBottom, scale.y(forMinute: nowMinute)))
        case .ahead: threadTop
        }

        return ZStack(alignment: .top) {
            Capsule()
                .fill(PlannerTheme.spineLine)
                .frame(width: threadWidth, height: max(0, threadBottom - threadTop))
                .offset(y: threadTop)

            if elapsedBottom > threadTop {
                Capsule()
                    .fill(PlannerTheme.liveIndicator)
                    .frame(width: threadWidth, height: elapsedBottom - threadTop)
                    .offset(y: threadTop)
            }

            // Where today is now. A task running at this moment covers it and shows the time itself,
            // by how far its color has filled.
            if case .today(let nowMinute) = phase, nowMinute >= scale.startMinute, nowMinute <= scale.endMinute {
                Circle()
                    .fill(PlannerTheme.liveIndicator)
                    .frame(width: 8, height: 8)
                    .offset(y: scale.y(forMinute: nowMinute) - 4)
                    .accessibilityHidden(true)
            }

            ForEach(anchors) { anchor in
                let top = scale.y(forMinute: anchor.startMinute)
                let bottom = scale.y(forMinute: anchor.startMinute + anchor.durationMinutes)
                dayMarker(anchor, hasPassed: phase.elapsed(startMinute: anchor.startMinute, durationMinutes: 1) >= 1)
                    .offset(y: (top + bottom - markerSize) / 2)
            }

            ForEach(Array(timed.enumerated()), id: \.element.id) { index, block in
                let placement = placements[index]
                let top = scale.y(forMinute: block.startMinute)
                // A hair of the thread shows between two tasks that meet.
                let height = max(8, scale.y(forMinute: block.startMinute + block.durationMinutes) - top - 2)
                // The icon sits in the part no later task covers.
                let clearTop = max(0, scale.y(forMinute: placement.clearStart) - top)
                let clearBottom = min(height, scale.y(forMinute: placement.clearEnd) - top - 2)
                weekBlock(
                    block,
                    day: day,
                    width: max(12, pillWidth - CGFloat(placement.depth) * 9),
                    height: height,
                    iconTop: clearTop,
                    iconRoom: clearBottom - clearTop,
                    coversEarlier: placement.coversEarlier,
                    isSelected: selectedID == Self.itemID(day: day, block: block),
                    elapsed: phase.elapsed(startMinute: block.startMinute, durationMinutes: block.durationMinutes)
                )
                .offset(y: top + 1)
            }
        }
        .frame(width: width, height: scale.totalHeight, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectDay(day)
        }
    }

    /// Wake Up or Bedtime on a day's thread: in its own color once that moment has passed, gray
    /// while it is still ahead.
    private func dayMarker(_ anchor: TimelineRenderBlock, hasPassed: Bool) -> some View {
        let style = TaskColorStyle(token: anchor.colorToken)
        return Image(systemName: anchor.iconName)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(hasPassed ? style.onBadgeColor(colorScheme: colorScheme) : PlannerTheme.inkSecondary)
            .frame(width: markerSize, height: markerSize)
            .background {
                Circle().fill(hasPassed ? style.badgeColor.opacity(0.92) : PlannerTheme.pillWaiting)
            }
            .background(PlannerTheme.paperCanvas, in: .circle)
            .accessibilityHidden(true)
    }

    private func weekBlock(
        _ block: TimelineRenderBlock,
        day: Date,
        width: CGFloat,
        height: CGFloat,
        iconTop: CGFloat,
        iconRoom: CGFloat,
        coversEarlier: Bool,
        isSelected: Bool,
        elapsed: Double
    ) -> some View {
        let style = TaskColorStyle(token: block.colorToken)
        // The timeline's pill: fully rounded ends, the icon in the middle.
        let shape = Capsule(style: .continuous)
        // The day timeline's three states: gray while waiting, the color pouring in from the top
        // while it runs, the full color once it is over or ticked off.
        let filled = style.badgeColor.opacity(block.isCompleted ? 0.55 : 0.92)
        let waiting = PlannerTheme.pillWaiting
        let isRunning = elapsed > 0.01 && elapsed < 0.99 && !block.isCompleted
        let isWaiting = elapsed <= 0.01 && !block.isCompleted
        let feather = min(0.18, 12 / max(1, height))
        let fill: AnyShapeStyle = isRunning
            ? AnyShapeStyle(
                LinearGradient(
                    stops: [
                        .init(color: filled, location: 0),
                        .init(color: filled, location: max(0, elapsed - feather)),
                        .init(color: waiting, location: min(1, elapsed + feather)),
                        .init(color: waiting, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            : AnyShapeStyle(isWaiting ? waiting : filled)
        let showsIcon = width >= 14 && iconRoom >= 14
        let iconSize: CGFloat = width >= 28 && iconRoom >= 26 ? 15 : 11
        // On gray the icon is ink; a white glyph nearly disappears there.
        let iconCenter = (iconTop + iconRoom / 2) / max(1, height)
        let iconIsOnGray = isWaiting || (isRunning && elapsed < iconCenter)

        return Button {
            AudioHapticEngine.shared.playSelectionTick()
            PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
                selectedItemID = Self.itemID(day: day, block: block)
                referenceMinute = block.startMinute
                if !calendar.isDate(day, inSameDayAs: anchorDate) { onFocusDay(day) }
            }
        } label: {
            shape
                .fill(fill)
                // The colors are a little see-through; the page under them keeps the thread out.
                .background(PlannerTheme.paperCanvas, in: shape)
                .overlay(alignment: .top) {
                    if showsIcon {
                        Image(systemName: block.iconName)
                            .font(.system(size: iconSize, weight: .semibold))
                            .foregroundStyle(iconIsOnGray ? PlannerTheme.inkPrimary : style.onBadgeColor(colorScheme: colorScheme))
                            .frame(width: width - 2, height: iconRoom)
                            .clipped()
                            .offset(y: iconTop)
                    }
                }
                .overlay {
                    if isSelected {
                        shape.strokeBorder(PlannerTheme.inkPrimary, lineWidth: 2)
                    }
                }
                .frame(width: width, height: height)
                // Over an earlier task: a ring of the page color parts the two pills.
                .background {
                    if coversEarlier {
                        shape.fill(PlannerTheme.paperCanvas).padding(-2)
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
    /// Wake Up and Bedtime are the same every day, so they are left out.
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
                .fill(style?.badgeColor ?? PlannerTheme.pillWaiting)
                .frame(width: 32, height: 42)
                .overlay {
                    Image(systemName: item?.block.iconName ?? "calendar")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(style?.onBadgeColor(colorScheme: colorScheme) ?? PlannerTheme.inkPrimary)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.map {
                    "\(dayName), \(DayKeyFormatter.formatTimeRange(startMinute: $0.block.startMinute, durationMinutes: $0.block.durationMinutes))"
                } ?? day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .lineLimit(1)

                Text(item?.block.title ?? "Nothing planned")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(item == nil ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let index, items.count > 1 {
                Text("\(index + 1) of \(items.count)")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(PlannerTheme.inkSecondary)

                // Up and down: the day has more tasks either side.
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PlannerTheme.inkTertiary)
            }
        }
        // The card stays put; what it shows slides with the finger and changes inside it.
        .offset(cardOffset)
        .opacity(cardOpacity)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(shape)
        // Pills pass behind the glass; a veil of the page color keeps the card's words readable.
        .background(PlannerTheme.paperCanvas.opacity(0.5), in: shape)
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
        withAnimation(reduceMotion ? nil : PlannerMotion.snappy) {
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

/// The week view's time axis, from wake-up (or the week's earliest task) to bedtime (or the latest
/// task's end), on whole hours. The hours keep their order but not an equal height: a stretch with
/// a task on any day gets room, a stretch with none folds up, and a short task is given the height
/// it needs to be seen and tapped. Within one stretch, equal time is still equal height.
struct WeekTimeScale: Equatable {
    /// Room above the first hour so its label isn't clipped.
    static let topInset: CGFloat = 10
    /// Points per minute, loosest fit to tightest: free time takes far less room than planned time.
    static let quietRates: ClosedRange<CGFloat> = 0.25...0.55
    static let busyRates: ClosedRange<CGFloat> = 0.7...1.2
    /// Two tasks with a few free minutes between them still show a piece of thread.
    static let minimumGapHeight: CGFloat = 8

    /// Something drawn on the axis, on any day of the week, and the least height it can be drawn at.
    struct Span: Equatable {
        var start: Int
        var end: Int
        var minHeight: CGFloat
    }

    let startMinute: Int
    let endMinute: Int
    private let spans: [Span]
    /// The minutes where the pace changes, and how far down the axis each one is.
    private var stops: [Int]
    private var offsets: [CGFloat]

    init(spans: [Span], wakeMinute: Int, sleepMinute: Int) {
        let earliest = spans.map(\.start).min() ?? wakeMinute
        let bedtime = DayWindow.sleepMinuteAfterWake(wake: wakeMinute, sleep: sleepMinute)
        let latest = spans.map(\.end).max() ?? bedtime
        let start = max(0, min(wakeMinute, earliest)) / 60 * 60
        let end = min(24 * 60, (max(bedtime, latest) + 59) / 60 * 60)
        startMinute = start
        endMinute = end
        self.spans = spans
            .map { Span(start: max(start, $0.start), end: min(end, $0.end), minHeight: $0.minHeight) }
            .filter { $0.end > $0.start }
            .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        (stops, offsets) = Self.layout(start: start, end: end, spans: self.spans, looseness: 0)
    }

    /// The same axis, loosened until it fills `availableHeight`, as far as the rates allow. A week
    /// too full to fit keeps its tightest form and scrolls; a light one stops short of the screen
    /// rather than stretch its empty hours.
    func fitted(to availableHeight: CGFloat) -> WeekTimeScale {
        let target = availableHeight - Self.topInset * 2
        func height(_ looseness: CGFloat) -> CGFloat {
            Self.layout(start: startMinute, end: endMinute, spans: spans, looseness: looseness).offsets.last ?? 0
        }
        var low: CGFloat = 0
        var high: CGFloat = 1
        if height(0) >= target {
            high = 0
        } else if height(1) <= target {
            low = 1
        } else {
            for _ in 0..<14 {
                let middle = (low + high) / 2
                if height(middle) <= target { low = middle } else { high = middle }
            }
        }
        var copy = self
        (copy.stops, copy.offsets) = Self.layout(start: startMinute, end: endMinute, spans: spans, looseness: min(low, high))
        return copy
    }

    /// Lays the axis out: each stretch between two neighbouring starts or ends gets a height from
    /// its length, at the planned or the free rate, and then any span still under its least height
    /// has its stretches scaled up to reach it. Scaling only ever adds height, so one pass is enough.
    private static func layout(
        start: Int,
        end: Int,
        spans: [Span],
        looseness: CGFloat
    ) -> (stops: [Int], offsets: [CGFloat]) {
        let quiet = quietRates.lowerBound + (quietRates.upperBound - quietRates.lowerBound) * looseness
        let busy = busyRates.lowerBound + (busyRates.upperBound - busyRates.lowerBound) * looseness
        var points: Set<Int> = [start, end]
        for span in spans {
            points.insert(span.start)
            points.insert(span.end)
        }
        let stops = points.sorted()
        let indexOfStop = Dictionary(uniqueKeysWithValues: stops.enumerated().map { ($1, $0) })
        // How many spans cover each stretch, counted with one sweep.
        var change = [Int](repeating: 0, count: stops.count)
        for span in spans {
            change[indexOfStop[span.start]!] += 1
            change[indexOfStop[span.end]!] -= 1
        }
        var heights: [CGFloat] = []
        var covering = 0
        for index in 0..<(stops.count - 1) {
            covering += change[index]
            let minutes = CGFloat(stops[index + 1] - stops[index])
            heights.append(covering > 0 ? minutes * busy : max(minimumGapHeight, minutes * quiet))
        }
        for span in spans {
            let range = indexOfStop[span.start]!..<indexOfStop[span.end]!
            let current = heights[range].reduce(0, +)
            guard current > 0, current < span.minHeight else { continue }
            let factor = span.minHeight / current
            for index in range { heights[index] *= factor }
        }
        var offsets: [CGFloat] = [0]
        for height in heights { offsets.append(offsets[offsets.count - 1] + height) }
        return (stops, offsets)
    }

    /// Vertical position of a minute, measured from the top of the axis.
    func y(forMinute minute: Int) -> CGFloat {
        let clamped = max(startMinute, min(endMinute, minute))
        // The last stop at or before the minute.
        var low = 0
        var high = stops.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if stops[middle] <= clamped { low = middle } else { high = middle - 1 }
        }
        guard low < stops.count - 1 else { return Self.topInset + offsets[low] }
        let share = CGFloat(clamped - stops[low]) / CGFloat(stops[low + 1] - stops[low])
        return Self.topInset + offsets[low] + (offsets[low + 1] - offsets[low]) * share
    }

    var totalHeight: CGFloat { y(forMinute: endMinute) + Self.topInset }

    /// Whole hours inside the axis.
    var hourMarks: [Int] { Array((startMinute / 60)...(endMinute / 60)) }

    /// The hours to name down the rail: each at least `minSpacing` below the one named before it,
    /// so folded-up hours don't print over each other.
    func labelledHours(minSpacing: CGFloat) -> [Int] {
        var result: [Int] = []
        var lastY = -CGFloat.infinity
        for hour in hourMarks {
            let position = y(forMinute: hour * 60)
            guard position - lastY >= minSpacing else { continue }
            result.append(hour)
            lastY = position
        }
        return result
    }

    /// How one task sits in its day's single column.
    struct Placement: Equatable {
        /// 0 is the full width. A task that sits wholly inside an earlier one is drawn narrower on
        /// top of it (1, then 2), so the one underneath stays visible on both sides.
        var depth = 0
        /// Drawn over part of an earlier task: it gets a ring of the page color to part the two.
        var coversEarlier = false
        /// The longest stretch that no later task covers, where the icon goes. Empty when a later
        /// task covers all of it.
        var clearStart: Int
        var clearEnd: Int
    }

    /// One column per day. `spans` are in drawing order: by start, the longer first. A task that
    /// overlaps an earlier one is drawn over it.
    static func stack(for spans: [(start: Int, end: Int)]) -> [Placement] {
        var result: [Placement] = []
        for (index, span) in spans.enumerated() {
            var placement = Placement(clearStart: span.start, clearEnd: span.end)
            for earlier in 0..<index where spans[earlier].start < span.end && span.start < spans[earlier].end {
                placement.coversEarlier = true
                if spans[earlier].start <= span.start && spans[earlier].end >= span.end {
                    placement.depth = min(2, max(placement.depth, result[earlier].depth + 1))
                }
            }
            result.append(placement)
        }
        for index in result.indices {
            var clear = [spans[index]]
            for later in spans[(index + 1)...] {
                clear = clear.flatMap { piece -> [(start: Int, end: Int)] in
                    guard later.start < piece.end && piece.start < later.end else { return [piece] }
                    var parts: [(start: Int, end: Int)] = []
                    if piece.start < later.start { parts.append((piece.start, later.start)) }
                    if later.end < piece.end { parts.append((later.end, piece.end)) }
                    return parts
                }
            }
            var best = (start: spans[index].start, end: spans[index].start)
            for piece in clear where piece.end - piece.start > best.end - best.start { best = piece }
            result[index].clearStart = best.start
            result[index].clearEnd = best.end
        }
        return result
    }
}
