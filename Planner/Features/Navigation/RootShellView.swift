import AppIntents
import Combine
import CoreSpotlight
import EventKit
import SwiftData
import SwiftUI
import TipKit

/// The tabs, in the order the tab bar shows them. Settings is not a tab: it opens from the •••
/// menu, since it is visited a handful of times.
enum RootTab: String, CaseIterable, Identifiable {
    case timeline
    case week
    case inbox

    var id: String { rawValue }

    var title: String {
        switch self {
        case .timeline: "Today"
        case .week: "Week"
        case .inbox: "Inbox"
        }
    }

    var iconName: String {
        switch self {
        case .timeline: "clock"
        case .week: "calendar"
        case .inbox: "tray"
        }
    }
}

struct TaskEditorPresentation: Identifiable, Equatable {
    let id = UUID()
    var taskID: UUID?
    var prefilledDayKey: String?
    var prefilledStartMinute: Int?
    var prefilledDuration: Int = AppPreferences.shared.defaultTaskMinutes
    var prefilledAllDay: Bool = false
    var prefilledInbox: Bool = false
    /// What the add sheet's More carries into the form.
    var prefilledTitle: String?
    var prefilledRecurrence: RecurrenceFrequency?
    var prefilledAlertOffsets: [Int]?
    var prefilledAlertAtEnd: Bool?
}

