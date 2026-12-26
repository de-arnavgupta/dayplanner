import SwiftData
import SwiftUI
import TipKit

/// A day: the day dial, and beneath it the day's tasks as a plain system list.
///
/// The dial shows the shape of the day and is where a task is moved: hold its pill and glide it
/// round the circle. The list is where a task is read, ticked off and opened. Calendar events are
/// pills too, in the calendar's colour, and rows in the list; they cannot be moved or ticked.
struct DayDialDayView: View {
    let date: Date
    let allTasks: [PlannerTask]
    let dragCoordinator: SpatialDragCoordinator
    let onTapTask: (PlannerTask) -> Void
    let onFocusTask: (PlannerTask) -> Void
    let onDropComplete: ((ActiveDragPayload, DragDropTarget)) -> Void
    /// The page on screen, not a neighbour kept ready beside it: only this one tells the drag
    /// coordinator where its dial and All-day strip are.
    var isCurrent = true
    /// A task to bring into view in the list, cleared once shown.
    var revealTaskID: Binding<UUID?> = .constant(nil)
    /// Opens Unfinished Tasks from the "not done from earlier" row, shown on today only.
    var onOpenUnfinished: (() -> Void)? = nil
    /// Opens the Inbox tab, from "3 waiting in Inbox" at the end of today.
    var onOpenInbox: (() -> Void)? = nil
    /// Opens Energy, from the row that says the day has too many tiring hours.
    var onOpenEnergy: (() -> Void)? = nil
    /// Opens a new task on this day, from the invitation on a day with nothing planned.
    var onAddTask: (() -> Void)? = nil
    /// Copies today's events in from Calendar, offered on that same invitation while it is not on.
    var onConnectCalendar: (() -> Void)? = nil
    /// Calendar was just turned on from that invitation, and has been read.
    var calendarJustConnected = false
    /// Told how much of the top the bars may have as the list is scrolled (see ScrollChrome).
    var onChromeChange: ((ScrollChrome) -> Void)? = nil
    /// Raised to bring the list back to its top, where the dial is.
    var scrollToTop = 0

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    /// The width the day has on screen, which sets the size of the dial.
    @State private var width: CGFloat = 0
    @State private var isHolding = false
    /// Where this day's dial is on screen, kept so it can be told again to the drag coordinator
    /// when the page comes back into view.
    @State private var dialFrame = CGRect.zero
    /// A copy of a Calendar event being deleted, while it asks about Calendar.
    @State private var deletingCalendarCopy: PlannerTask?
    /// Tasks whose steps are open in the list.
    @State private var openSteps: Set<UUID> = []
    /// The row just brought into view, marked for a moment so the eye finds it.
    @State private var flashedBlockID: UUID?
    /// A late task whose Move menu asked to pick a time.
    @State private var pickingLate: LateTask?
    /// The list is scrolled down: the All-day row folds away with the strip above it.
    @State private var chrome = ScrollChrome.top
    /// The room the bars, the week strip and the All-day row take at the top, given to the list
    /// as a margin (see the list's ignoresSafeArea). It stays the same while they come and go, so
    /// the list never moves: they slide over it, and at its top it is already below them.
    @State private var topRoom: CGFloat = 0
    /// The room last measured, applied to `topRoom` once it has settled.
    @State private var measuredRoom: CGFloat = 0

    /// The app's moves, one tip at a time, whichever is of use now.
    @State private var moveTips = TipGroup(.firstAvailable) {
        TickTip()
        GlideTip()
        ColorTip()
        CarryTip()
        DragPlusTip()
    }

    private var preferences: AppPreferences { .shared }
    /// The row at the very top of the list.
    private var topMark: String { "top-\(topRoom)" }
    private var calendar: Calendar { .current }

    /// The list's sections, as Reminders names the parts of a day.
    private enum DayPart: String, CaseIterable, Identifiable {
        case morning = "Morning"
        case afternoon = "Afternoon"
        case evening = "Evening"

        var id: String { rawValue }

        func contains(_ minute: Int) -> Bool {
            switch self {
            case .morning: minute < 12 * 60
            case .afternoon: minute >= 12 * 60 && minute < 17 * 60
            case .evening: minute >= 17 * 60
            }
        }

        static func of(_ minute: Int) -> DayPart {
            allCases.first { $0.contains(minute) } ?? .evening
        }

        var symbol: String {
            switch self {
            case .morning: "sunrise.fill"
            case .afternoon: "sun.max.fill"
            case .evening: "moon.stars.fill"
            }
        }

        var tint: Color {
            switch self {
            case .morning: PlannerTheme.morningTint
            case .afternoon: PlannerTheme.afternoonTint
            case .evening: PlannerTheme.eveningTint
            }
        }

        /// A card's background: the surface with a faint wash of the part's colour, so the
        /// morning, afternoon and evening cards tell apart at a glance.
        var cardBackground: Color {
            switch self {
            case .morning: PlannerTheme.morningCard
            case .afternoon: PlannerTheme.afternoonCard
            case .evening: PlannerTheme.eveningCard
            }
        }
    }

    /// The dial is as wide as the screen lets it be, up to 340 points. At that size a pill is 31
    /// points thick, over the 28 points the system asks of anything that is touched.
    private var dialDiameter: CGFloat {
        if isWide { return min(480, max(320, wideColumnWidth - 44)) }
        return width > 0 ? min(340, max(240, width - 56)) : 340
    }

    /// A wide window (iPad, or a Mac-sized one): the dial takes a column of its own on the left,
    /// larger, and the day's list sits beside it. Narrower windows keep the iPhone layout.
    private var isWide: Bool { width >= 700 }

    private var wideColumnWidth: CGFloat { min(560, width * 0.5) }

