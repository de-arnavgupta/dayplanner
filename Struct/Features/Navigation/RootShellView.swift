import CoreSpotlight
import SwiftData
import SwiftUI
import TipKit

enum RootTab: String, CaseIterable, Identifiable {
    case inbox
    case timeline
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .timeline: "Timeline"
        case .settings: "Settings"
        }
    }

    var iconName: String {
        switch self {
        case .inbox: "tray.fill"
        case .timeline: "calendar.day.timeline.left"
        case .settings: "gearshape.fill"
        }
    }
}

struct TaskEditorPresentation: Identifiable, Equatable {
    let id = UUID()
    var taskID: UUID?
    var prefilledDayKey: String?
    var prefilledStartMinute: Int?
    var prefilledDuration: Int = 15
    var prefilledAllDay: Bool = false
    var prefilledInbox: Bool = false
}

struct RootShellView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    @Query(sort: \PlannerTask.createdAt) private var allTasks: [PlannerTask]

    @State private var selectedTab: RootTab = .timeline
    @State private var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    @State private var dateTransitionForward: Bool = true
    @State private var perspective: TimelinePerspective = .daily
    @State private var dragCoordinator = SpatialDragCoordinator()
    @State private var editorPresentation: TaskEditorPresentation?
    @State private var focusedTaskID: UUID?
    @State private var showReplanSheet = false
    @State private var showEnergySheet = false
    @State private var copiedDayTasksSourceKey: String?
    @State private var pendingRecurringDeleteTask: PlannerTask?
    @State private var pendingSingleDeleteTask: PlannerTask?
    @State private var showMonthCalendarSheet = false
    /// Bottom safe-area inset inside a tab (includes the system tab bar) and at the root (home indicator only).
    /// The floating + row sits just above the tab bar using the difference.
    @State private var rootBottomInset: CGFloat = 0
    @State private var isPressingFAB = false
    @State private var isInboxDragInFlight = false
    @Namespace private var chromeNamespace
    @State private var isKeyboardVisible = false
    /// The day a task was just saved to, so the timeline can move there once the editor closes.
    @State private var savedTaskDayKey: String?

    private var preferences: AppPreferences { .shared }
    private var plusFABTip: DragPlusFABTip { DragPlusFABTip() }

    private var taskSyncSignature: Int {
        var hasher = Hasher()
        hasher.combine(allTasks.count)
        for task in allTasks {
            hasher.combine(task.id)
            hasher.combine(task.title)
            hasher.combine(task.dayKey)
            hasher.combine(task.startMinuteOfDay)
            hasher.combine(task.durationMinutes)
            hasher.combine(task.isCompleted)
            hasher.combine(task.completedDayKeys)
            hasher.combine(task.isAllDay)
            hasher.combine(task.isHiddenLocally)
        }
        return hasher.finalize()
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
            .tint(accent)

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
            TaskEditorSheet(presentation: presentation) { dayKey in
                savedTaskDayKey = dayKey
            }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        .fullScreenCover(isPresented: Binding(
            get: { focusedTaskID != nil },
            set: { if !$0 { focusedTaskID = nil } }
        )) {
            if let taskID = focusedTaskID, let task = allTasks.first(where: { $0.id == taskID }) {
                FocusTimerView(task: task, dayKey: DayKeyFormatter.string(from: selectedDate))
            }
        }
        .sheet(isPresented: $showReplanSheet) {
            ReplanSheetView(selectedTargetDate: selectedDate)
                .presentationDetents([.large])
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showEnergySheet) {
            EnergyMonitorSheet(date: selectedDate)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showMonthCalendarSheet) {
            MonthCalendarSheet(
                selectedDate: Binding(
                    get: { selectedDate },
                    set: { newDate in
                        let forward = Calendar.current.startOfDay(for: newDate) >= Calendar.current.startOfDay(for: selectedDate)
                        dateTransitionForward = forward
                        StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                            selectedDate = newDate
                        }
                    }
                ),
                perspective: $perspective,
                allTasks: allTasks
            )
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
                    modelContext.delete(task)
                    try? modelContext.save()
                    AudioHapticEngine.shared.playCompletionFeedback()
                }
                pendingSingleDeleteTask = nil
            }
        }
        .confirmationDialog(
            "Delete Recurring Task",
            isPresented: Binding(
                get: { pendingRecurringDeleteTask != nil },
                set: { if !$0 { pendingRecurringDeleteTask = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let task = pendingRecurringDeleteTask {
                Button("Delete This Occurrence Only", role: .destructive) {
                    let key = DayKeyFormatter.string(from: selectedDate)
                    if !task.excludedDayKeys.contains(key) {
                        task.excludedDayKeys.append(key)
                    }
                    try? modelContext.save()
                    pendingRecurringDeleteTask = nil
                }
                Button("Delete All Future Occurrences", role: .destructive) {
                    if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: selectedDate) {
                        task.recurrenceEndDayKey = DayKeyFormatter.string(from: yesterday)
                    }
                    try? modelContext.save()
                    pendingRecurringDeleteTask = nil
                }
                Button("Delete Entire Series", role: .destructive) {
                    modelContext.delete(task)
                    try? modelContext.save()
                    pendingRecurringDeleteTask = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingRecurringDeleteTask = nil
                }
            }
        }
        .task {
            TaskDeduplicator.removeDuplicates(in: modelContext)
            reconcilePendingWidgetToggles()
            await refreshExternalAndNotifications()
            syncWidgetAndSpotlight()
            BackupExportService.writeDailyBackupIfNeeded(tasks: allTasks, retentionCount: preferences.backupRetentionCount)
        }
        .onChange(of: taskSyncSignature) { _, _ in
            syncWidgetAndSpotlight()
            Task {
                await NotificationScheduler.shared.syncNotifications(
                    for: allTasks,
                    morningPlanningEnabled: preferences.morningPlanningEnabled,
                    overdueNudgeEnabled: preferences.overdueNudgeEnabled
                )
            }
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
                syncWidgetAndSpotlight()
            } else if newPhase == .inactive || newPhase == .background {
                syncWidgetAndSpotlight()
            }
        }
        .background {
            Group {
                Button("New Timeline Task") {
                    AudioHapticEngine.shared.playSelectionTick()
                    selectedTab = .timeline
                    editorPresentation = TaskEditorPresentation(
                        prefilledDayKey: DayKeyFormatter.string(from: selectedDate),
                        prefilledStartMinute: TimelineLayoutEngine.nextStartMinute(after: Date())
                    )
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Inbox Task") {
                    AudioHapticEngine.shared.playSelectionTick()
                    editorPresentation = TaskEditorPresentation(prefilledInbox: true)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Jump to Today") {
                    AudioHapticEngine.shared.playSelectionTick()
                    let today = Calendar.current.startOfDay(for: Date())
                    dateTransitionForward = today >= selectedDate
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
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
    }

    /// Room kept under scrolling content on iPhone for the bottom bar (tabs and +), over the safe area.
    static let tabBarClearance: CGFloat = 58

    private var compactContent: some View {
        TabView(selection: $selectedTab) {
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
                .compactTabContent()
            }

            Tab(RootTab.timeline.title, systemImage: RootTab.timeline.iconName, value: RootTab.timeline) {
                // The reverse: while a timeline task (or the +) has opened the Inbox from the tab bar,
                // the Inbox is shown over the timeline in this tab, so the row's drag keeps tracking.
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
                .animation(reduceMotion ? nil : StructMotion.snappy, value: showsInbox)
                .compactTabContent()
            }

            Tab(RootTab.settings.title, systemImage: RootTab.settings.iconName, value: RootTab.settings) {
                SettingsView(onSyncTriggered: {
                    Task { await refreshExternalAndNotifications() }
                })
                .compactTabContent()
            }
        }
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
            dragCoordinator: dragCoordinator
        )
    }

    /// An Inbox drag stays in the Inbox: drop on the Completed box to finish the task, on the trash to
    /// delete it, or rest on the Timeline tab to open the timeline (drawn inside the Inbox tab so the
    /// row's drag keeps tracking) and drop it at a time there.
    private func handleInboxDrag(task: PlannerTask, location: CGPoint) {
        if !dragCoordinator.isDragging {
            dragCoordinator.beginTaskDrag(task: task, at: location)
        } else {
            dragCoordinator.updateDrag(
                to: location,
                onSwitchDay: switchDayDuringDrag,
                onOpenInbox: {},
                onOpenTimeline: {
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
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
            // Scheduled from the timeline: follow the task to the Timeline tab.
            selectedTab = .timeline
        }
    }

    private func switchDayDuringDrag(_ key: String) {
        guard let d = DayKeyFormatter.date(from: key) else { return }
        dateTransitionForward = d >= selectedDate
        StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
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
                                selectedTab = .settings
                            } label: {
                                Image(systemName: "gearshape")
                            }
                            .sheet(isPresented: Binding(
                                get: { selectedTab == .settings },
                                set: { if !$0 { selectedTab = .timeline } }
                            )) {
                                SettingsView(onSyncTriggered: {
                                    Task { await refreshExternalAndNotifications() }
                                })
                            }
                        }
                    }
            }
        }
    }

    private var timelineWorkspace: some View {
        let calendar = Calendar.current
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let dayBlocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: selectedDate, calendar: calendar)
        let energySummary = TimelineLayoutEngine.computeEnergySummary(
            forTimedBlocks: dayBlocks,
            dailyLimit: preferences.dailyEnergyLimit
        )
        let pastIncompleteCount = TimelineLayoutEngine.pastIncompleteTasks(from: allTasks).count

        return VStack(spacing: 0) {

            if perspective == .daily {
                WeekHeaderStripView(
                    selectedDate: Binding(
                        get: { selectedDate },
                        set: { newDate in
                            let forward = calendar.startOfDay(for: newDate) >= calendar.startOfDay(for: selectedDate)
                            dateTransitionForward = forward
                            StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                selectedDate = newDate
                            }
                        }
                    ),
                    allTasks: allTasks,
                    dragCoordinator: dragCoordinator,
                    copiedDaySourceKey: $copiedDayTasksSourceKey,
                    onOpenReplan: { showReplanSheet = true },
                    onPasteDay: pasteCopiedDay
                )
            }

            Group {
                switch perspective {
                case .daily:
                    TimelineDayView(
                        date: selectedDate,
                        allTasks: allTasks,
                        dragCoordinator: dragCoordinator,
                        onTapTask: { task in
                            editorPresentation = TaskEditorPresentation(taskID: task.id)
                        },
                        onFocusTask: { task in
                            focusedTaskID = task.id
                        },
                        onTapGap: { gap in
                            editorPresentation = TaskEditorPresentation(
                                prefilledDayKey: DayKeyFormatter.string(from: selectedDate),
                                prefilledStartMinute: gap.startMinute,
                                prefilledDuration: min(120, gap.durationMinutes)
                            )
                        },
                        onDropComplete: handleDropResult,
                        onPullToWeek: {
                            StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                                perspective = .weekly
                            }
                        }
                    )
                    .id(DayKeyFormatter.string(from: selectedDate))
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: dateTransitionForward ? .trailing : .leading)
                                    .combined(with: .opacity),
                                removal: .move(edge: dateTransitionForward ? .leading : .trailing)
                                    .combined(with: .opacity)
                            )
                    )

                case .weekly:
                    WeeklyPerspectiveView(
                        anchorDate: selectedDate,
                        allTasks: allTasks,
                        onSelectDay: { day in
                            AudioHapticEngine.shared.playSelectionTick()
                            StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                selectedDate = day
                                perspective = .daily
                            }
                        }
                    )

                case .monthly:
                    MonthlyPerspectiveView(
                        anchorDate: selectedDate,
                        allTasks: allTasks,
                        onSelectDay: { day in
                            AudioHapticEngine.shared.playSelectionTick()
                            StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                selectedDate = day
                                perspective = .daily
                            }
                        }
                    )
                }
            }
        }
        .background(StructTheme.paperCanvas.ignoresSafeArea())
        // A real navigation bar: the system supplies Liquid Glass, 44pt targets and the
        // scroll-edge effect instead of the old hand-built header row.
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(StructTheme.paperCanvas, for: .navigationBar)
        .toolbar { timelineToolbar(accent: accent, energySummary: energySummary, pastIncompleteCount: pastIncompleteCount) }
    }

    @ToolbarContentBuilder
    private func timelineToolbar(accent: Color, energySummary: EnergySummary, pastIncompleteCount: Int) -> some ToolbarContent {
        // Leading: the date title (opens the calendar). It is a title, so it shouldn't sit in a glass capsule.
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { dateTitleButton(accent: accent) }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { dateTitleButton(accent: accent) }
        }

        // Trailing: the text action stays apart from the symbol actions (HIG toolbar grouping).
        if !Calendar.current.isDateInToday(selectedDate) {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Today") {
                    AudioHapticEngine.shared.playSelectionTick()
                    let today = Calendar.current.startOfDay(for: Date())
                    dateTransitionForward = today >= selectedDate
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                        selectedDate = today
                    }
                }
                .tint(accent)
            }
            // Today is a text action: its own capsule, apart from the symbol buttons.
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            if pastIncompleteCount > 0 {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    showReplanSheet = true
                } label: {
                    Label("\(pastIncompleteCount)", systemImage: "arrow.uturn.forward.circle")
                        .labelStyle(.titleAndIcon)
                }
                .tint(StructTheme.liveIndicator)
                .accessibilityLabel("Replan \(pastIncompleteCount) unfinished tasks")
            }

            if preferences.energyMonitorEnabled {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    showEnergySheet = true
                } label: {
                    Image(systemName: energySummary.isOverloaded ? "bolt.trianglebadge.exclamationmark" : "figure.mind.and.body")
                        .foregroundStyle(energySummary.isOverloaded ? StructTheme.destructiveRed : StructTheme.inkPrimary)
                }
                .accessibilityLabel("Energy Monitor: \(energySummary.netUsedPoints) of \(energySummary.dailyLimit)")
            }

            timelineOptionsMenu
        }
    }

    /// The ••• menu: view perspective and density. A system Menu in the toolbar gets glass and 44pt for free.
    private var timelineOptionsMenu: some View {
        Menu {
            Section("Perspective") {
                ForEach(TimelinePerspective.allCases) { mode in
                    Button {
                        AudioHapticEngine.shared.playSelectionTick()
                        StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                            perspective = mode
                        }
                    } label: {
                        Label(
                            mode.displayName,
                            systemImage: mode == perspective ? "checkmark" : iconForPerspective(mode)
                        )
                    }
                }
            }

            Section("Timeline Density") {
                ForEach(TimelineDensityMode.allCases) { mode in
                    Button {
                        AudioHapticEngine.shared.playSelectionTick()
                        StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                            preferences.densityMode = mode
                        }
                    } label: {
                        Label(
                            mode.displayName,
                            systemImage: preferences.densityMode == mode ? "checkmark.circle.fill" : "circle"
                        )
                    }
                }
            }
        } label: {
            Label("Options", systemImage: "ellipsis")
        }
        .tint(StructTheme.inkPrimary)
        .accessibilityLabel("Timeline view and layout options")
    }

    private func dateTitleButton(accent: Color) -> some View {
        Button {
            AudioHapticEngine.shared.playSelectionTick()
            showMonthCalendarSheet = true
        } label: {
            HStack(spacing: 5) {
                // One formatted run per part (no deprecated Text +): the date in ink, the year in the accent.
                // Abbreviated month so Today, energy and ••• still fit beside it on narrow phones.
                let datePart = perspective == .daily
                    ? selectedDate.formatted(.dateTime.day().month(.abbreviated))
                    : selectedDate.formatted(.dateTime.month(.wide))
                Text("\(Text(datePart).foregroundStyle(StructTheme.inkPrimary)) \(Text(selectedDate.formatted(.dateTime.year())).foregroundStyle(accent))")
                    .font(.title3.weight(.bold))
                    .lineLimit(1)
                    // A toolbar title gets only the leftover width and would truncate to "…",
                    // so it keeps its size; the short month is what leaves room for the actions.
                    .fixedSize()

                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(accent)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose date, currently \(selectedDate.formatted(.dateTime.day().month(.wide).year()))")
    }

    private func iconForPerspective(_ mode: TimelinePerspective) -> String {
        switch mode {
        case .daily: "calendar.day.timeline.left"
        case .weekly: "calendar"
        case .monthly: "calendar.circle"
        }
    }

    private var floatingChromeOverlay: some View {
        Group {
            if horizontalSizeClass == .regular {
                VStack {
                    Spacer()
                    HStack {
                        Spacer(minLength: 0)
                        floatingActionFAB
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
            } else {
                // Tabs and + on one row at the bottom, where the system tab bar sat. It steps aside
                // while the keyboard is up (as system tab bars do) instead of riding on top of it.
                VStack {
                    Spacer()
                    if !isKeyboardVisible || dragCoordinator.isDragging {
                        AdaptiveGlassContainer(spacing: 10) {
                            HStack(spacing: 10) {
                                StructTabBar(
                                    selection: $selectedTab,
                                    displayedTab: displayedTab,
                                    dragCoordinator: dragCoordinator,
                                    accent: TaskColorStyle(token: preferences.defaultColorToken).badgeColor
                                )
                                // Settings has nothing to add to. The + is removed rather than faded (Liquid
                                // Glass ignores .opacity), and an empty slot keeps its place so the bar doesn't jump.
                                if showsFAB {
                                    floatingActionFAB
                                        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                                } else {
                                    Color.clear
                                        .frame(width: StructTabBar.height, height: StructTabBar.height)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .animation(reduceMotion ? .easeInOut(duration: 0.16) : StructMotion.snappy, value: showsFAB)
                        .padding(.horizontal, 20)
                        .padding(.bottom, rootBottomInset > 0 ? max(8, rootBottomInset - 13) : 12)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .ignoresSafeArea(.container, edges: .bottom)
                .ignoresSafeArea(.keyboard)
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) { isKeyboardVisible = true }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) { isKeyboardVisible = false }
                }
            }
        }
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
        StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
            selectedDate = target
        }
    }

    /// Whether the + is on the bar: everywhere but Settings, and always while something is dragged
    /// (it turns into the trash).
    private var showsFAB: Bool {
        selectedTab != .settings || dragCoordinator.isDragging
    }

    private var floatingActionFAB: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let isTrash = dragCoordinator.isDraggingExistingTask
        let hoveringTrash = dragCoordinator.isHoveringTrash

        let fabColor = isTrash ? StructTheme.destructiveRed : accent
        // On iPhone the + is as tall as the bar beside it.
        let fabSize: CGFloat = horizontalSizeClass == .regular ? 56 : StructTabBar.height
        return Group {
            if #available(iOS 26.0, *) {
                Image(systemName: isTrash ? "trash.fill" : "plus")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .scaleEffect(hoveringTrash ? 1.16 : 1.0)
                    .frame(width: fabSize + (hoveringTrash ? 8 : 0), height: fabSize + (hoveringTrash ? 8 : 0))
                    .glassEffect(.regular.tint(fabColor).interactive(), in: .circle)
                    // Inside the bar's glass container, coming and going melts into the tab capsule.
                    .glassEffectID("fab", in: chromeNamespace)
            } else {
                ZStack {
                    Circle()
                        .fill(isTrash ? (hoveringTrash ? StructTheme.destructiveRed : StructTheme.destructiveRed.opacity(0.85)) : accent)
                        .frame(width: fabSize + (hoveringTrash ? 8 : 0), height: fabSize + (hoveringTrash ? 8 : 0))
                        .shadow(
                            color: fabColor.opacity(0.32),
                            radius: hoveringTrash ? 16 : 10,
                            y: 4
                        )

                    Image(systemName: isTrash ? "trash.fill" : "plus")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .scaleEffect(hoveringTrash ? 1.16 : 1.0)
                }
            }
        }
        .scaleEffect(isPressingFAB ? 0.92 : 1.0)
        .animation(StructMotion.bouncy, value: isTrash)
        .animation(StructMotion.bouncy, value: hoveringTrash)
        .animation(StructMotion.crispTap, value: isPressingFAB)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { newFrame in
            dragCoordinator.fabTrashFrame = newFrame
        }
        .onDisappear {
            // No + on screen, so no trash to drop on.
            dragCoordinator.fabTrashFrame = .zero
        }
        .onTapGesture {
            createTaskFromPlus()
        }
        .gesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .onChanged { drag in
                    if !dragCoordinator.isDragging {
                        plusFABTip.invalidate(reason: .actionPerformed)
                        dragCoordinator.beginFABDrag(at: drag.location)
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
                }
        )
        .accessibilityLabel("Add task. Tap to create, or press and drag onto your timeline.")
    }


    private func createTaskFromPlus() {
        plusFABTip.invalidate(reason: .actionPerformed)
        AudioHapticEngine.shared.playSelectionTick()
        if selectedTab == .inbox {
            editorPresentation = TaskEditorPresentation(prefilledInbox: true)
        } else {
            editorPresentation = TaskEditorPresentation(
                prefilledDayKey: DayKeyFormatter.string(from: selectedDate),
                prefilledStartMinute: TimelineLayoutEngine.nextStartMinute(after: Date())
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
                selectedTab = .inbox
                editorPresentation = TaskEditorPresentation(prefilledInbox: true)
            default:
                break
            }

        case .movingTask(let taskID, _, _, _, _, _, _):
            guard let task = allTasks.first(where: { $0.id == taskID }) else { return }
            switch target {
            case .trash:
                if task.isExternal {
                    task.isHiddenLocally = true
                    try? modelContext.save()
                } else if task.recurrence != .none {
                    pendingRecurringDeleteTask = task
                } else {
                    pendingSingleDeleteTask = task
                }
                AudioHapticEngine.shared.playCompletionFeedback()

            case .timeline(let minute):
                task.dayKey = targetDayKey
                task.isAllDay = false
                task.startMinuteOfDay = minute
                try? modelContext.save()
                AudioHapticEngine.shared.playSelectionTick()

            case .allDay:
                task.dayKey = targetDayKey
                task.isAllDay = true
                task.startMinuteOfDay = nil
                try? modelContext.save()
                AudioHapticEngine.shared.playSelectionTick()

            case .inbox:
                task.dayKey = nil
                task.isAllDay = false
                task.startMinuteOfDay = nil
                try? modelContext.save()
                AudioHapticEngine.shared.playSelectionTick()
                // Dropped on the Inbox opened from the tab bar: follow the task there.
                selectedTab = .inbox

            case .dayChip(let dayKey):
                task.dayKey = dayKey
                // An unscheduled (Inbox) task has no time yet; make it an all-day item so it stays visible.
                if task.startMinuteOfDay == nil && !task.isAllDay {
                    task.isAllDay = true
                }
                if let d = DayKeyFormatter.date(from: dayKey) {
                    selectedDate = d
                }
                try? modelContext.save()
                AudioHapticEngine.shared.playSelectionTick()

            case .nestAsSubtask(let parentTaskID, _):
                guard let parentTask = allTasks.first(where: { $0.id == parentTaskID }),
                      parentTask.id != task.id else { return }
                let label: String
                if let start = task.startMinuteOfDay {
                    label = "\(DayKeyFormatter.formatTime(minuteOfDay: start)) · \(task.title)"
                } else {
                    label = task.title
                }
                let subtask = TaskSubtask(
                    title: label,
                    isCompleted: task.isCompleted,
                    sortOrder: parentTask.sortedSubtasks.count,
                    startMinuteOfDay: task.startMinuteOfDay
                )
                parentTask.subtasks.append(subtask)
                if task.isExternal {
                    task.isHiddenLocally = true
                } else {
                    modelContext.delete(task)
                }
                try? modelContext.save()
                AudioHapticEngine.shared.playCompletionFeedback()

            case .completeInboxTask:
                StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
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
            guard !task.isExternal, !task.isBookendAnchor, task.occurs(on: sourceDate) else { return false }
            if task.recurrence != .none && !includeRecurring { return false }
            return true
        }
        for item in matching {
            let copy = PlannerTask(
                title: item.title,
                notes: item.notes,
                iconName: item.iconName,
                colorToken: item.colorToken,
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
        let today = Date()
        let dayBlocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: today)
        let currentMinute = DayKeyFormatter.minuteOfDay(from: today)
        let upcoming = dayBlocks
            .filter { !$0.isCompleted && $0.endMinute >= currentMinute }
            .map { block in
                WidgetTaskItem(
                    id: block.taskID,
                    title: block.title,
                    iconName: block.iconName,
                    colorToken: block.colorToken,
                    startMinute: block.startMinute,
                    durationMinutes: block.durationMinutes,
                    isCompleted: block.isCompleted,
                    isAllDay: false
                )
            }
        let inbox = allTasks
            .filter { $0.isInbox && !$0.isHiddenLocally && !$0.isCompleted }
            .map { task in
                WidgetTaskItem(
                    id: task.id,
                    title: task.title,
                    iconName: task.iconName,
                    colorToken: task.colorToken,
                    startMinute: nil,
                    durationMinutes: task.durationMinutes,
                    isCompleted: task.isCompleted,
                    isAllDay: false
                )
            }
        let energy = TimelineLayoutEngine.computeEnergySummary(
            forTimedBlocks: dayBlocks,
            dailyLimit: preferences.dailyEnergyLimit
        )
        WidgetSnapshotStore.save(
            WidgetDaySnapshot(
                upcomingBlocks: upcoming,
                inboxItems: inbox,
                dailyEnergyUsed: energy.netUsedPoints,
                dailyEnergyLimit: energy.dailyLimit,
                updatedAt: Date()
            )
        )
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
                prefilledDayKey: DayKeyFormatter.string(from: selectedDate),
                prefilledStartMinute: TimelineLayoutEngine.nextStartMinute(after: Date())
            )
        case .createInboxTask:
            selectedTab = .inbox
            editorPresentation = TaskEditorPresentation(prefilledInbox: true)
        case .openTask(let id):
            editorPresentation = TaskEditorPresentation(taskID: id)
        case .focusCurrentTask:
            let todayBlocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: Date())
            let currentMinute = DayKeyFormatter.minuteOfDay(from: Date())
            if let active = todayBlocks.first(where: { !$0.isCompleted && !$0.isBookendAnchor && $0.endMinute >= currentMinute }) {
                focusedTaskID = active.taskID
            } else if let next = todayBlocks.first(where: { !$0.isCompleted && !$0.isBookendAnchor }) {
                focusedTaskID = next.taskID
            }
        }
    }
}

extension EnvironmentValues {
    /// Extra bottom margin scrolling lists add so their last rows can scroll clear of
    /// the floating tab capsule. Zero wherever the capsule isn't shown (e.g. iPad sheets).
    @Entry var floatingChromeClearance: CGFloat = 0
}

private extension View {
    /// A tab's content on iPhone: the system tab bar is hidden (StructTabBar replaces it), and the
    /// content keeps clear of that bar.
    func compactTabContent() -> some View {
        self
            .toolbarVisibility(.hidden, for: .tabBar)
            .safeAreaPadding(.bottom, RootShellView.tabBarClearance)
            .environment(\.floatingChromeClearance, RootShellView.tabBarClearance)
    }
}