struct RootShellView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    @Query(sort: \PlannerTask.createdAt) private var allTasks: [PlannerTask]

    @State private var selectedTab: RootTab = .timeline
    /// The Inbox is choosing several: its own bar of actions takes the bottom, so the Now bar waits.
    @State private var isInboxSelecting = false
    @State private var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    /// How much of the top Today's bars have (see ScrollChrome): at the top everything; scrolling
    /// down nothing, for the most room; scrolling back up the bar, with the small dial in it.
    @State private var dayChrome = ScrollChrome.top
    private var dayFolded: Bool { dayChrome != .top }
    /// Raised to bring the day back to its top, where the dial is.
    @State private var dayScrollToTop = 0
    /// The week strip was swiped to a week without the day on screen; Today brings it back.
    @State private var stripIsAway = false
    @State private var stripReturn = 0
    @State private var dateTransitionForward: Bool = true
    /// Set while a sideways drag on the day turned out to be a task being moved.
    @State private var perspective: TimelinePerspective = .daily
    @State private var dragCoordinator = SpatialDragCoordinator()
    @State private var editorPresentation: TaskEditorPresentation?
    /// The focus session, kept while Focus is closed.
    @Bindable private var focus = FocusSessionStore.shared
    @State private var showCatchUpSheet = false
    @State private var showEnergySheet = false
    @State private var copiedDayTasksSourceKey: String?
    @State private var pendingRecurringDeleteTask: PlannerTask?
    /// A copy of a Calendar event dropped on the trash, while it asks about Calendar.
    @State private var pendingCalendarDeleteTask: PlannerTask?
    @State private var pendingSingleDeleteTask: PlannerTask?
    @State private var showMonthCalendarSheet = false
    @State private var showSettings = false
    /// Calendar was asked for from an empty day, and refused.
    @State private var calendarWasDenied = false
    /// It was allowed, and has been read: the empty day says so until the app is next opened.
    @State private var calendarJustConnected = false
    /// Where the Now bar's + is on screen.
    @State private var plusFrame = CGRect.zero
    /// The present minute, so the Now bar comes and goes as tasks start and end.
    @State private var nowTick = Date()
    /// The window the tabs are in, kept to find where each tab sits while something is carried.
    @State private var windowBox = WindowBox()
    /// Bottom safe-area inset inside a tab (includes the system tab bar) and at the root (home indicator only).
    /// The floating + row sits just above the tab bar using the difference.
    @State private var rootBottomInset: CGFloat = 0
    /// Set while a drag starts from the +, so lifting the finger doesn't also count as a tap.
    @State private var fabDragStarted = false
    @State private var isInboxDragInFlight = false
    /// The Week's circles zoom open into their day.
    @Namespace private var weekZoom
    /// The day opened from the week, while it is on screen.
    @State private var openedDay: Date?
    /// The day a task was just saved to, so the timeline can move there once the editor closes.
    @State private var savedTaskDayKey: String?
    @State private var syncTask: Task<Void, Never>?
    @State private var pastIncompleteCount = 0
    /// When calendars and reminders were last imported, so returning to the app re-imports at most
    /// every ten minutes.
    @State private var lastExternalImport: Date?

    private var preferences: AppPreferences { .shared }

    /// Saves come in bursts (a drop, then a reorder, then a save): widgets, Spotlight and alerts are
    /// synced once a burst settles, not after every save.
    private func scheduleSync() {
        syncTask?.cancel()
        syncTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            // A copy of a Calendar event changed here goes to its event (two-way sync).
            EventKitImporter.shared.writeChanges(in: modelContext)
            refreshPastIncompleteCount()
            syncWidgetAndSpotlight()
            await NotificationScheduler.shared.syncNotifications(
                for: allTasks,
                morningPlanningEnabled: preferences.morningPlanningEnabled,
                overdueNudgeEnabled: preferences.overdueNudgeEnabled
            )
        }
    }

    /// The Catch Up badge doesn't need to be exact on every redraw: it's counted after saves and when
    /// the app comes back.
    private func refreshPastIncompleteCount() {
        let count = LateTasks.earlier(from: allTasks).count
        if count != pastIncompleteCount { pastIncompleteCount = count }
    }

    var body: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        ZStack {
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { rootBottomInset = $0 }

            // One set of system tabs everywhere: a tab bar on iPhone and in narrow windows, a tab
            // bar that opens into a sidebar on iPad.
            tabContent
            // Links and text buttons take the tint: the app colour at a shade that reads as text.
            .tint(accent.readable())


            // Its own view: it follows the finger, and reading the drag location here would re-render
            // the whole shell (tabs, timeline, Inbox) on every touch move.
            DragGhostOverlay(dragCoordinator: dragCoordinator)
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { newFrame in
            dragCoordinator.rootGlobalFrame = newFrame
        }
        .environment(\.appFontStyle, preferences.fontStyle)
        .sheet(item: $editorPresentation, onDismiss: followSavedTask) { presentation in
            TaskSheet(presentation: presentation) { dayKey in
                savedTaskDayKey = dayKey
            }
                .plannerSheetTint()
                // Each sheet sets its own height from its content.
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        .fullScreenCover(isPresented: $focus.isPresented) {
            if let session = focus.session, let task = allTasks.first(where: { $0.id == session.taskID }) {
                FocusTimerView(task: task, session: session) { focus.isPresented = false }
            }
        }
        // Once alerts are allowed, the week's are scheduled at once.
        .onChange(of: NotificationScheduler.shared.authorizationStatus) { _, _ in scheduleSync() }
        // A session whose task is gone (deleted, or Undo took it away) ends with it, and so does
        // one found at launch for a task that is no longer there.
        .onChange(of: allTasks.map(\.id), initial: true) { _, ids in
            if let session = focus.session, !ids.isEmpty, !ids.contains(session.taskID) { focus.end() }
        }
        .sheet(isPresented: $showCatchUpSheet) {
            UnfinishedTasksSheet()
                .plannerSheetTint()
                .presentationDetents([.large])
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showEnergySheet) {
            EnergySheet(date: selectedDate)
                .plannerSheetTint()
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(onSync: { await refreshExternalAndNotifications() })
                .plannerSheetTint()
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showMonthCalendarSheet) {
            MonthCalendarSheet(
                selectedDate: Binding(
                    get: { selectedDate },
                    set: { newDate in
                        let forward = Calendar.current.startOfDay(for: newDate) >= Calendar.current.startOfDay(for: selectedDate)
                        dateTransitionForward = forward
                        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                            selectedDate = newDate
                        }
                    }
                ),
                allTasks: allTasks,
                // "Open Day" goes to the day on Today, from whichever tab the sheet was opened.
                onOpenDay: { selectedTab = .timeline }
            )
            .plannerSheetTint()
            .presentationDetents([.medium, .large])
            .presentationCornerRadius(28)
        }
        .alert(
            "Delete this task?",
            isPresented: Binding(
                get: { pendingSingleDeleteTask != nil },
                set: { if !$0 { pendingSingleDeleteTask = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {
                pendingSingleDeleteTask = nil
            }
            Button("Delete Task", role: .destructive) {
                if let task = pendingSingleDeleteTask {
                    UndoCenter.shared.record("Deleted \(task.title)", before: [task])
                    modelContext.delete(task)
                    try? modelContext.save()
                    AudioHapticEngine.shared.playDeleteFeedback()
                }
                pendingSingleDeleteTask = nil
            }
        }
        .calendarDeleteDialog(task: $pendingCalendarDeleteTask)
        .recurringDeleteDialog(
            isPresented: Binding(
                get: { pendingRecurringDeleteTask != nil },
                set: { if !$0 { pendingRecurringDeleteTask = nil } }
            ),
            task: pendingRecurringDeleteTask,
            on: selectedDate
        ) {
            pendingRecurringDeleteTask = nil
        }
        .task {
            // The app has one icon now (MED-1.2); someone still on one of the old ones goes back to it.
            if UIApplication.shared.alternateIconName != nil {
                try? await UIApplication.shared.setAlternateIconName(nil)
            }
            TaskDeduplicator.removeDuplicates(in: modelContext)
            reconcilePendingWidgetToggles()
            await refreshExternalAndNotifications()
            refreshPastIncompleteCount()
            syncWidgetAndSpotlight()
            BackupExportService.writeDailyBackupIfNeeded(tasks: allTasks, retentionCount: preferences.backupRetentionCount)
            TaskCategorizing.assignMissing(allTasks, in: modelContext)
        }
        // Every change to tasks is saved, so a save is the signal to sync. This replaced hashing
        // every field of every task on each redraw of the shell to spot changes.
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            scheduleSync()
        }
        // Calendar was changed (here, in Calendar, or by another device's sync): read it again,
        // so an edit or deletion reaches the copies while the app is open.
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).debounce(for: .seconds(1), scheduler: RunLoop.main)) { _ in
            guard preferences.importCalendarsEnabled || preferences.importRemindersEnabled else { return }
            Task { await refreshExternalAndNotifications() }
        }
        .onChange(of: PendingIntentActionStore.shared.pendingAction) { _, newAction in
            guard newAction != nil else { return }
            handlePendingDeepLink()
        }
        .onAppear {
            handlePendingDeepLink()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                MoveTips.returns += 1
                reconcilePendingWidgetToggles()
                refreshPastIncompleteCount()
                syncWidgetAndSpotlight()
                // Pick up calendar changes made while away, not only at launch.
                if let lastExternalImport, Date().timeIntervalSince(lastExternalImport) > 5 {
                    Task { await refreshExternalAndNotifications() }
                }
            } else if newPhase == .background {
                // Not on .inactive: that's also Control Center or the app switcher passing over.
                syncTask?.cancel()
                syncWidgetAndSpotlight()
            }
        }
        .background {
            Group {
                Button("Add Task") {
                    AudioHapticEngine.shared.playSelectionTick()
                    selectedTab = .timeline
                    editorPresentation = TaskEditorPresentation(
                        prefilledDayKey: DayKeyFormatter.string(from: selectedDate)
                    )
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Add Task to Inbox") {
                    AudioHapticEngine.shared.playSelectionTick()
                    editorPresentation = TaskEditorPresentation(prefilledInbox: true)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Jump to Today") {
                    AudioHapticEngine.shared.playSelectionTick()
                    let today = Calendar.current.startOfDay(for: Date())
                    dateTransitionForward = today >= selectedDate
                    PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                        selectedTab = .timeline
                        perspective = .daily
                        selectedDate = today
                    }
                }
                .keyboardShortcut("t", modifiers: .command)
            }
            .frame(width: 0, height: 0)
            .opacity(0.001)
            .accessibilityHidden(true)
        }
        .onContinueUserActivity(CSSearchableItemActionType) { userActivity in
            if let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
               let uuid = UUID(uuidString: identifier),
               let match = allTasks.first(where: { $0.id == uuid }) {
                editorPresentation = TaskEditorPresentation(taskID: match.id)
            }
        }
        // A widget row or the small widget: today, with that task open to read (MIN-13.4).
        .onOpenURL { url in
            guard url.scheme == "dayplanner" else { return }
            selectedTab = .timeline
            selectedDate = Calendar.current.startOfDay(for: Date())
            if url.host() == "task",
               let uuid = UUID(uuidString: url.lastPathComponent),
               allTasks.contains(where: { $0.id == uuid }) {
                editorPresentation = TaskEditorPresentation(
                    taskID: uuid,
                    prefilledDayKey: DayKeyFormatter.string(from: Date())
                )
            }
        }
    }

    private var tabContent: some View {
        // Tapping the tab already open goes back to its top, as across iPhone. Today's list sits
        // in the sideways pager, where the system cannot find it, so Today does it itself.
        let selection = Binding<RootTab>(
            get: { selectedTab },
            set: { tab in
                if tab == selectedTab, tab == .timeline, perspective == .daily {
                    dayScrollToTop += 1
                    stripReturn += 1
                }
                selectedTab = tab
            }
        )
        let tabs = TabView(selection: selection) {
            Tab(RootTab.timeline.title, systemImage: RootTab.timeline.iconName, value: RootTab.timeline) {
                // While a timeline task has opened the Inbox from the Now bar, the Inbox is shown
                // over the timeline in this tab, so the drag that began here keeps tracking.
                let showsInbox = dragCoordinator.isInboxRevealedForTimelineDrag && selectedTab == .timeline
                ZStack {
                    NavigationStack {
                        timelineWorkspace
                    }
                    .opacity(showsInbox ? 0 : 1)
                    if showsInbox {
                        InboxView(
                            onCreateInboxTask: {},
                            onEditTask: { _ in },
                            onDragTask: { _, _ in },
                            onDragTaskEnded: {}
                        )
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : PlannerMotion.quick, value: showsInbox)
                .nowBarBelow(on: !hasLiquidGlass && showsNowBar) { nowBar }
            }

            Tab(RootTab.week.title, systemImage: RootTab.week.iconName, value: RootTab.week) {
                NavigationStack {
                    weekWorkspace
                }
                .nowBarBelow(on: !hasLiquidGlass && showsNowBar) { nowBar }
            }

            Tab(RootTab.inbox.title, systemImage: RootTab.inbox.iconName, value: RootTab.inbox) {
                // While a task is dragged out of the Inbox, the timeline is shown over the Inbox inside
                // this tab, so the Inbox row's long-press recognizer stays in the window and keeps tracking.
                ZStack {
                    inboxScreen
                        .opacity(isInboxDragInFlight ? 0 : 1)
                    if isInboxDragInFlight {
                        NavigationStack { timelineWorkspace }
                            .transition(.opacity)
                    }
                }
                .nowBarBelow(on: !hasLiquidGlass && showsNowBar) { nowBar }
            }
        }
        // On iPad the tabs sit at the top and open into a sidebar; on iPhone this is the tab bar.
        .tabViewStyle(.sidebarAdaptable)

        return Group {
            if #available(iOS 26.1, *) {
                // The system's own slot above the tab bar, as Music's mini player uses, there only
                // while it has something to say.
                // Scrolling down shrinks the tab bar to one button and the Now bar moves up beside
                // it, as in Music, so two bars stop covering the list; scrolling up brings both back.
                tabs.tabViewBottomAccessory(isEnabled: showsNowBar) {
                    NowBarPlacementReader { nowBar(compact: $0) }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
            } else if #available(iOS 26.0, *) {
                // iOS 26.0 cannot take the slot away; it stays, empty when there is nothing on.
                tabs.tabViewBottomAccessory {
                    NowBarPlacementReader { nowBar(compact: $0) }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
            } else {
                tabs
            }
        }
        .task {
            // Tasks start and end on the minute; checking twice a minute keeps the bar in step.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                nowTick = Date()
            }
        }
        .background(WindowReader { windowBox.window = $0 })
        // While something is carried, the tabs themselves are the places to rest it on: Inbox opens
        // the Inbox, Today opens Today. Measured when the carry starts and when the screen changes.
        .onChange(of: dragCoordinator.isDragging) { _, dragging in
            measureTabs(dragging)
        }
        .onChange(of: displayedTab) { _, _ in
            measureTabs(dragCoordinator.isDragging)
        }
    }

    private func measureTabs(_ dragging: Bool) {
        guard dragging else {
            dragCoordinator.timelineTabFrame = .zero
            dragCoordinator.inboxTabFrame = .zero
            return
        }
        let frames = TabBarItemLocator.frames(
            titles: RootTab.allCases.map(\.title),
            in: windowBox.window
        )
        dragCoordinator.timelineTabFrame = frames[RootTab.timeline.title] ?? .zero
        dragCoordinator.inboxTabFrame = frames[RootTab.inbox.title] ?? .zero
    }

    /// The bar above the tabs is shown while a task is under way, and after a change (with Undo).
    /// Something carried goes to the other screen by resting on its tab in the tab bar.
    private var showsNowBar: Bool {
        guard !(isInboxSelecting && selectedTab == .inbox) else { return false }
        return UndoCenter.shared.entry != nil
            || focus.session.map { session in allTasks.contains { $0.id == session.taskID } } == true
            || !NowBar.underWay(in: allTasks, at: nowTick).isEmpty
    }

    /// The strip above the tab bar: what is on now, and the +.
    private var nowBar: some View { nowBar(compact: false) }

    private func nowBar(compact: Bool) -> some View {
        NowBar(
            allTasks: allTasks,
            selectedTab: displayedTab,
            dragCoordinator: dragCoordinator,
            onFocus: { task in
                AudioHapticEngine.shared.playSelectionTick()
                focus.open(task)
            },
            onUndo: {
                PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                    UndoCenter.shared.undo(in: modelContext)
                }
                AudioHapticEngine.shared.playSelectionTick()
            },
            compact: compact
        )
    }

    /// The + in the top bar, beside •••, as Calendar has it. A tap opens the add sheet; held and
    /// dragged, it carries a new task onto the circle (to the time it is let go at) or onto the bar
    /// above the tabs (to the Inbox). Carried back onto itself, the new task is put away.
    private var addButton: some View {
        // A plain symbol rather than a Button: a toolbar Button's glass keeps the finger for its own
        // stretch and a drag on it never arrives. The look, size and VoiceOver role stay a button's.
        Image(systemName: "plus")
            .font(.body.weight(.medium))
            .foregroundStyle(TaskColorStyle(token: preferences.defaultColorToken).badgeColor.readable())
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .onTapGesture(perform: createTaskFromPlus)
            .accessibilityElement()
            .accessibilityLabel("Add Task")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { createTaskFromPlus() }
            .highPriorityGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .onChanged { value in
                    fabDragStarted = true
                    if !dragCoordinator.isDragging {
                        DragPlusTip().invalidate(reason: .actionPerformed)
                        dragCoordinator.fabTrashFrame = plusFrame
                        dragCoordinator.beginFABDrag(at: value.location, inboxOnly: displayedTab == .inbox)
                    } else {
                        dragCoordinator.updateDrag(to: value.location, onSwitchDay: switchDayDuringDrag, onOpenInbox: {})
                    }
                }
                .onEnded { _ in
                    if dragCoordinator.isDragging, let result = dragCoordinator.endDrag() {
                        handleDropResult(result)
                    } else {
                        dragCoordinator.cancelDrag()
                    }
                    dragCoordinator.fabTrashFrame = .zero
                    // The button may report its tap just after this; let it see the flag first.
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        fabDragStarted = false
                    }
                }
        )
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { plusFrame = $0 }
        .accessibilityHint("Or drag it onto the circle to start a task at that time.")
    }

    /// The Week tab: seven small circles. Tapping a day zooms it open into its full page.
    private var weekWorkspace: some View {
        // The weeks lie side by side, and a swipe pages to the next as the days do on Today.
        DatePager(position: weekPage, range: -520...520) { offset, isCurrent in
            WeekCirclesView(
                anchorDate: Self.weekDay(atPage: offset, from: selectedDate),
                allTasks: allTasks,
                zoom: weekZoom,
                onOpenOnToday: { day in
                    AudioHapticEngine.shared.playSelectionTick()
                    dateTransitionForward = day >= selectedDate
                    selectedDate = Calendar.current.startOfDay(for: day)
                    selectedTab = .timeline
                },
                onAdd: { day in
                    editorPresentation = TaskEditorPresentation(prefilledDayKey: DayKeyFormatter.string(from: day))
                },
                isCurrent: isCurrent
            )
        }
        .navigationDestination(for: WeekDayRoute.self) { route in
            OpenedDay(day: route.day) { $day in
                // The days beside it are a swipe away, as on Today.
                DatePager(
                    position: Binding(get: { Self.page(of: day) }, set: { day = Self.day(atPage: $0) }),
                    range: -3650...3650,
                    isLocked: dragCoordinator.isDragging
                ) { offset, isCurrent in
                    let pageDay = Self.day(atPage: offset)
                    DayDialDayView(
                        date: pageDay,
                        allTasks: allTasks,
                        dragCoordinator: dragCoordinator,
                        onTapTask: { task in
                            editorPresentation = TaskEditorPresentation(
                                taskID: task.id,
                                prefilledDayKey: DayKeyFormatter.string(from: pageDay)
                            )
                        },
                        onFocusTask: { task in focus.open(task) },
                        onDropComplete: handleDropResult,
                        isCurrent: isCurrent,
                        onAddTask: { addTask(on: pageDay) }
                    )
                }
                .clipShape(SidesOnlyClip())
                .background(PlannerTheme.paperCanvas.ignoresSafeArea())
                .navigationTitle(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlannerTheme.paperCanvas, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add Task", systemImage: "plus") { addTask(on: day) }
                            .tint(TaskColorStyle(token: preferences.defaultColorToken).badgeColor.readable())
                    }
                }
                // Back closes into the row of the day on screen, not the one first opened.
                .navigationTransition(.zoom(sourceID: day, in: weekZoom))
                .onAppear { openedDay = day }
                .onDisappear { openedDay = nil }
                .onChange(of: day) { _, day in
                    openedDay = day
                    // Swiped into another week: the week beneath follows, so Back finds the day.
                    if !Calendar.current.isDate(day, equalTo: selectedDate, toGranularity: .weekOfYear) {
                        selectedDate = day
                    }
                }
            }
        }
        .background(PlannerTheme.paperCanvas.ignoresSafeArea())
        // The system's title, as on Today and Inbox: large, with the week's dates beneath.
        .navigationTitle("Week")
        .plannerSubtitle(weekRangeText)
        // Always in the bar. A large title would have to shrink as the week is scrolled, and the
        // bar cannot see a list inside the sideways pager: told by the list instead, the title
        // growing and shrinking moved the list, which took that for scrolling, and so on.
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(PlannerTheme.paperCanvas, for: .navigationBar)
        .toolbar { weekToolbar }
    }

    /// A new task on a day opened from the week.
    private func addTask(on day: Date) {
        AudioHapticEngine.shared.playSelectionTick()
        editorPresentation = TaskEditorPresentation(prefilledDayKey: DayKeyFormatter.string(from: day))
    }

    @ToolbarContentBuilder
    private var weekToolbar: some ToolbarContent {
        // Back to this week, when another is on screen: the same text action as on Today.
        if !Calendar.current.isDate(selectedDate, equalTo: Date(), toGranularity: .weekOfYear) {
            ToolbarItem(placement: .topBarTrailing) { todayButton }
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        }
        ToolbarItem(placement: .topBarTrailing) { addButton }
        ToolbarItem(placement: .topBarTrailing) { moreMenu }
    }

    /// Goes back to today, on whichever tab it sits.
    private var todayButton: some View {
        Button("Today", action: goToToday)
        .tint(TaskColorStyle(token: preferences.defaultColorToken).badgeColor.readable())
    }

    private func goToToday() {
        AudioHapticEngine.shared.playSelectionTick()
        let today = Calendar.current.startOfDay(for: Date())
        dateTransitionForward = today >= selectedDate
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            selectedDate = today
        }
        // Already on today, only the strip had moved.
        stripReturn += 1
    }

    /// The dates of the week on screen, beneath its title.
    private var weekRangeText: String {
        WeekCirclesView.rangeText(WeekCirclesView.days(of: selectedDate, calendar: .current), calendar: .current)
    }

    /// The ••• menu: the places visited now and then.
    private var moreMenu: some View {
        Menu {
            if pastIncompleteCount > 0 {
                Button {
                    showCatchUpSheet = true
                } label: {
                    Label(
                        pastIncompleteCount == 1 ? "1 Unfinished Task" : "\(pastIncompleteCount) Unfinished Tasks",
                        systemImage: "arrow.uturn.forward.circle"
                    )
                }
            }
            if preferences.energyMonitorEnabled {
                Button {
                    showEnergySheet = true
                } label: {
                    Label("Energy", systemImage: "bolt")
                }
            }
            Button {
                showSettings = true
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .tint(PlannerTheme.inkPrimary)
    }

    /// The tab drawn as selected in the bottom bar: the screen actually showing, which a drag can
    /// switch without changing tabs (see `tabContent`).
    private var displayedTab: RootTab {
        if isInboxDragInFlight { return .timeline }
        if dragCoordinator.isInboxRevealedForTimelineDrag && selectedTab == .timeline { return .inbox }
        return selectedTab
    }

    private var inboxScreen: some View {
        InboxView(
            onCreateInboxTask: {
                editorPresentation = TaskEditorPresentation(prefilledInbox: true)
            },
            onEditTask: { task in
                editorPresentation = TaskEditorPresentation(taskID: task.id)
            },
            onDragTask: handleInboxDrag,
            onDragTaskEnded: endInboxDrag,
            onSelectingChanged: { isInboxSelecting = $0 }
        )
    }

    /// An Inbox drag stays in the Inbox: drop on the Completed box to finish the task, on the trash to
    /// delete it, or rest on the Now bar to open Today (drawn inside the Inbox tab so the
    /// row's drag keeps tracking) and drop it at a time there.
    private func handleInboxDrag(task: PlannerTask, location: CGPoint) {
        if !dragCoordinator.isDragging {
            dragCoordinator.beginTaskDrag(task: task, at: location)
        } else {
            dragCoordinator.updateDrag(
                to: location,
                onSwitchDay: switchDayDuringDrag,
                // Resting on the Inbox tab after the timeline has opened brings the Inbox back,
                // with the task still held.
                onOpenInbox: {
                    PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                        isInboxDragInFlight = false
                    }
                },
                onOpenTimeline: {
                    PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                        perspective = .daily
                        isInboxDragInFlight = true
                    }
                }
            )
        }
    }

    private func endInboxDrag() {
        let revealedTimeline = isInboxDragInFlight
        let result = dragCoordinator.endDrag()
        isInboxDragInFlight = false
        guard let result, result.1 != .none else {
            // Released nowhere useful: the Inbox simply comes back.
            dragCoordinator.cancelDrag()
            return
        }
        handleDropResult(result)
        if revealedTimeline, result.1 != .trash {
            // Scheduled from the timeline: follow the task to Today.
            selectedTab = .timeline
        }
    }

    private func switchDayDuringDrag(_ key: String) {
        guard let d = DayKeyFormatter.date(from: key) else { return }
        dateTransitionForward = d >= selectedDate
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            selectedDate = d
        }
    }

    private var timelineWorkspace: some View {
        let calendar = Calendar.current
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        return VStack(spacing: 0) {

            Group {
                switch perspective {
                case .daily:
                    // The days lie side by side and a swipe anywhere on the day pages to the next,
                    // following the finger as Calendar's days do.
                    DatePager(position: dayPage, range: -3650...3650, isLocked: dragCoordinator.isDragging) { offset, isCurrent in
                        let day = Self.day(atPage: offset)
                        DayDialDayView(
                            date: day,
                            allTasks: allTasks,
                            dragCoordinator: dragCoordinator,
                            onTapTask: { task in
                                // The day it was tapped on, so a repeating task's Move Into acts on that occurrence.
                                editorPresentation = TaskEditorPresentation(
                                    taskID: task.id,
                                    prefilledDayKey: DayKeyFormatter.string(from: day)
                                )
                            },
                            onFocusTask: { task in
                                focus.open(task)
                            },
                            onDropComplete: handleDropResult,
                            isCurrent: isCurrent,
                            onOpenUnfinished: { showCatchUpSheet = true },
                            onOpenInbox: { selectedTab = .inbox },
                            onOpenEnergy: { showEnergySheet = true },
                            onAddTask: {
                                editorPresentation = TaskEditorPresentation(prefilledDayKey: DayKeyFormatter.string(from: day))
                            },
                            onConnectCalendar: connectCalendar,
                            calendarJustConnected: calendarJustConnected,
                            onChromeChange: { chrome in setChrome(chrome) },
                            scrollToTop: dayScrollToTop
                        )
                    }
                    // The pages' own scroll view reaches under the bar too.
                    .withoutTopScrollEdge()
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))

                default:
                    EmptyView()
                }
            }
            // Over the days, not above them: folding it away does not move what is being read.
            .safeAreaInset(edge: .top, spacing: 0) {
                // Away while the day is scrolled down (back for a task being carried, which may be
                // dropped on another day), so the list has the room.
                if perspective == .daily && (!dayFolded || dragCoordinator.isDragging || horizontalSizeClass == .regular) {
                    WeekHeaderStripView(
                        selectedDate: Binding(
                            get: { selectedDate },
                            set: { newDate in
                                let forward = calendar.startOfDay(for: newDate) >= calendar.startOfDay(for: selectedDate)
                                dateTransitionForward = forward
                                PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                                    selectedDate = newDate
                                }
                            }
                        ),
                        allTasks: allTasks,
                        dragCoordinator: dragCoordinator,
                        copiedDaySourceKey: $copiedDayTasksSourceKey,
                        isAway: $stripIsAway,
                        returnToDay: stripReturn,
                        onOpenCatchUp: { showCatchUpSheet = true },
                        onPasteDay: pasteCopiedDay
                    )
                    .background(PlannerTheme.paperCanvas)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        // The neighbouring days and weeks wait just off each side. On iPad the sidebar is glass
        // over the screen's edge, so they are cut at the sides, never at the top or bottom where
        // the list runs on under the bars.
        .clipShape(SidesOnlyClip())
        .background(PlannerTheme.paperCanvas.ignoresSafeArea())
        // The system's title, as on Week and Inbox: which day in words, large, with its date
        // beneath. Its menu chooses another day.
        .navigationTitle(dayTitle)
        .plannerSubtitle(daySubtitle)
        // Always in the bar, as the week's (see weekWorkspace).
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu { dateMenu }
        .toolbarBackground(PlannerTheme.paperCanvas, for: .navigationBar)
        // Always drawn: scrolled back up a little, the list runs on under the bar.
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .alert("Calendar Access Is Off", isPresented: $calendarWasDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turn it on in Settings to see your events here.")
        }
        .toolbar { timelineToolbar(accent: accent) }
        // Away while the day is scrolled down, for the most room; back as it is scrolled up.
        .toolbarVisibility(dayBarHidden ? .hidden : .visible, for: .navigationBar)
        // With the bar away, the list fades out under the clock and battery instead of running
        // beneath them, as in Safari.
        .overlay(alignment: .top) {
            if dayBarHidden {
                GeometryReader { proxy in
                    LinearGradient(
                        stops: [
                            .init(color: PlannerTheme.paperCanvas, location: 0),
                            .init(color: PlannerTheme.paperCanvas, location: 0.65),
                            .init(color: PlannerTheme.paperCanvas.opacity(0), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    // Moved up by hand: a reader that ignores the safe area measures it as nothing.
                    .frame(height: proxy.safeAreaInsets.top + 18)
                    .offset(y: -proxy.safeAreaInsets.top)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }

    @ToolbarContentBuilder
    private func timelineToolbar(accent: Color) -> some ToolbarContent {
        // Trailing: the text action stays apart from the symbol actions (HIG toolbar grouping).
        if !Calendar.current.isDateInToday(selectedDate) || stripIsAway {
            ToolbarItem(placement: .topBarTrailing) { todayButton }
            // Today is a text action: its own capsule, apart from the symbol buttons.
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        }

        // The day's dial, small, while the big one is scrolled out of sight: a tap brings it back.
        if dayFolded, horizontalSizeClass != .regular {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    dayScrollToTop += 1
                } label: {
                    MiniDayDial(date: selectedDate, allTasks: allTasks)
                }
                .accessibilityLabel("Show the Dial")
            }
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        }

        ToolbarItem(placement: .topBarTrailing) { addButton }
        ToolbarItem(placement: .topBarTrailing) { moreMenu }
    }

    /// The week on screen, as weeks from this week. Swiping to another week keeps the weekday.
    private var weekPage: Binding<Int> {
        Binding(
            get: { Self.weekPage(of: selectedDate) },
            set: { offset in
                selectedDate = Self.weekDay(atPage: offset, from: selectedDate)
            }
        )
    }

    private static func weekPage(of date: Date) -> Int {
        let calendar = Calendar.current
        guard let this = calendar.dateInterval(of: .weekOfYear, for: Date())?.start,
              let that = calendar.dateInterval(of: .weekOfYear, for: date)?.start
        else { return 0 }
        return calendar.dateComponents([.weekOfYear], from: this, to: that).weekOfYear ?? 0
    }

    /// The day in the week `offset` weeks from this one that falls on the same weekday as `date`.
    private static func weekDay(atPage offset: Int, from date: Date) -> Date {
        let calendar = Calendar.current
        let moved = offset - weekPage(of: date)
        return calendar.date(byAdding: .weekOfYear, value: moved, to: calendar.startOfDay(for: date)) ?? date
    }

    /// The day on screen, as days from today: the page the day pager shows.
    private var dayPage: Binding<Int> {
        Binding(
            get: { Self.page(of: selectedDate) },
            set: { offset in
                let day = Self.day(atPage: offset)
                dateTransitionForward = day >= selectedDate
                // With the page, not after it: the title, the strip's circle and the counts move
                // in the same motion as the day sliding in.
                PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                    selectedDate = day
                }
            }
        )
    }

    private static func page(of date: Date) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: date)).day ?? 0
    }

    private static func day(atPage offset: Int) -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return calendar.date(byAdding: .day, value: offset, to: today) ?? today
    }

    /// What the day on screen is called: Today, Tomorrow or Yesterday, and otherwise its weekday.
    private var dayTitle: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(selectedDate) { return "Today" }
        if calendar.isDateInTomorrow(selectedDate) { return "Tomorrow" }
        if calendar.isDateInYesterday(selectedDate) { return "Yesterday" }
        return selectedDate.formatted(.dateTime.weekday(.wide))
    }

    /// The date beneath the title. The weekday is left out when the title already is it, and the
    /// year is given only when it is not this year.
    private var daySubtitle: String {
        let calendar = Calendar.current
        let named = calendar.isDateInToday(selectedDate) || calendar.isDateInTomorrow(selectedDate)
            || calendar.isDateInYesterday(selectedDate)
        let thisYear = calendar.isDate(selectedDate, equalTo: Date(), toGranularity: .year)
        var style = Date.FormatStyle.dateTime.day().month(.wide)
        if named { style = style.weekday(.wide) }
        if !thisYear { style = style.year() }
        return selectedDate.formatted(style)
    }

    /// The day's bars follow its list (see ScrollChrome).
    private func setChrome(_ chrome: ScrollChrome) {
        guard selectedTab == .timeline else { return }
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) { dayChrome = chrome }
    }

    /// Today's bar is away while the day is scrolled down on a phone, but never while a task is
    /// carried (its tabs and days are where it may be dropped).
    private var dayBarHidden: Bool {
        dayChrome == .hidden && horizontalSizeClass != .regular && !dragCoordinator.isDragging
    }

    /// The title's menu: another day, chosen on the calendar, or back to today.
    @ViewBuilder
    private var dateMenu: some View {
        Button("Choose a Date", systemImage: "calendar") {
            AudioHapticEngine.shared.playSelectionTick()
            showMonthCalendarSheet = true
        }
        if !Calendar.current.isDateInToday(selectedDate) || stripIsAway {
            Button("Go to Today", systemImage: "arrow.uturn.backward", action: goToToday)
        }
    }

    /// "Moved to 08:00 · Undo" after a drop or delete, above the bar.
    @ViewBuilder
    private var undoToastView: some View {
        if let entry = UndoCenter.shared.entry, !dragCoordinator.isDragging {
            UndoToast(
                entry: entry,
                onUndo: {
                    PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                        UndoCenter.shared.undo(in: modelContext)
                    }
                    AudioHapticEngine.shared.playSelectionTick()
                },
                onExpire: {
                    PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                        UndoCenter.shared.dismiss(entry.id)
                    }
                }
            )
            .padding(.bottom, 10)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var hasLiquidGlass: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// After the editor closes, show the day a task was just saved to if it's not the one on screen,
    /// so "gym tomorrow" doesn't seem to vanish. Inbox saves stay put: no tab jump.
    private func followSavedTask() {
        defer { savedTaskDayKey = nil }
        guard selectedTab == .timeline,
              let key = savedTaskDayKey,
              key != DayKeyFormatter.string(from: selectedDate),
              let day = DayKeyFormatter.date(from: key) else { return }
        let target = Calendar.current.startOfDay(for: day)
        dateTransitionForward = target >= selectedDate
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            selectedDate = target
        }
    }


    /// Calendar, from the invitation on an empty day: the same switch as in Settings.
    private func connectCalendar() {
        Task {
            // A rehearsal never asks: the answer would stick to the real app.
            let allowed = EventKitImporter.readsCalendar ? await EventKitImporter.shared.requestCalendarAccess() : true
            preferences.importCalendarsEnabled = allowed
            if allowed {
                await refreshExternalAndNotifications()
                calendarJustConnected = true
                AccessibilityNotification.Announcement("Calendar is on.").post()
            } else {
                calendarWasDenied = true
            }
        }
    }

    private func createTaskFromPlus() {
        guard !fabDragStarted, !dragCoordinator.isDragging else { return }
        AudioHapticEngine.shared.playSelectionTick()
        if selectedTab == .inbox {
            editorPresentation = TaskEditorPresentation(prefilledInbox: true)
        } else {
            // On Week no day is marked as chosen, so this week's + means today, whichever day was
            // last looked at on Today.
            let isThisWeek = Calendar.current.isDate(selectedDate, equalTo: Date(), toGranularity: .weekOfYear)
            let day = selectedTab == .week && isThisWeek ? Date() : selectedDate
            editorPresentation = TaskEditorPresentation(prefilledDayKey: DayKeyFormatter.string(from: day))
        }
    }

    private func handleDropResult(_ result: (ActiveDragPayload, DragDropTarget)) {
        let (payload, target) = result
        // The day on screen: one opened from the week, or the one Today shows.
        let targetDayKey = DayKeyFormatter.string(from: openedDay ?? selectedDate)

        switch payload {
        case .creatingFromFAB:
            switch target {
            case .timeline(let minute):
                selectedTab = .timeline
                perspective = .daily
                editorPresentation = TaskEditorPresentation(
                    prefilledDayKey: targetDayKey,
                    prefilledStartMinute: minute
                )
            case .allDay:
                selectedTab = .timeline
                perspective = .daily
                editorPresentation = TaskEditorPresentation(
                    prefilledDayKey: targetDayKey,
                    prefilledAllDay: true
                )
            case .inbox:
                // The add sheet opens set to Inbox, over the screen already open.
                editorPresentation = TaskEditorPresentation(prefilledInbox: true)
            default:
                break
            }

        case .movingTask(let taskID, _, _, _, _, _, _):
            guard let task = allTasks.first(where: { $0.id == taskID }) else { return }
            switch target {
            case .trash:
                // Hovering the trash already warned; the delete feedback comes from the confirmation.
                if task.isCalendarCopy {
                    pendingCalendarDeleteTask = task
                } else if task.isExternal {
                    UndoCenter.shared.record("Deleted \(task.title)", before: [task])
                    task.isHiddenLocally = true
                    try? modelContext.save()
                    AudioHapticEngine.shared.playDeleteFeedback()
                } else if task.recurrence != .none {
                    pendingRecurringDeleteTask = task
                } else {
                    pendingSingleDeleteTask = task
                }

            case .timeline(let minute):
                // The drop is allowed outside the waking day; the bar says so, with Undo beside it.
                let window = dragCoordinator.dayWindow
                let outside = task.isBookendAnchor ? nil : SpatialDragCoordinator.outsideDay(
                    startMinute: minute,
                    durationMinutes: task.durationMinutes,
                    wakeMinute: window.wake,
                    sleepMinute: window.sleep
                )
                let note = outside == .wake ? ", before Wake Up" : (outside == .sleep ? ", after bedtime" : "")
                // Dropped on the day on screen. A repeating task (an all-day chip) changes on this
                // day only; an Inbox task takes this day.
                TaskQuickActions.change(
                    task,
                    on: targetDayKey,
                    message: "Moved to \(DayKeyFormatter.formatTime(minuteOfDay: minute))\(note)",
                    in: modelContext
                ) {
                    $0.dayKey = targetDayKey
                    $0.isAllDay = false
                    $0.startMinuteOfDay = minute
                }

            case .allDay:
                TaskQuickActions.change(task, on: targetDayKey, message: "Moved to all-day", in: modelContext) {
                    $0.dayKey = targetDayKey
                    $0.isAllDay = true
                    $0.startMinuteOfDay = nil
                }

            case .inbox:
                // A repeating chip goes to the Inbox for this day only.
                TaskQuickActions.moveToInbox(task, from: targetDayKey, in: modelContext)
                // Dropped on the Inbox opened from the tab bar: follow the task there.
                selectedTab = .inbox

            case .dayChip(let dayKey):
                let dayName = DayKeyFormatter.date(from: dayKey)?.formatted(.dateTime.weekday(.wide)) ?? dayKey
                // A repeating chip moves from the day on screen only.
                TaskQuickActions.change(task, on: targetDayKey, message: "Moved to \(dayName)", in: modelContext) {
                    $0.dayKey = dayKey
                    // An unscheduled (Inbox) task has no time yet; make it an all-day item so it stays visible.
                    if $0.startMinuteOfDay == nil && !$0.isAllDay { $0.isAllDay = true }
                }
                if let d = DayKeyFormatter.date(from: dayKey) {
                    selectedDate = d
                }

            case .completeInboxTask:
                PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                    task.isCompleted = true
                    try? modelContext.save()
                }
                AudioHapticEngine.shared.playCompletionFeedback()

            case .none:
                break
            }
        }
    }

    private func pasteCopiedDay(into targetDate: Date, includeRecurring: Bool) {
        guard let sourceKey = copiedDayTasksSourceKey,
              let sourceDate = DayKeyFormatter.date(from: sourceKey) else { return }
        let targetKey = DayKeyFormatter.string(from: targetDate)
        let matching = allTasks.filter { task in
            guard !task.isBookendAnchor, task.occurs(on: sourceDate) else { return false }
            if task.recurrence != .none && !includeRecurring { return false }
            return true
        }
        TaskQuickActions.paste(matching, from: sourceKey, onto: targetKey, in: modelContext)
        AudioHapticEngine.shared.playCompletionFeedback()
    }

    private func refreshExternalAndNotifications() async {
        lastExternalImport = Date()
        await EventKitImporter.shared.importUpcomingItems(
            into: modelContext,
            importCalendars: preferences.importCalendarsEnabled,
            importReminders: preferences.importRemindersEnabled
        )
        await NotificationScheduler.shared.syncNotifications(
            for: allTasks,
            morningPlanningEnabled: preferences.morningPlanningEnabled,
            overdueNudgeEnabled: preferences.overdueNudgeEnabled
        )
    }

    private func syncWidgetAndSpotlight() {
        WidgetSnapshotStore.save(DaySnapshot.make(from: allTasks, dailyEnergyLimit: preferences.dailyEnergyLimit))
        // Siri's "Mark Laundry as done" listens for today's task names.
        PlannerShortcuts.updateAppShortcutParameters()
        Task {
            await SpotlightIndexer.reindex(tasks: allTasks)
        }
    }

    private func reconcilePendingWidgetToggles() {
        let toggles = WidgetSnapshotStore.consumePendingToggles()
        guard !toggles.isEmpty else { return }

        var didMutate = false
        for toggle in toggles {
            guard let task = allTasks.first(where: { $0.id == toggle.taskID }) else { continue }
            if task.recurrence == .none || task.isInbox || task.isAllDay {
                task.isCompleted = toggle.isCompleted
            } else {
                if toggle.isCompleted {
                    if !task.completedDayKeys.contains(toggle.dayKey) {
                        task.completedDayKeys.append(toggle.dayKey)
                    }
                } else {
                    task.completedDayKeys.removeAll { $0 == toggle.dayKey }
                }
            }
            didMutate = true
        }
        if didMutate {
            try? modelContext.save()
        }
    }

    private func handlePendingDeepLink() {
        guard let action = PendingIntentActionStore.shared.consume() else { return }
        switch action {
        case .createTimelineTask:
            selectedTab = .timeline
            perspective = .daily
            editorPresentation = TaskEditorPresentation(
                prefilledDayKey: DayKeyFormatter.string(from: selectedDate)
            )
        case .createInboxTask:
            selectedTab = .inbox
            editorPresentation = TaskEditorPresentation(prefilledInbox: true)
        case .openTask(let id):
            editorPresentation = TaskEditorPresentation(taskID: id)
        case .focusCurrentTask:
            let todayBlocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: Date())
            let currentMinute = DayKeyFormatter.minuteOfDay(from: Date())
            let pick = todayBlocks.first(where: { !$0.isCompleted && !$0.isBookendAnchor && $0.endMinute >= currentMinute })
                ?? todayBlocks.first(where: { !$0.isCompleted && !$0.isBookendAnchor })
            if let pick, let task = allTasks.first(where: { $0.id == pick.taskID }) {
                focus.open(task)
            }
        }
    }
}

private extension View {
    /// Before iOS 26 there is no slot above the tab bar, so the Now bar sits at the foot of each
    /// tab's content, on the bar material, just above the tab bar.
    @ViewBuilder
    func nowBarBelow<Bar: View>(on: Bool, @ViewBuilder _ bar: () -> Bar) -> some View {
        if on {
            safeAreaInset(edge: .bottom, spacing: 0) {
                bar()
                    .frame(minHeight: 52)
                    .background(.bar, in: .capsule)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        } else {
            self
        }
    }
}

/// Holds the window without making the view redraw when it is set.
final class WindowBox {
    weak var window: UIWindow?
}

/// A day opened from the week, which keeps the day it has been swiped to.
private struct OpenedDay<Content: View>: View {
    @State private var day: Date
    private let content: (Binding<Date>) -> Content

    init(day: Date, @ViewBuilder content: @escaping (Binding<Date>) -> Content) {
        _day = State(initialValue: day)
        self.content = content
    }

    var body: some View { content($day) }
}

/// A clip that cuts only at the left and right edges, leaving whatever runs above or below free.
private struct SidesOnlyClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -10_000))
    }
}