    var body: some View {
        let dayKey = DayKeyFormatter.string(from: date, calendar: calendar)
        let allDayTasks = allTasks
            .filter { $0.isAllDay && $0.occurs(on: date, calendar: calendar) }
            .sorted { $0.allDayOrder < $1.allDayOrder }
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: date, calendar: calendar)
            .sorted { ($0.startMinute, $0.durationMinutes) < ($1.startMinute, $1.durationMinutes) }
        let keepsAllDayRow = !allDayTasks.isEmpty || blocks.contains { !$0.isBookendAnchor }
        let tasksByID = Dictionary(allTasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let window = SpatialDragCoordinator.dayWindow(
            in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
            draggedTaskID: nil,
            fallbackWake: preferences.wakeMinuteOfDay,
            fallbackSleep: preferences.sleepMinuteOfDay
        )

        VStack(spacing: 0) {
            // One clock for the day, on the minute: the time in the dial's middle and its hand change
            // as the phone's clock does, and color keeps pace with them.
            TimelineView(.everyMinute) { context in
                let relation = TimelineLayoutEngine.dayRelation(for: date, relativeTo: context.date, calendar: calendar)
                let nowSecond = DayKeyFormatter.secondOfDay(from: context.date, calendar: calendar)

                HStack(alignment: .top, spacing: 0) {
                if isWide {
                    dial(blocks, tasksByID: tasksByID, window: window, relation: relation, nowSecond: nowSecond)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 36)
                        .padding(.leading, 12)
                        .frame(width: wideColumnWidth)
                }

                ScrollViewReader { proxy in
                List {
                    if !isWide {
                        Section {
                            // The very top of the list, which "Show the Dial" goes back to, and
                            // the room kept there for the bars and strips (see topRoom). A row,
                            // not the header: going to a header's mark stops at its first row.
                            // Its mark changes with its height, which makes it a new row: a day opened
                            // from the week learns its room after its first layout, and there the
                            // list kept the old row's height, with the dial behind the title bar.
                            Color.clear.frame(height: topRoom).id(topMark)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets())
                                .listRowSeparator(.hidden)
                                .accessibilityHidden(true)
                            dial(blocks, tasksByID: tasksByID, window: window, relation: relation, nowSecond: nowSecond)
                                .frame(maxWidth: .infinity)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets())
                                .listRowSeparator(.hidden)
                        }
                        .withoutTopSectionMargin()
                    }

                    // A move worth knowing now, for someone new, right under the dial it is made on.
                    if relation == .today, isCurrent, onAddTask != nil, let tip = moveTips.currentTip {
                        Section {
                            TipView(tip)
                                .tipBackground(Color.clear)
                                .listRowInsets(EdgeInsets())
                        }
                    }

                    // Left undone on earlier days, on today: a quiet link beside the first heading
                    // that opens them all (MED-11.1). With no heading to sit beside, a row.
                    let earlierCount = relation == .today && onOpenUnfinished != nil
                        ? LateTasks.earlier(from: allTasks, before: context.date, calendar: calendar).count
                        : 0
                    let firstPart = DayPart.allCases.first { part in blocks.contains { part.contains($0.startMinute) } }
                    if earlierCount > 0, firstPart == nil, let onOpenUnfinished {
                        Section {
                            linkRow("\(earlierCount) not done from earlier", systemImage: "arrow.uturn.forward", hint: "Opens Unfinished Tasks", open: onOpenUnfinished)
                        }
                    }

                    // Too many tiring hours, or a long run of them: said in words, on today and
                    // days ahead, while Energy is on (7.10).
                    if relation != .past, preferences.energyMonitorEnabled, let onOpenEnergy,
                       let notice = EnergyDay.make(blocks: blocks, limitHours: preferences.tiringHoursLimit).notice {
                        Section {
                            linkRow(notice, systemImage: "bolt.heart", hint: "Opens Energy", open: onOpenEnergy)
                        }
                    }

                    // Tasks sharing their time carry a quiet mark on their own rows, with Line Up in
                    // their touch-and-hold menu; no row of its own. Not on a day already past.
                    // Calendar events are moved like tasks, so their overlaps are marked too.
                    let overlaps = relation == .past ? [:] : Self.overlaps(in: blocks)

                    // A day with nothing planned but Wake Up and Bedtime says so under the circle
                    // and offers the first step, as it does on the first day after setup.
                    let invites = relation != .past && onAddTask != nil && !blocks.contains { !$0.isBookendAnchor }
                    if invites, let onAddTask {
                        Section {
                            invitation(onAddTask, named: relation == .today, hasAllDay: !allDayTasks.isEmpty)
                        }
                    }

                    if blocks.isEmpty, !invites {
                        Section {
                            ContentUnavailableView(
                                "Nothing Planned",
                                systemImage: "sun.max",
                                description: Text("Tap + to add a task.")
                            )
                        }
                    } else if !blocks.isEmpty {
                        // Two or more not done in their time: one Move for them all, above the list,
                        // in place of a Move on every row. One alone keeps its Move on its row.
                        let lates: [LateTask] = blocks.compactMap { block in
                            guard !block.isBookendAnchor, let task = tasksByID[block.taskID],
                                  case .missed = Self.state(of: block, relation: relation, nowSecond: nowSecond) else { return nil }
                            return LateTask(task: task, dayKey: dayKey)
                        }
                        let movesTogether = lates.count > 1
                        if movesTogether {
                            Section {
                                lateRow(lates, relation: relation)
                            }
                        }

                        ForEach(DayPart.allCases) { part in
                            let rows = blocks.filter { part.contains($0.startMinute) }
                            if !rows.isEmpty {
                                Section {
                                    ForEach(rows) { block in
                                        let task = tasksByID[block.taskID]
                                        if let task, !task.subtasks.isEmpty, !block.isBookendAnchor {
                                            // The steps open in place, beneath the task, and save as they are ticked.
                                            DisclosureGroup(isExpanded: stepsOpen(task.id)) {
                                                ForEach(task.sortedSubtasks) { step in
                                                    stepRow(step)
                                                        .listRowBackground(part.cardBackground)
                                                }
                                            } label: {
                                                row(block, task: task, dayKey: dayKey, relation: relation, nowSecond: nowSecond, overlap: overlaps[block.id], tasksByID: tasksByID, movesAlone: !movesTogether)
                                            }
                                            // The group is the list's row here, so it carries the tint.
                                            .listRowBackground(
                                                Group {
                                                    if block.id == flashedBlockID {
                                                        TaskColorStyle(token: block.colorToken).badgeColor.opacity(0.2)
                                                    } else {
                                                        part.cardBackground
                                                    }
                                                }
                                            )
                                        } else {
                                            row(block, task: task, dayKey: dayKey, relation: relation, nowSecond: nowSecond, overlap: overlaps[block.id], tasksByID: tasksByID, movesAlone: !movesTogether)
                                        }
                                    }
                                } header: {
                                    HStack(alignment: .firstTextBaseline) {
                                        // In the part's colour, with its sun or moon, so the day
                                        // scans by when.
                                        Label(part.rawValue, systemImage: part.symbol)
                                            .labelStyle(.titleAndIcon)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(part.tint)
                                        Spacer(minLength: 8)
                                        if part == firstPart, earlierCount > 0, let onOpenUnfinished {
                                            earlierLink(earlierCount, open: onOpenUnfinished)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // What waits for a time, named once, quietly, at the end of today (Q-8.1).
                    if relation == .today, let onOpenInbox {
                        let waiting = allTasks.filter { $0.isInbox && !$0.isHiddenLocally && !$0.isCompleted }.count
                        if waiting > 0 {
                            Section {
                                linkRow("\(waiting) waiting in Inbox", systemImage: "tray", hint: "Opens the Inbox", open: onOpenInbox)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .withoutTopScrollEdge()
                .onChange(of: tipFacts(blocks, relation: relation, nowSecond: nowSecond), initial: true) { _, facts in
                    guard let facts else { return }
                    MoveTips.hasTaskAhead = facts.ahead
                    MoveTips.hasTaskToTick = facts.toTick
                }
                .listSectionSpacing(.compact)
                // The dial's section has no header, and takes no room for one.
                .environment(\.defaultMinListHeaderHeight, 0)
                .scrollContentBackground(.hidden)
                // On a phone the room is the dial's header, so going to the top goes above it; on
                // an iPad, with the dial beside the list, a margin.
                .contentMargins(.top, isWide ? topRoom : 0, for: .scrollContent)
                .contentMargins(.top, topRoom, for: .scrollIndicators)
                .contentMargins(.bottom, 96, for: .scrollContent)
                // On a phone the bars, the week strip and the All-day row make way as the list goes
                // down; nothing does on an iPad.
                .reportsScrollChrome(
                    Binding(get: { chrome }, set: { new in
                        withAnimation(reduceMotion ? nil : PlannerMotion.quick) { chrome = new }
                    }),
                    hides: !isWide,
                    room: topRoom
                )
                .onChange(of: chrome) { _, new in
                    guard isCurrent else { return }
                    onChromeChange?(new)
                }
                // A day swiped to says where its own list is.
                .onChange(of: isCurrent) { _, current in
                    if current { onChromeChange?(chrome) }
                }
                .onChange(of: scrollToTop) {
                    guard isCurrent else { return }
                    goToTop(proxy)
                }
                .task(id: revealTaskID.wrappedValue) {
                    guard let id = revealTaskID.wrappedValue,
                          let block = blocks.first(where: { $0.taskID == id }) else { return }
                    // Once the tab has changed, so the list is on screen to scroll.
                    try? await Task.sleep(for: .milliseconds(350))
                    // Rows far down are not built yet, so a single animated scroll stops short:
                    // jump there first, then settle on the row once it exists.
                    proxy.scrollTo(block.id, anchor: .center)
                    try? await Task.sleep(for: .milliseconds(80))
                    withAnimation(reduceMotion ? nil : PlannerMotion.quick) {
                        proxy.scrollTo(block.id, anchor: .center)
                        flashedBlockID = block.id
                    }
                    revealTaskID.wrappedValue = nil
                    try? await Task.sleep(for: .seconds(1.6))
                    withAnimation(.easeOut(duration: 0.6)) { flashedBlockID = nil }
                }
                // To the top of the screen whatever is over it, with the room the bars and strips
                // take given back as a margin. Left to the safe area, the list itself moved down
                // and up as they came and went, and what was being read jolted.
                .ignoresSafeArea(.container, edges: .top)
                // Measured only with everything shown, and then left alone while the bars come and
                // go: changed, it nudged the list, which read as scrolling, and the bars flickered.
                // It grows at once, but shrinks (a day's last all-day task gone) only once settled:
                // while the strips slide back in it reads short for a moment.
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { room in
                    // Nor while something is carried: the All-day row comes for it, over the list.
                    guard chrome == .top || isWide, !dragCoordinator.isDragging else { return }
                    measuredRoom = room
                    if room > topRoom { topRoom = room }
                }
                .task(id: measuredRoom) {
                    guard measuredRoom < topRoom else { return }
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled, chrome == .top || isWide else { return }
                    withAnimation(reduceMotion ? nil : PlannerMotion.quick) { topRoom = measuredRoom }
                }
                }
                }
            }
            // Over the list, not above it: folding it away does not move what is being read.
            .safeAreaInset(edge: .top, spacing: 0) {
                // Away while the list is scrolled down, but back for a task being carried, which
                // may be dropped on it.
                // On a day with no task at all it takes no room, and the circle moves up. With a
                // task on the circle its room stays, even empty: a pill pulled straight up has to
                // be off the circle by the time it is here (see carryRadius).
                if (chrome == .top || isWide) && keepsAllDayRow || dragCoordinator.isDragging {
                    AllDayStripView(
                        date: date,
                        allDayTasks: allDayTasks,
                        dragCoordinator: dragCoordinator,
                        isCurrent: isCurrent,
                        onTapTask: onTapTask,
                        onToggleComplete: { toggleCompleted($0, on: dayKey) },
                        onDropComplete: onDropComplete,
                        menuItems: { moveMenu($0, dayKey: dayKey) }
                    )
                    .background(PlannerTheme.paperCanvas)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .sheet(item: $pickingLate) { late in
            LatePickTimeSheet(late: late, allTasks: allTasks)
        }
        .calendarDeleteDialog(task: $deletingCalendarCopy)
    }

    private struct TipFacts: Equatable {
        var ahead: Bool
        var toTick: Bool
    }

    /// What today has that a tip could be about; nothing on other days, which leave it as it is.
    private func tipFacts(_ blocks: [TimelineRenderBlock], relation: DayRelation, nowSecond: Int) -> TipFacts? {
        guard relation == .today, isCurrent, onAddTask != nil else { return nil }
        let waiting = blocks.filter { !$0.isBookendAnchor && !$0.isCompleted }
        return TipFacts(
            ahead: waiting.contains { $0.startMinute * 60 > nowSecond },
            toTick: waiting.contains { $0.startMinute * 60 <= nowSecond }
        )
    }

    /// What an empty day says, with the one thing to do about it. The first task ever made gets
    /// its own words.
    /// "Nothing planned" is said once: here on today, whose dial tells the time, and in the dial's
    /// middle on other days.
    private func invitation(_ add: @escaping () -> Void, named: Bool, hasAllDay: Bool) -> some View {
        let isFirst = !allTasks.contains { !$0.isBookendAnchor }
        return ContentUnavailableView {
            if named {
                Text("Nothing Planned Yet")
                    .font(.title3.bold())
            }
        } description: {
            Text("Add a task to see it on the circle.")
        } actions: {
            Button(isFirst ? "Add Your First Task" : "Add a Task") {
                AudioHapticEngine.shared.playSelectionTick()
                add()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            if !preferences.importCalendarsEnabled, let onConnectCalendar {
                Button("Add Events from Calendar", action: onConnectCalendar)
                    .buttonStyle(.borderless)
                    .padding(.top, 4)
            } else if calendarJustConnected, preferences.importCalendarsEnabled {
                // In the button's place, so an empty calendar does not look like a tap that failed.
                Text(named && !hasAllDay ? "Calendar is on. Nothing in it today." : "Calendar is on.")
                    .font(.subheadline)
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .padding(.top, 4)
            }
        }
        // At the largest text sizes the buttons still come up on the first screen.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.vertical, -8)
    }

    // MARK: The dial

    /// Upcoming, under way, done or missed: the same rule wherever a task is drawn (the dial, the week).
    static func state(of block: TimelineRenderBlock, relation: DayRelation, nowSecond: Int) -> DayDialPill.State {
        // Wake Up and Bedtime are not ticked: they have happened once their time has come, and
        // never show a tick, even where done tasks do.
        if block.isBookendAnchor {
            switch relation {
            case .past: return .passed
            case .future: return .upcoming
            case .today: return nowSecond >= block.startMinute * 60 ? .passed : .upcoming
            }
        }
        if block.isCompleted { return .done }
        switch relation {
        case .past: return .missed
        case .future: return .upcoming
        case .today:
            let now = Double(nowSecond) / 60
            let start = Double(block.startMinute)
            let length = Double(max(1, block.durationMinutes))
            if now >= start + length { return .missed }
            if now > start { return .running(fraction: (now - start) / length) }
            return .upcoming
        }
    }

    @ViewBuilder
    private func dial(
        _ blocks: [TimelineRenderBlock],
        tasksByID: [UUID: PlannerTask],
        window: (wake: Int, sleep: Int),
        relation: DayRelation,
        nowSecond: Int
    ) -> some View {
        // Everything in the list beneath is on the circle. Wake Up and Bedtime are pills like any
        // other, at the two ends of the bright part of the line, but they are not counted as tasks.
        let tasks = blocks.filter { !$0.isBookendAnchor }
        // Calendar events are pills like tasks, and are glided like them.
        let pills = blocks.map { block in
            let style = TaskColorStyle(token: block.colorToken)
            return DayDialPill(
                id: block.taskID.uuidString,
                startMinute: block.startMinute,
                endMinute: min(1440, block.startMinute + max(1, block.durationMinutes)),
                color: style.badgeColor,
                onColor: style.onBadgeColor(colorScheme: colorScheme),
                symbol: block.iconName,
                state: Self.state(of: block, relation: relation, nowSecond: nowSecond)
            )
        }
        // Something carried onto the dial from outside it (the +, or a task from the Inbox).
        let restingScale = DayDialLayout(tasks: pills.map {
            DayDialLayout.Task(id: $0.id, start: Double($0.startMinute), end: Double(max($0.endMinute, $0.startMinute + 1)))
        }, face: AppPreferences.shared.dialFace).resting()
        let carried = carriedThing()
        let arrival = dragCoordinator.isDragging
            ? dragCoordinator.dialDropMinute.map {
                DayDialArrival(startMinute: $0, length: dragCoordinator.draggedTaskDurationMinutes ?? 15, color: carried.color)
            }
            : nil
        let nowMinute = nowSecond / 60
        // Every task or event under way; the one ending soonest is named, as in the bar above the
        // tabs, so the two always agree.
        let happening = blocks.filter { !$0.isBookendAnchor }
        let underWay = relation == .today
            ? happening
                .filter { !$0.isCompleted && $0.startMinute <= nowMinute && nowMinute < $0.startMinute + $0.durationMinutes }
                .sorted { ($0.startMinute + $0.durationMinutes, $0.startMinute) < ($1.startMinute + $1.durationMinutes, $1.startMinute) }
            : []
        let running = underWay.first
        let next = relation == .today ? happening.first { !$0.isCompleted && $0.startMinute > nowMinute } : nil

        DayDial(
            pills: pills,
            wakeMinute: window.wake,
            sleepMinute: window.sleep,
            diameter: dialDiameter,
            onMove: { id, startMinute in
                guard let task = UUID(uuidString: id).flatMap({ tasksByID[$0] }) else { return }
                GlideTip().invalidate(reason: .actionPerformed)
                // A repeating task moves on this day only.
                TaskQuickActions.change(
                    task,
                    on: dayKey,
                    message: "Moved to \(DayKeyFormatter.formatTime(minuteOfDay: startMinute))",
                    in: modelContext
                ) { $0.startMinuteOfDay = startMinute }
            },
            onTap: { id in
                if let task = UUID(uuidString: id).flatMap({ tasksByID[$0] }) { onTapTask(task) }
            },
            onHold: { isHolding = $0 },
            arriving: arrival,
            onCarry: { carry in carryOffDial(carry, tasksByID: tasksByID) },
            now: relation == .today ? Double(nowSecond) / 60 : nil
        ) { move in
            let moving = move.flatMap { move in blocks.first { $0.taskID.uuidString == move.id } }
            let done = tasks.filter(\.isCompleted).count
            // A focus session on one of today's tasks runs on here once Focus is closed.
            let session = FocusSessionStore.shared.session.flatMap { $0.dayKey == dayKey ? $0 : nil }
            let focusing = session.flatMap { session in blocks.first { $0.taskID == session.taskID } }

            if relation == .today, arrival == nil, moving == nil, focusing == nil {
                // Today, at rest: the time the hand points at, and in one line what is under way
                // or what comes next.
                VStack(spacing: 3) {
                    Text(DayKeyFormatter.formatTime(minuteOfDay: nowMinute))
                        .font(.system(.title, design: .rounded, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Group {
                        if let running {
                            // What is under way, then until when, each on its own line: run
                            // together, the time was left alone on the last line.
                            let until = DayKeyFormatter.formatTime(minuteOfDay: (running.startMinute + running.durationMinutes) % 1440)
                            VStack(spacing: 0) {
                                if underWay.count > 1 {
                                    Text("\(underWay.count) under way")
                                } else {
                                    Text("Now: \(Text(running.title).fontWeight(.semibold).foregroundStyle(.primary))")
                                        .lineLimit(2)
                                }
                                Text("until \(until)")
                                    .lineLimit(1)
                            }
                        } else if let next {
                            // On two lines, as what is under way is.
                            VStack(spacing: 0) {
                                Text("Next: \(Text(next.title).fontWeight(.semibold).foregroundStyle(.primary))")
                                    .lineLimit(2)
                                Text("at \(DayKeyFormatter.formatTime(minuteOfDay: next.startMinute))")
                                    .lineLimit(1)
                            }
                        } else if !tasks.isEmpty {
                            Text("\(done) of \(tasks.count) done")
                        } else if onAddTask == nil {
                            Text("Nothing planned")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                }
            } else {
            VStack(spacing: 2) {
                Group {
                    if arrival != nil {
                        Text(carried.isNew ? "Add at" : "Move to")
                    } else if moving != nil {
                        Text("Move to")
                    } else if let session, focusing != nil {
                        Text(session.isRunning ? (session.isBreak ? "Break" : "Focusing") : "Paused")
                    } else if running != nil {
                        Text(underWay.count > 1 ? "\(underWay.count) under way" : "Now")
                    } else if next != nil {
                        Text("Next")
                    } else {
                        // A day ahead with nothing ticked yet is counted as Week counts it: "3 tasks".
                        Text(tasks.isEmpty ? "Nothing planned"
                             : relation == .future && done == 0 ? (tasks.count == 1 ? "1 task" : "\(tasks.count) tasks")
                             : "\(done) of \(tasks.count) done")
                    }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PlannerTheme.inkSecondary)

                if arrival != nil {
                    Text(carried.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                } else if let shown = moving ?? focusing ?? running ?? next {
                    Text(shown.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                }

                Group {
                    if let arrival {
                        Text(DayKeyFormatter.formatTimeRange(startMinute: arrival.startMinute, durationMinutes: arrival.length))
                    } else if let move, let moving {
                        Text(DayKeyFormatter.formatTimeRange(startMinute: move.startMinute, durationMinutes: moving.durationMinutes))
                    } else if let session, focusing != nil {
                        // The system counts the seconds itself while running.
                        if session.isRunning, let end = session.shown.endDate, end > Date() {
                            Text(timerInterval: Date()...end, countsDown: true)
                        } else {
                            Text(FocusTimerView.formatted(session.shown.remainingSeconds(at: Date()), hideSeconds: false))
                        }
                    } else if let running {
                        Text("until \(DayKeyFormatter.formatTime(minuteOfDay: (running.startMinute + running.durationMinutes) % 1440))")
                    } else if let next {
                        Text("at \(DayKeyFormatter.formatTime(minuteOfDay: next.startMinute))")
                    }
                }
                .font(.subheadline)
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(PlannerTheme.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            }
        }
        // Tell the drag coordinator where the dial is and its face, so a task carried
        // onto it lands at the time under the finger.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            dialFrame = frame
            guard isCurrent else { return }
            dragCoordinator.dialFrame = frame
            dragCoordinator.dialOwner = dayKey
        }
        .onChange(of: pills.placements, initial: true) {
            guard isCurrent else { return }
            dragCoordinator.dialScale = restingScale
        }
        .onChange(of: isCurrent, initial: true) {
            // Swiped to: this day's dial is now the one a carried task lands on.
            guard isCurrent else { return }
            dragCoordinator.dialOwner = dayKey
            dragCoordinator.dialFrame = dialFrame
            dragCoordinator.dialScale = restingScale
        }
        .onDisappear {
            // Not if the next day's dial has already taken its place.
            if dragCoordinator.dialOwner == dayKey { dragCoordinator.dialFrame = .zero }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppPreferences.shared.dialFace == .twelve
            ? "The day on a 12-hour clock face, morning outside, afternoon and evening inside"
            : "The day on a 24-hour circle")
        .accessibilityValue(
            (relation == .today ? "It is \(DayKeyFormatter.formatTime(minuteOfDay: nowMinute)). " : "")
            + (tasks.isEmpty
                ? "Nothing planned"
                : "\(tasks.count) tasks, \(tasks.filter(\.isCompleted).count) done. The tasks are listed below.")
        )
    }

    /// What is being carried in the drag, as the dial's middle and landing mark show it.
    private func carriedThing() -> (title: String, color: Color, isNew: Bool) {
        if case .movingTask(_, let title, _, let colorToken, _, _, _) = dragCoordinator.payload {
            return (title, TaskColorStyle(token: colorToken).badgeColor, false)
        }
        return ("New Task", TaskColorStyle(token: preferences.defaultColorToken).badgeColor, true)
    }

    private var dayKey: String { DayKeyFormatter.string(from: date, calendar: calendar) }

    // MARK: The list

    private func row(
        _ block: TimelineRenderBlock,
        task: PlannerTask?,
        dayKey: String,
        relation: DayRelation,
        nowSecond: Int,
        overlap: Overlap? = nil,
        tasksByID: [UUID: PlannerTask] = [:],
        movesAlone: Bool = true
    ) -> some View {
        let style = TaskColorStyle(token: block.colorToken)
        // The others it shares time with, by name: "Dinner", "Dinner and Call".
        let sharesWith = overlap.map { $0.group.filter { $0.id != block.id }.map(\.title).formatted(.list(type: .and)) }
        let nowMinute = nowSecond / 60
        let isRunning = relation == .today && !block.isCompleted
            && block.startMinute <= nowMinute && nowMinute < block.startMinute + block.durationMinutes
        // Every task is ticked, calendar events too; only Wake Up and Bedtime, which mark the day's ends, are not.
        let canTick = !block.isBookendAnchor
        // Everything but Wake Up and Bedtime is moved, duplicated and deleted alike.
        let canMove = !block.isBookendAnchor
        // Wake Up and Bedtime mark the day's ends: they are never struck through.
        let isDone = block.isCompleted && canTick
        // Its time has passed without a tick: said in words, with a way out (MED-3.1).
        let late: LateTask? = {
            guard canTick, let task, case .missed = Self.state(of: block, relation: relation, nowSecond: nowSecond) else { return nil }
            return LateTask(task: task, dayKey: dayKey)
        }()

        // The row is a button, so the list highlights it on touch like any other row.
        return Button {
            if let task { onTapTask(task) }
        } label: {
            TaskRowStack {
                // The same symbol the task's pill carries on the dial, always in its own color.
                Image(systemName: block.iconName)
                    .font(.footnote.weight(.semibold))
                    .taskRowPillSymbol()
                    .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                    .frame(width: 30, height: 40)
                    .background(style.badgeColor.opacity(isDone ? 0.5 : 1), in: .capsule)
            } words: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(block.title)
                        .font(.body.weight(.medium))
                        // Explicit ink: inside a button, .primary would take the tint.
                        .foregroundStyle(isDone ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                        .strikethrough(isDone)

                    TaskRowDetails {
                        if late != nil {
                            Text("Not done")
                                .fontWeight(.semibold)
                        }
                        if isRunning {
                            Text("Now")
                                .fontWeight(.semibold)
                                .foregroundStyle(style.badgeColor.readable(against: PlannerTheme.elevatedSurface))
                        }
                        if block.isExternal {
                            Image(systemName: "calendar")
                                .accessibilityLabel("Calendar event")
                        }
                        Text(
                            block.isBookendAnchor
                                ? DayKeyFormatter.formatTime(minuteOfDay: block.startMinute % 1440)
                                // The two times alone: the length in brackets is the gap between them,
                                // and with it a busy row ran to two lines. The Inbox, with no times, keeps it.
                                : "\(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute % 1440))–\(DayKeyFormatter.formatTime(minuteOfDay: (block.startMinute + block.durationMinutes) % 1440))"
                        )
                        .monospacedDigit()
                        // Shares its time: said in a word after the time it is about, in orange as
                        // a caution, like "Not done"; no row of its own. Touch and hold says with what.
                        // Said once per run, on its first row, with how many share the time: on a
                        // busy day a word on every row turned the list orange and meant nothing.
                        // The others still name the run in their touch-and-hold menu.
                        if let sharesWith, let overlap, overlap.group.first?.id == block.id {
                            Text("· \(overlap.group.count) overlap")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color(uiColor: .systemOrange).readable(against: PlannerTheme.elevatedSurface))
                                .accessibilityLabel("Overlaps \(sharesWith)")
                        }
                        if block.subtaskCount > 0 {
                            HStack(spacing: 4) {
                                Image(systemName: "checklist")
                                    .accessibilityHidden(true)
                                Text("\(block.completedSubtaskCount)/\(block.subtaskCount)")
                                    .monospacedDigit()
                                    .accessibilityLabel("\(block.completedSubtaskCount) of \(block.subtaskCount) steps done")
                            }
                            .padding(.leading, 4)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(PlannerTheme.inkSecondary)
                }
            } controls: {
                if let late, movesAlone {
                    LateMoveButton(late: late, allTasks: allTasks) { pickingLate = $0 }
                }

                if canTick, let task {
                    Button {
                        toggleCompleted(task, on: dayKey)
                    } label: {
                        Image(systemName: block.isCompleted ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(block.isCompleted ? style.badgeColor : Color(uiColor: .tertiaryLabel))
                            .contentTransition(.symbolEffect(.replace))
                            // 44pt to touch, without making the row taller.
                            .contentShape(.circle.inset(by: -10))
                    }
                    // Borderless keeps it a separate target inside the row's button.
                    .buttonStyle(.borderless)
                    .accessibilityLabel(block.isCompleted ? "Mark incomplete" : "Mark complete")
                }
            }
            .contentShape(Rectangle())
        }
        .keepsSwipesFromPages(canTick)
        .listRowBackground(
            Group {
                if block.id == flashedBlockID {
                    style.badgeColor.opacity(0.2)
                } else {
                    DayPart.of(block.startMinute).cardBackground
                }
            }
        )
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if canTick, let task {
                Button {
                    toggleCompleted(task, on: dayKey)
                } label: {
                    Label(block.isCompleted ? "Undo" : "Done", systemImage: "checkmark")
                }
                // Swipe buttons have white labels: colours deepened until they read.
                .tint(style.badgeColor.fillUnderWhite)

                if FocusTimerView.isFocusable(
                    startMinute: block.startMinute,
                    durationMinutes: block.durationMinutes,
                    isToday: relation == .today,
                    nowSecond: nowSecond
                ) {
                    Button {
                        onFocusTask(task)
                    } label: {
                        Label("Focus", systemImage: "timer")
                    }
                    .tint(PlannerTheme.liveIndicator.fillUnderWhite)
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canMove, let task {
                Button(role: .destructive) {
                    delete(task, on: dayKey)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                // Destructive is red, whatever the app's color (the list takes the app's tint).
                .tint(.red)
            }
        }
        // Touch and hold: the moves a drag can't make on the dial, which only changes the time.
        .contextMenu {
            if let overlap, let sharesWith {
                overlapMenu(overlap, sharesWith: sharesWith, tasksByID: tasksByID, dayKey: dayKey)
            }
            if canMove, let task {
                moveMenu(task, dayKey: dayKey)
            }
        }
        // The same moves, and a nudge either way, as named actions for VoiceOver.
        .accessibilityActions {
            if let late {
                LateMoveItems(late: late, allTasks: allTasks) { pickingLate = $0 }
            }
            if let overlap, overlap.fits {
                Button("Line Up") { lineUp(overlap, tasksByID: tasksByID, dayKey: dayKey) }
            }
            if canMove, let task {
                if task.startMinuteOfDay != nil {
                    Button("Move 15 minutes earlier") {
                        TaskQuickActions.shift(task, on: dayKey, byMinutes: -15, in: modelContext)
                    }
                    Button("Move 15 minutes later") {
                        TaskQuickActions.shift(task, on: dayKey, byMinutes: 15, in: modelContext)
                    }
                }
                moveMenu(task, dayKey: dayKey)
            }
        }
    }

    /// Move to today (from another day), to the next day, to the Inbox; duplicate; delete.
    @ViewBuilder
    private func moveMenu(_ task: PlannerTask, dayKey: String) -> some View {
        let todayKey = DayKeyFormatter.string(from: Date(), calendar: calendar)
        let nextKey = calendar.date(byAdding: .day, value: 1, to: date).map { DayKeyFormatter.string(from: $0, calendar: calendar) }
        if dayKey != todayKey {
            Button("Move to Today", systemImage: "arrow.uturn.backward") {
                TaskQuickActions.move(task, from: dayKey, toDay: todayKey, in: modelContext)
            }
        }
        if let nextKey, nextKey != todayKey {
            Button("Move to \(TaskQuickActions.dayName(nextKey))", systemImage: "arrow.right") {
                TaskQuickActions.move(task, from: dayKey, toDay: nextKey, in: modelContext)
            }
        }
        Button("Move to Inbox", systemImage: "tray") {
            TaskQuickActions.moveToInbox(task, from: dayKey, in: modelContext)
        }
        Button("Duplicate", systemImage: "plus.square.on.square") {
            TaskQuickActions.duplicate(task, on: dayKey, in: modelContext)
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) {
            delete(task, on: dayKey)
        }
    }

    /// A row that opens somewhere else: "7 not done from earlier" at the top of today, opening
    /// Unfinished Tasks, and "3 waiting in Inbox" at its end.
    /// The tasks left undone on earlier days, as a small link at the end of the first heading.
    private func earlierLink(_ count: Int, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 3) {
                Text("\(count) from earlier")
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .imageScale(.small)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(PlannerTheme.accentText)
            .textCase(nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(count) not done from earlier")
        .accessibilityHint("Opens Unfinished Tasks")
    }

    /// The tasks not done in their time, counted, with one Move for them all: each into its own
    /// free time, so none lands on another, with one Undo. Each row's touch-and-hold menu still
    /// moves one alone, a picked time included.
    private func lateRow(_ lates: [LateTask], relation: DayRelation) -> some View {
        let anyTimed = lates.contains { !$0.task.isAllDay && $0.task.startMinuteOfDay != nil }
        let beforeEvening = relation == .today && DayKeyFormatter.minuteOfDay(from: .now) < LateMove.eveningMinute
        return HStack(spacing: 12) {
            Image(systemName: "clock.badge.exclamationmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PlannerTheme.inkSecondary)
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
            Text(relation == .today ? "\(lates.count) not done yet" : "\(lates.count) not done")
                .font(.body)
                .foregroundStyle(PlannerTheme.inkPrimary)
            Spacer(minLength: 0)
            Menu {
                Button(relation == .today && anyTimed ? "Next Free Time" : "Today", systemImage: "clock") {
                    TaskQuickActions.moveAll(lates, .nextFreeTime, among: allTasks, in: modelContext)
                }
                if anyTimed && beforeEvening {
                    Button("This Evening", systemImage: "moon") {
                        TaskQuickActions.moveAll(lates, .thisEvening, among: allTasks, in: modelContext)
                    }
                }
                Button("Tomorrow", systemImage: "arrow.right") {
                    TaskQuickActions.moveAll(lates, .tomorrow, among: allTasks, in: modelContext)
                }
                Button("Inbox", systemImage: "tray") {
                    TaskQuickActions.moveAll(lates, .inbox, among: allTasks, in: modelContext)
                }
            } label: {
                Text("Move All")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.plannerChipText)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(Color.plannerAppTint)
            .accessibilityLabel("Move all \(lates.count) not done")
        }
    }

    private func linkRow(_ text: String, systemImage: String, hint: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .frame(width: 30, height: 30)
                Text(text)
                    .font(.body)
                    .foregroundStyle(PlannerTheme.inkPrimary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(hint)
    }

    // MARK: Steps

    private func stepsOpen(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { openSteps.contains(id) },
            set: { open in
                if open { openSteps.insert(id) } else { openSteps.remove(id) }
            }
        )
    }

    /// A step under its task: tick it here and it is saved at once.
    private func stepRow(_ step: TaskSubtask) -> some View {
        Button {
            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                step.isCompleted.toggle()
                try? modelContext.save()
            }
            if step.isCompleted {
                AudioHapticEngine.shared.playCompletionFeedback()
            } else {
                AudioHapticEngine.shared.playSelectionTick()
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: step.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(step.isCompleted ? PlannerTheme.inkSecondary : Color(uiColor: .tertiaryLabel))
                    .contentTransition(.symbolEffect(.replace))
                Text(step.title)
                    .font(.subheadline)
                    .foregroundStyle(step.isCompleted ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                    .strikethrough(step.isCompleted)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(step.title)
        .accessibilityValue(step.isCompleted ? "Done" : "Not done")
        .accessibilityAddTraits(step.isCompleted ? .isSelected : [])
    }

    // MARK: Overlaps

    /// Runs of tasks that share time, each run in order of start. Finished tasks and the day's two
    /// ends don't count; calendar events do, as things to plan around.
    static func overlapGroups(in blocks: [TimelineRenderBlock]) -> [[TimelineRenderBlock]] {
        let timed = blocks
            .filter { !$0.isBookendAnchor && !$0.isCompleted && $0.durationMinutes > 0 }
            .sorted { ($0.startMinute, $0.durationMinutes) < ($1.startMinute, $1.durationMinutes) }
        var groups: [[TimelineRenderBlock]] = []
        var current: [TimelineRenderBlock] = []
        var end = 0
        for block in timed {
            if !current.isEmpty, block.startMinute < end {
                current.append(block)
                end = max(end, block.startMinute + block.durationMinutes)
            } else {
                if current.count > 1 { groups.append(current) }
                current = [block]
                end = block.startMinute + block.durationMinutes
            }
        }
        if current.count > 1 { groups.append(current) }
        return groups
    }

    /// Whether the group, put one after the other, ends before the next thing on the day starts,
    /// so lining it up makes no new overlap. Follows `TaskQuickActions.lineUp`.
    static func lineUpFits(_ group: [TimelineRenderBlock], in blocks: [TimelineRenderBlock]) -> Bool {
        guard let first = group.first else { return false }
        let ids = Set(group.map(\.id))
        var end = first.startMinute + first.durationMinutes
        for block in group.dropFirst() {
            end = max(block.startMinute, end) + block.durationMinutes
        }
        let next = blocks
            .filter { !ids.contains($0.id) && $0.startMinute >= first.startMinute }
            .map(\.startMinute)
            .min() ?? 1440
        return end <= min(next, 1440)
    }

    /// A run of tasks sharing their time, and whether lining them up makes no new overlap.
    struct Overlap {
        let group: [TimelineRenderBlock]
        let fits: Bool
    }

    /// Each overlapping block's run, by block id.
    static func overlaps(in blocks: [TimelineRenderBlock]) -> [UUID: Overlap] {
        var result: [UUID: Overlap] = [:]
        for group in overlapGroups(in: blocks) {
            let overlap = Overlap(group: group, fits: lineUpFits(group, in: blocks))
            for block in group { result[block.id] = overlap }
        }
        return result
    }

    /// Heads the touch-and-hold menu of a task that shares its time: what it overlaps, and the fix
    /// when there is room. Without room, the header says how to move one by hand.
    @ViewBuilder
    private func overlapMenu(_ overlap: Overlap, sharesWith: String, tasksByID: [UUID: PlannerTask], dayKey: String) -> some View {
        Section("Overlaps \(sharesWith)") {
            if overlap.fits {
                Button("Line Up", systemImage: "rectangle.split.3x1") {
                    lineUp(overlap, tasksByID: tasksByID, dayKey: dayKey)
                }
            } else {
                Button("No Room to Line Up", systemImage: "rectangle.split.3x1") {}
                    .disabled(true)
            }
        }
    }

    /// One after the other, in order of start.
    private func lineUp(_ overlap: Overlap, tasksByID: [UUID: PlannerTask], dayKey: String) {
        let tasks = overlap.group.compactMap { tasksByID[$0.taskID] }
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            TaskQuickActions.lineUp(tasks, on: dayKey, in: modelContext)
        }
    }

    // MARK: Actions

    /// Back to the top, where the dial is ("Show the Dial", or the top reached by hand).
    private func goToTop(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : PlannerMotion.settle) {
            proxy.scrollTo(topMark, anchor: .top)
        }
    }

    private func toggleCompleted(_ task: PlannerTask, on dayKey: String) {
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            task.toggleCompleted(on: dayKey)
            try? modelContext.save()
        }
        if task.isCompleted(on: dayKey) {
            TickTip().invalidate(reason: .actionPerformed)
            AudioHapticEngine.shared.playCompletionFeedback()
        } else {
            AudioHapticEngine.shared.playSelectionTick()
        }
    }

    /// A pill glided out past the circle is carried like a task from the Inbox: let go on a day in
    /// the week strip it moves there at the same time, on All-day it becomes all-day, on the Inbox
    /// tab it goes to the Inbox, and back on the dial it takes the time under the finger. Resting
    /// on a day does not open it: the page under the finger stays.
    private func carryOffDial(_ carry: DayDialCarry, tasksByID: [UUID: PlannerTask]) {
        switch carry {
        case .began(let id, let point):
            guard let task = UUID(uuidString: id).flatMap({ tasksByID[$0] }) else { return }
            CarryTip().invalidate(reason: .actionPerformed)
            dragCoordinator.beginTaskDrag(task: task, at: point)
            dragCoordinator.dropsOnInboxTab = true
        case .moved(let point):
            guard dragCoordinator.isDragging else { return }
            dragCoordinator.updateDrag(to: point, onSwitchDay: { _ in }, onOpenInbox: {})
        case .ended:
            guard dragCoordinator.isDragging else { return }
            if let result = dragCoordinator.endDrag(), result.1 != .none {
                onDropComplete(result)
            } else {
                dragCoordinator.cancelDrag()
            }
        }
    }

    /// A repeating task loses only this day; any other task is deleted. Either can be undone.
    /// A copy of a Calendar event asks whether its event goes too; a reminder's copy is kept out of
    /// sight rather than removed, so the next import does not bring it back.
    private func delete(_ task: PlannerTask, on dayKey: String) {
        if task.isCalendarCopy {
            deletingCalendarCopy = task
            return
        }
        UndoCenter.shared.record("Deleted \(task.title)", before: [task])
        if task.isExternal {
            task.isHiddenLocally = true
        } else if task.recurrence != .none {
            if !task.excludedDayKeys.contains(dayKey) {
                task.excludedDayKeys.append(dayKey)
            }
        } else {
            modelContext.delete(task)
        }
        try? modelContext.save()
        AudioHapticEngine.shared.playDeleteFeedback()
    }
}


private extension View {
    /// The dial starts right under the week strip, so the first tasks are seen without scrolling.
    @ViewBuilder
    func withoutTopSectionMargin() -> some View {
        if #available(iOS 26.0, *) {
            listSectionMargins(.top, 0)
        } else {
            self
        }
    }
}
