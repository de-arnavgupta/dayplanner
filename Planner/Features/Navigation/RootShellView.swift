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
    @Namespace private var chromeNamespace
    /// The Week's circles zoom open into their day.
    @Namespace private var weekZoom
    /// The day a task was just saved to, so the timeline can move there once the editor closes.
    @State private var savedTaskDayKey: String?
    @State private var syncTask: Task<Void, Never>?
    @State private var pastIncompleteCount = 0
    /// When calendars and reminders were last imported, so returning to the app re-imports at most
    /// every ten minutes.
    @State private var lastExternalImport: Date?

    private var preferences: AppPreferences { .shared }
    private var plusFABTip: DragPlusFABTip { DragPlusFABTip() }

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

            Group {
                if horizontalSizeClass == .regular {
                    regularSplitContent
                } else {
                    compactContent
                }
            }
            // Links and text buttons take the tint: the app colour at a shade that reads as text.
            .tint(accent.readable())

            floatingChromeOverlay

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

    private var compactContent: some View {
        let tabs = TabView(selection: $selectedTab) {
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

        return Group {
            if #available(iOS 26.1, *) {
                // The system's own slot above the tab bar, as Music's mini player uses, there only
                // while it has something to say.
                tabs.tabViewBottomAccessory(isEnabled: showsNowBar) { nowBar }
            } else if #available(iOS 26.0, *) {
                // iOS 26.0 cannot take the slot away; it stays, empty when there is nothing on.
                tabs.tabViewBottomAccessory { nowBar }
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
    private var nowBar: some View {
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
            }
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
        DatePager(position: weekPage, range: -520...520) { offset, _ in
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
                }
            )
        }
        .navigationDestination(for: WeekDayRoute.self) { route in
            DayDialDayView(
                date: route.day,
                allTasks: allTasks,
                dragCoordinator: dragCoordinator,
                onTapTask: { task in
                    editorPresentation = TaskEditorPresentation(
                        taskID: task.id,
                        prefilledDayKey: DayKeyFormatter.string(from: route.day)
                    )
                },
                onFocusTask: { task in focus.open(task) },
                onDropComplete: handleDropResult
            )
            .background(PlannerTheme.paperCanvas.ignoresSafeArea())
            .navigationTitle(route.day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
            .navigationBarTitleDisplayMode(.inline)
            .navigationTransition(.zoom(sourceID: route.day, in: weekZoom))
        }
        .background(PlannerTheme.paperCanvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(PlannerTheme.paperCanvas, for: .navigationBar)
        .toolbar { weekToolbar }
    }

    @ToolbarContentBuilder
    private var weekToolbar: some ToolbarContent {
        // A title, so it sits on the bar with no glass capsule of its own.
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { weekTitle }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { weekTitle }
        }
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
        Button("Today") {
            AudioHapticEngine.shared.playSelectionTick()
            let today = Calendar.current.startOfDay(for: Date())
            dateTransitionForward = today >= selectedDate
            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                selectedDate = today
            }
        }
        .tint(TaskColorStyle(token: preferences.defaultColorToken).badgeColor.readable())
    }

    /// "Week", with its dates beneath: the same two lines as Today's title, so the bar keeps its shape.
    private var weekTitle: some View {
        let days = WeekCirclesView.days(of: selectedDate, calendar: .current)
        let range = (days.first ?? selectedDate)..<(days.last ?? selectedDate)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Week")
                .font(.title3.weight(.bold))
                .foregroundStyle(PlannerTheme.inkPrimary)
            Text(range.formatted(.interval.day().month(.wide)))
                .font(.caption)
                .foregroundStyle(PlannerTheme.inkSecondary)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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
    /// switch without changing tabs (see `compactContent`).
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

    private var regularSplitContent: some View {
        NavigationSplitView {
            inboxScreen
                .navigationTitle("Inbox")
        } detail: {
            NavigationStack {
                timelineWorkspace
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                showSettings = true
                            } label: {
                                Label("Settings", systemImage: "gearshape")
                            }
                        }
                    }
            }
        }
    }

    private var timelineWorkspace: some View {
        let calendar = Calendar.current
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        return VStack(spacing: 0) {

            if perspective == .daily {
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
                    onOpenCatchUp: { showCatchUpSheet = true },
                    onPasteDay: pasteCopiedDay
                )
            }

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
                            }
                        )
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))

                default:
                    EmptyView()
                }
            }
        }
        .background(PlannerTheme.paperCanvas.ignoresSafeArea())
        // A real navigation bar: the system supplies Liquid Glass, 44pt targets and the
        // scroll-edge effect instead of the old hand-built header row.
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(PlannerTheme.paperCanvas, for: .navigationBar)
        .toolbar { timelineToolbar(accent: accent) }
    }

    @ToolbarContentBuilder
    private func timelineToolbar(accent: Color) -> some ToolbarContent {
        // Leading: the date title (opens the calendar). It is a title, so it shouldn't sit in a glass capsule.
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { dateTitleButton(accent: accent) }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { dateTitleButton(accent: accent) }
        }

        // Trailing: the text action stays apart from the symbol actions (HIG toolbar grouping).
        if !Calendar.current.isDateInToday(selectedDate) {
            ToolbarItem(placement: .topBarTrailing) { todayButton }
            // Today is a text action: its own capsule, apart from the symbol buttons.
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

    private func dateTitleButton(accent: Color) -> some View {
        Button {
            AudioHapticEngine.shared.playSelectionTick()
            showMonthCalendarSheet = true
        } label: {
            HStack(spacing: 6) {
                // The day view says which day in words, with its date beneath. Week and month
                // say the month, with the year beside it in the quieter ink.
                if perspective == .daily {
                    // The title is swapped as the system swaps a changing title: the old one
                    // blurs away as the new one sharpens in. With Reduce Motion, it fades.
                    ZStack(alignment: .leading) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(dayTitle)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(PlannerTheme.inkPrimary)
                            Text(daySubtitle)
                                .font(.caption)
                                .foregroundStyle(PlannerTheme.inkSecondary)
                        }
                        .id(DayKeyFormatter.string(from: selectedDate))
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
                    }
                    .lineLimit(1)
                    // A toolbar title gets only the leftover width and would truncate to "…".
                    .fixedSize()
                } else {
                    Text("\(Text(selectedDate.formatted(.dateTime.month(.wide))).foregroundStyle(PlannerTheme.inkPrimary)) \(Text(selectedDate.formatted(.dateTime.year())).foregroundStyle(PlannerTheme.inkSecondary))")
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                        .fixedSize()
                }

                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PlannerTheme.inkSecondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose date, currently \(selectedDate.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))")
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

    private var floatingChromeOverlay: some View {
        Group {
            if horizontalSizeClass == .regular {
                VStack {
                    Spacer()
                    undoToastView
                    HStack {
                        Spacer(minLength: 0)
                        floatingActionFAB
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
            }
            // On iPhone the undo line and the + live in the Now bar.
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

    private var floatingActionFAB: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let isTrash = dragCoordinator.isDraggingExistingTask
        let hoveringTrash = dragCoordinator.isHoveringTrash

        let fabColor = isTrash ? PlannerTheme.destructiveRed : accent
        // Only iPad shows this +; on iPhone it is in the Now bar.
        let fabSize: CGFloat = 56
        // Hovering the trash grows it by scale only, never by frame, so the bar beside it stays put.
        let fabMotion: Animation? = reduceMotion ? nil : PlannerMotion.bouncy
        return Button(action: createTaskFromPlus) {
            if #available(iOS 26.0, *) {
                Image(systemName: isTrash ? "trash.fill" : "plus")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: fabSize, height: fabSize)
                    // Interactive glass gives the press response.
                    .glassEffect(.regular.tint(fabColor).interactive(), in: .circle)
                    .scaleEffect(hoveringTrash ? 1.14 : 1.0)
                    // Inside the bar's glass container, coming and going melts into the tab capsule.
                    .glassEffectID("fab", in: chromeNamespace)
            } else {
                ZStack {
                    Circle()
                        .fill(isTrash ? (hoveringTrash ? PlannerTheme.destructiveRed : PlannerTheme.destructiveRed.opacity(0.85)) : accent)
                        .frame(width: fabSize, height: fabSize)
                        .shadow(
                            color: fabColor.opacity(0.32),
                            radius: hoveringTrash ? 16 : 10,
                            y: 4
                        )

                    Image(systemName: isTrash ? "trash.fill" : "plus")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                }
                .scaleEffect(hoveringTrash ? 1.14 : 1.0)
            }
        }
        .buttonStyle(.pressScale(0.92))
        .animation(fabMotion, value: isTrash)
        .animation(fabMotion, value: hoveringTrash)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { newFrame in
            dragCoordinator.fabTrashFrame = newFrame
        }
        .onDisappear {
            // No + on screen, so no trash to drop on.
            dragCoordinator.fabTrashFrame = .zero
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .onChanged { drag in
                    fabDragStarted = true
                    if !dragCoordinator.isDragging {
                        plusFABTip.invalidate(reason: .actionPerformed)
                        dragCoordinator.beginFABDrag(at: drag.location, inboxOnly: selectedTab == .inbox)
                    } else {
                        dragCoordinator.updateDrag(
                            to: drag.location,
                            onSwitchDay: switchDayDuringDrag,
                            onOpenInbox: {}
                        )
                    }
                }
                .onEnded { _ in
                    if dragCoordinator.isDragging, let result = dragCoordinator.endDrag() {
                        handleDropResult(result)
                    } else {
                        dragCoordinator.cancelDrag()
                    }
                    // The button may report its tap just after this; let it see the flag first.
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        fabDragStarted = false
                    }
                }
        )
        .accessibilityLabel("Add task")
        .accessibilityHint("Or hold and drag it onto the day.")
    }


    private func createTaskFromPlus() {
        guard !fabDragStarted, !dragCoordinator.isDragging else { return }
        plusFABTip.invalidate(reason: .actionPerformed)
        AudioHapticEngine.shared.playSelectionTick()
        if selectedTab == .inbox {
            editorPresentation = TaskEditorPresentation(prefilledInbox: true)
        } else {
            editorPresentation = TaskEditorPresentation(
                prefilledDayKey: DayKeyFormatter.string(from: selectedDate)
            )
        }
    }

    private func handleDropResult(_ result: (ActiveDragPayload, DragDropTarget)) {
        let (payload, target) = result
        let targetDayKey = DayKeyFormatter.string(from: selectedDate)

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
        for item in matching {
            let copy = PlannerTask(
                title: item.title,
                notes: item.notes,
                iconName: item.iconName,
                category: item.category,
                dayKey: targetKey,
                startMinuteOfDay: item.startMinuteOfDay,
                durationMinutes: item.durationMinutes,
                isAllDay: item.isAllDay,
                recurrence: .none,
                energyImpact: item.energyImpact,
                alertOffsets: item.alertOffsets,
                alertAtEnd: item.alertAtEnd
            )
            for sub in item.sortedSubtasks {
                copy.subtasks.append(
                    TaskSubtask(
                        title: sub.title,
                        isCompleted: false,
                        sortOrder: sub.sortOrder,
                        startMinuteOfDay: sub.startMinuteOfDay
                    )
                )
            }
            modelContext.insert(copy)
        }
        try? modelContext.save()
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
