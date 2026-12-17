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
    /// Set while a sideways drag on the day turned out to be a task being moved.
    @State private var daySwipeBlocked = false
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
    /// Set while a drag starts from the +, so lifting the finger doesn't also count as a tap.
    @State private var fabDragStarted = false
    @State private var isInboxDragInFlight = false
    @Namespace private var chromeNamespace
    @State private var isKeyboardVisible = false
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
            refreshPastIncompleteCount()
            syncWidgetAndSpotlight()
            await NotificationScheduler.shared.syncNotifications(
                for: allTasks,
                morningPlanningEnabled: preferences.morningPlanningEnabled,
                overdueNudgeEnabled: preferences.overdueNudgeEnabled
            )
        }
    }

    /// The Replan badge doesn't need to be exact on every redraw: it's counted after saves and when
    /// the app comes back.
    private func refreshPastIncompleteCount() {
        let count = TimelineLayoutEngine.pastIncompleteTasks(from: allTasks).count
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
                .structSheetTint()
                // The editor sets its own height from its content.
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
                .structSheetTint()
                .presentationDetents([.large])
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showEnergySheet) {
            EnergyMonitorSheet(date: selectedDate)
                .structSheetTint()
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
                allTasks: allTasks
            )
            .structSheetTint()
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
            TaskDeduplicator.removeDuplicates(in: modelContext)
            reconcilePendingWidgetToggles()
            await refreshExternalAndNotifications()
            refreshPastIncompleteCount()
            syncWidgetAndSpotlight()
            BackupExportService.writeDailyBackupIfNeeded(tasks: allTasks, retentionCount: preferences.backupRetentionCount)
        }
        // Every change to tasks is saved, so a save is the signal to sync. This replaced hashing
        // every field of every task on each redraw of the shell to spot changes.
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            scheduleSync()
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
                if let lastExternalImport, Date().timeIntervalSince(lastExternalImport) > 600 {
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
                SettingsView(onSync: { await refreshExternalAndNotifications() })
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
                // Resting on the Inbox tab after the timeline has opened brings the Inbox back,
                // with the task still held.
                onOpenInbox: {
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                        isInboxDragInFlight = false
                    }
                },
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
                                SettingsView(onSync: { await refreshExternalAndNotifications() })
                                    .structSheetTint()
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
            // The one place to switch between day, week and month, always in view. (Pulling the day
            // down still zooms out to the week.)
            Picker("View", selection: Binding(
                get: { perspective },
                set: { mode in
                    AudioHapticEngine.shared.playSelectionTick()
                    StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) { perspective = mode }
                }
            )) {
                ForEach(TimelinePerspective.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 8)

            if showsRecolorOffer {
                recolorOffer(accent: accent)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }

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
                    // Two transitions: the day slides sideways inside this container when the date
                    // changes, and the container itself zooms out when you switch to week or month.
                    ZStack {
                    TimelineDayView(
                        date: selectedDate,
                        allTasks: allTasks,
                        dragCoordinator: dragCoordinator,
                        onTapTask: { task in
                            // The day it was tapped on, so a repeating task's Move Into acts on that occurrence.
                            editorPresentation = TaskEditorPresentation(
                                taskID: task.id,
                                prefilledDayKey: DayKeyFormatter.string(from: selectedDate)
                            )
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
                    .simultaneousGesture(daySwipe)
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
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))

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
                        },
                        onShiftWeek: { delta in
                            guard let moved = Calendar.current.date(byAdding: .day, value: 7 * delta, to: selectedDate) else { return }
                            StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                selectedDate = moved
                            }
                        }
                    )
                    .transition(.opacity)

                case .monthly:
                    MonthlyPerspectiveView(
                        anchorDate: selectedDate,
                        allTasks: allTasks,
                        // A tap picks the day and lists its tasks below; the list opens it.
                        onSelectDay: { day in
                            AudioHapticEngine.shared.playSelectionTick()
                            StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                selectedDate = day
                            }
                        },
                        // The toolbar already names the month, so the grid doesn't repeat it; its
                        // arrows move the date the toolbar shows.
                        onShiftMonth: { delta in
                            if let moved = Calendar.current.date(byAdding: .month, value: delta, to: selectedDate) {
                                selectedDate = moved
                            }
                        },
                        onOpenDay: { day in
                            AudioHapticEngine.shared.playSelectionTick()
                            StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                selectedDate = day
                                perspective = .daily
                            }
                        }
                    )
                    .transition(.opacity)
                }
            }
        }
        .background(StructTheme.paperCanvas.ignoresSafeArea())
        // A real navigation bar: the system supplies Liquid Glass, 44pt targets and the
        // scroll-edge effect instead of the old hand-built header row.
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(StructTheme.paperCanvas, for: .navigationBar)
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
            ToolbarItem(placement: .topBarTrailing) {
                Button("Today") {
                    AudioHapticEngine.shared.playSelectionTick()
                    let today = Calendar.current.startOfDay(for: Date())
                    dateTransitionForward = today >= selectedDate
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                        selectedDate = today
                    }
                }
                .tint(accent.readable())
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
                EnergyToolbarButton(allTasks: allTasks, date: selectedDate) {
                    AudioHapticEngine.shared.playSelectionTick()
                    showEnergySheet = true
                }
            }

            // Density only changes the day timeline, so the menu leaves with it. That also leaves
            // room for Today and energy beside the longer month title.
            if perspective == .daily {
                timelineOptionsMenu
            }
        }
    }

    /// A sideways swipe on the day moves to the next or previous day, the way the week and the
    /// date strip already do. A task being dragged is not a swipe.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onChanged { _ in
                if dragCoordinator.isDragging { daySwipeBlocked = true }
            }
            .onEnded { value in
                defer { daySwipeBlocked = false }
                let dx = value.translation.width, dy = value.translation.height
                guard !daySwipeBlocked, !dragCoordinator.isDragging,
                      abs(dx) > abs(dy) * 2,
                      abs(dx) > 70 || abs(value.predictedEndTranslation.width) > 220,
                      let target = Calendar.current.date(byAdding: .day, value: dx < 0 ? 1 : -1, to: selectedDate)
                else { return }
                dateTransitionForward = dx < 0
                AudioHapticEngine.shared.playSelectionTick()
                StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                    selectedDate = target
                }
            }
    }

    /// Tasks made before colours followed a task's type are all still the app colour. This offers,
    /// once, to bring them in line; either answer puts it away for good. (Settings keeps the action.)
    private var showsRecolorOffer: Bool {
        guard preferences.taskColorsByType, !preferences.hasOfferedRecolor, perspective == .daily,
              !dragCoordinator.isDragging else { return false }
        return TaskRecoloring.changes(in: allTasks).count >= 3
    }

    private func recolorOffer(accent: Color) -> some View {
        let count = TaskRecoloring.changes(in: allTasks).count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach([TaskPaletteColor.sage, .sky, .peach, .plum, .clay], id: \.self) { color in
                    Capsule()
                        .fill(TaskColorStyle(token: color.rawValue).badgeColor)
                        .frame(width: 12, height: 18)
                }
                .accessibilityHidden(true)
                Text("Color tasks by type?")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StructTheme.inkPrimary)
                    .padding(.leading, 4)
            }
            Text("New tasks take a color from what they are, such as green for exercise and blue for work. \(count) older tasks can match.")
                .font(.footnote)
                .foregroundStyle(StructTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Recolor \(count) Tasks") {
                    StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                        TaskRecoloring.recolor(allTasks, in: modelContext)
                        preferences.hasOfferedRecolor = true
                    }
                    AudioHapticEngine.shared.playSelectionTick()
                }
                .buttonStyle(.borderedProminent)
                .tint(StructTheme.inkPrimary)
                .foregroundStyle(StructTheme.paperCanvas)

                Button("Not Now") {
                    StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                        preferences.hasOfferedRecolor = true
                    }
                }
                .buttonStyle(.bordered)
                .tint(StructTheme.inkPrimary)
            }
            .font(.subheadline.weight(.semibold))
            .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(StructTheme.elevatedSurface, in: .rect(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    /// The ••• menu: how much each card on the day timeline shows. A system Menu in the toolbar gets
    /// glass and 44pt for free.
    private var timelineOptionsMenu: some View {
        // An inline picker: the system draws the checkmark and VoiceOver reads "selected".
        let densityBinding = Binding(
            get: { preferences.densityMode },
            set: { mode in
                AudioHapticEngine.shared.playSelectionTick()
                StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) { preferences.densityMode = mode }
            }
        )
        return Menu {
            Section("Timeline Density") {
                Picker("Timeline Density", selection: densityBinding) {
                    ForEach(TimelineDensityMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.inline)
            }
        } label: {
            Label("Timeline Density", systemImage: "ellipsis")
        }
        .tint(StructTheme.inkPrimary)
        .accessibilityLabel("Timeline density")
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
                Text("\(Text(datePart).foregroundStyle(StructTheme.inkPrimary)) \(Text(selectedDate.formatted(.dateTime.year())).foregroundStyle(accent.readable()))")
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


    /// "Moved to 08:00 · Undo" after a drop or delete, above the bar.
    @ViewBuilder
    private var undoToastView: some View {
        if let entry = UndoCenter.shared.entry, !dragCoordinator.isDragging {
            UndoToast(
                entry: entry,
                onUndo: {
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                        UndoCenter.shared.undo(in: modelContext)
                    }
                    AudioHapticEngine.shared.playSelectionTick()
                },
                onExpire: {
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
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
            } else {
                // Tabs and + on one row at the bottom, where the system tab bar sat. It steps aside
                // while the keyboard is up (as system tab bars do) instead of riding on top of it.
                VStack {
                    Spacer()
                    undoToastView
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
                                // Glass ignores .opacity), and the bar widens into the space it leaves.
                                if showsFAB {
                                    floatingActionFAB
                                        .transition(fabTransition)
                                }
                            }
                        }
                        .animation(reduceMotion ? .easeInOut(duration: 0.16) : StructMotion.snappy, value: showsFAB)
                        .padding(.horizontal, 20)
                        .padding(.bottom, rootBottomInset > 0 ? max(8, rootBottomInset - 13) : 12)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                // Content scrolls under the glass bar and stayed readable through it, colliding with
                // the tab labels. It now fades into the page colour before it gets there.
                .background(alignment: .bottom) {
                    if !isKeyboardVisible {
                        LinearGradient(
                            stops: [
                                .init(color: StructTheme.paperCanvas.opacity(0), location: 0),
                                .init(color: StructTheme.paperCanvas.opacity(0.92), location: 0.45),
                                .init(color: StructTheme.paperCanvas, location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: StructTabBar.height + 76)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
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
    /// On iOS 26 the + and the tab capsule share a glass container, so with no transition of its
    /// own the + flows into the capsule as the capsule widens. A scale here would shrink it to a
    /// dot beside the bar instead. Earlier systems have no glass to merge and keep the scale.
    private var fabTransition: AnyTransition {
        if reduceMotion { return .opacity }
        if #available(iOS 26.0, *) { return .opacity }
        return .scale(scale: 0.6).combined(with: .opacity)
    }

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
        // Hovering the trash grows it by scale only, never by frame, so the bar beside it stays put.
        let fabMotion: Animation? = reduceMotion ? nil : StructMotion.bouncy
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
                        .fill(isTrash ? (hoveringTrash ? StructTheme.destructiveRed : StructTheme.destructiveRed.opacity(0.85)) : accent)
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
        .accessibilityHint("Or press and drag onto your timeline.")
    }


    private func createTaskFromPlus() {
        guard !fabDragStarted, !dragCoordinator.isDragging else { return }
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
                // Hovering the trash already warned; the delete feedback comes from the confirmation.
                if task.isExternal {
                    UndoCenter.shared.record("Hid \(task.title)", before: [task])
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
                let note = outside == .wake ? ", before wake-up" : (outside == .sleep ? ", after bedtime" : "")
                UndoCenter.shared.record("Moved to \(DayKeyFormatter.formatTime(minuteOfDay: minute))\(note)", before: [task])
                task.dayKey = targetDayKey
                task.isAllDay = false
                task.startMinuteOfDay = minute
                try? modelContext.save()
                AudioHapticEngine.shared.playSelectionTick()

            case .allDay:
                UndoCenter.shared.record("Moved to all-day", before: [task])
                task.dayKey = targetDayKey
                task.isAllDay = true
                task.startMinuteOfDay = nil
                try? modelContext.save()
                AudioHapticEngine.shared.playSelectionTick()

            case .inbox:
                UndoCenter.shared.record("Moved to Inbox", before: [task])
                task.dayKey = nil
                task.isAllDay = false
                task.startMinuteOfDay = nil
                try? modelContext.save()
                AudioHapticEngine.shared.playSelectionTick()
                // Dropped on the Inbox opened from the tab bar: follow the task there.
                selectedTab = .inbox

            case .dayChip(let dayKey):
                let dayName = DayKeyFormatter.date(from: dayKey)?.formatted(.dateTime.weekday(.wide)) ?? dayKey
                UndoCenter.shared.record("Moved to \(dayName)", before: [task])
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
                // The ghost flies into the row the card was showing, while the task's own row closes up.
                let previewFrame = dragCoordinator.lastNestPreviewFrame
                if !reduceMotion, previewFrame != .zero {
                    dragCoordinator.landing = NestLanding(
                        from: dragCoordinator.lastGhostLocation,
                        to: CGPoint(x: previewFrame.minX + 18, y: previewFrame.midY),
                        iconName: task.iconName,
                        colorToken: task.colorToken
                    )
                }
                StructMotion.run(StructMotion.gentle, reduceMotion: reduceMotion) {
                    TaskNesting.nest(task, into: parentTask, on: targetDayKey, in: modelContext)
                }
                // A soft tap: it moved somewhere, it wasn't completed.
                AudioHapticEngine.shared.playNudgeFeedback()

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

/// The energy button works out the shown day's energy itself, so a redraw of the shell for anything
/// else (the keyboard, a drag starting) doesn't recompute the day.
private struct EnergyToolbarButton: View {
    let allTasks: [PlannerTask]
    let date: Date
    let action: () -> Void

    var body: some View {
        let summary = TimelineLayoutEngine.computeEnergySummary(
            forTimedBlocks: TimelineLayoutEngine.dayBlocks(from: allTasks, on: date),
            dailyLimit: AppPreferences.shared.dailyEnergyLimit
        )
        Button(action: action) {
            // The same bolt the cards use for energy; a meditating figure said "wellness", not "energy".
            Image(systemName: summary.isOverloaded ? "bolt.trianglebadge.exclamationmark" : "bolt.fill")
                .foregroundStyle(summary.isOverloaded ? StructTheme.destructiveRed : StructTheme.inkPrimary)
        }
        .accessibilityLabel("Energy: \(summary.netUsedPoints) of \(summary.dailyLimit) used")
    }
}
