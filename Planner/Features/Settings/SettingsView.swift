import SwiftData
import SwiftUI
import WidgetKit
import UIKit
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
    /// Imports calendar events and reminders; returns once they're on the timeline.
    let onSync: () async -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var preferences = AppPreferences.shared
    @State private var audioHaptics = AudioHapticEngine.shared
    @State private var exportDocument: PlannerBackupDocument?
    @State private var showExporter = false
    /// The guide's tour of the moves, shown again.
    @State private var showsGuide = false
    @State private var backups: [URL] = BackupExportService.listLocalBackups()
    /// When Calendar and Reminders were last read from here, said under the button that did it.
    @State private var lastRead: Date?
    /// Today's tasks, for the two small dials the face is picked from; read once, not watched.
    @State private var dialTasks: [PlannerTask] = []
    @State private var confirmsWelcomeAgain = false
    @State private var isSyncing = false
    /// Set when Calendars or Reminders access was refused, so the switch can say how to allow it.
    @State private var deniedAccessSource: String?
    @State private var backupStatus: String?
    @State private var confirmsDeleteEverything = false
    /// Whether iOS lets this app's alerts through; nil until read.
    @State private var alertStatus: UNAuthorizationStatus?

    /// Lengths offered for a new task.
    private static let lengthChoices = [5, 10, 15, 20, 30, 45, 60, 90, 120]

    var body: some View {
        NavigationStack {
            List {
                // Grouped by what they are about (7.12): your day, how it looks, how it sounds
                // and feels, new tasks, alerts, calendars, energy, your data, help, and about.
                daySection
                lookSection
                feelSection
                newTasksSection
                timingSection
                alertsSection
                calendarsSection
                energySection
                dataSection
                helpSection
                aboutSection
            }
            // Same canvas as the day so the sheet doesn't jump to another background.
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            .task { await readAlertStatus() }
            .task { dialTasks = fetchAllTasks() }
            // Back from iOS Settings: say what it now allows.
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { await readAlertStatus() }
            }
            .navigationTitle("Settings")
            // Settings opens as a sheet from the ••• menu.
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetConfirmButton(title: "Done") { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "\(BackupExportService.dailyBackupPrefix)\(DayKeyFormatter.string(from: Date()))"
            ) { _ in }
            .fullScreenCover(isPresented: $showsGuide) {
                GuideTour(finishTitle: "Done", leaveTitle: "Close") { showsGuide = false }
            }
        }
    }

    // MARK: - Groups

    private var daySection: some View {
        Section {
            DatePicker("Wake Up", selection: dayTimeBinding(\.wakeMinuteOfDay), displayedComponents: .hourAndMinute)
            DatePicker("Bedtime", selection: dayTimeBinding(\.sleepMinuteOfDay), displayedComponents: .hourAndMinute)
            // Picked by sight, as Light and Dark are in the iPhone's own Settings: today's
            // tasks drawn on each face.
            dialFacePicker
                .onChange(of: preferences.dialFace) {
                    // The widget draws the same dial.
                    WidgetCenter.shared.reloadAllTimelines()
                }
        } header: {
            Text("Your Day").settingsNote()
        } footer: {
            Text(preferences.dialFace == .twelve
                ? "Wake Up and Bedtime are the ends of each day. 12 Hours is a clock face: the morning on the outer ring, the rest of the day inside."
                : "Wake Up and Bedtime are the ends of each day. 24 Hours puts the whole day on one circle, midnight at the top.")
                .settingsNote()
        }
    }

    private var lookSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("App Color")
                ColorCircleGrid(
                    choices: TaskPaletteColor.appColorChoices,
                    selection: Binding(
                        get: { TaskPaletteColor(rawValue: preferences.defaultColorToken) ?? .appDefault },
                        set: { preferences.defaultColorToken = $0.rawValue }
                    )
                )
            }
            .padding(.top, 4)

            NavigationLink {
                CategoriesSettingsView()
            } label: {
                LabeledContent("Categories") {
                    // The seven colours at a glance.
                    HStack(spacing: -4) {
                        ForEach(TaskCategory.allCases) { category in
                            Circle()
                                .fill(TaskColorStyle(token: category.colorToken).badgeColor)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(PlannerTheme.paperCanvas, lineWidth: 1.5))
                        }
                    }
                    .id(CategoryStyleChanges.shared.count)
                    .accessibilityHidden(true)
                }
            }
            // Hiding the colour dots took the row's name with them; it is said again here.
            .accessibilityLabel("Categories")
            .accessibilityHint("The color and symbol of each kind of task")
        } header: {
            Text("Look").settingsNote()
        } footer: {
            Text("The app color is for buttons, the + and today. Each task takes its category's color.")
                .settingsNote()
        }
    }

    private var newTasksSection: some View {
        Section {
            Picker("Length", selection: $preferences.defaultTaskMinutes) {
                ForEach(Self.lengthChoices, id: \.self) { minutes in
                    Text(DayKeyFormatter.formatDuration(minutes: minutes)).tag(minutes)
                }
            }
            NavigationLink {
                AlertChoiceList(
                    choices: TaskEditorSheet.alertChoices,
                    offsets: Binding(
                        get: { Set(preferences.defaultAlertOffsets) },
                        set: { preferences.defaultAlertOffsets = $0.sorted(by: >) }
                    ),
                    atEnd: $preferences.defaultAlertAtEnd
                )
            } label: {
                LabeledContent("Alert", value: TaskReadSheet.alertWords(offsets: preferences.defaultAlertOffsets, atEnd: preferences.defaultAlertAtEnd))
            }
        } header: {
            Text("New Tasks").settingsNote()
        } footer: {
            Text("A task you add starts with these, unless you say otherwise. Each task can still be changed.")
                .settingsNote()
        }
    }

    /// What the method that suggests a task's time has learned, to read and to remove.
    private var timingSection: some View {
        Section {
            NavigationLink {
                TimingSettingsView()
            } label: {
                LabeledContent("What Was Learned", value: TaskTimingWords.learnedCount(TaskTimingStore.shared.memory.learned))
            }
        } header: {
            Text("Suggested Times").settingsNote()
        } footer: {
            Text("Plan in the Inbox suggests a time for a task. It learns from what you say a task takes and from the times you choose.")
                .settingsNote()
        }
    }

    private var alertsSection: some View {
        Section {
            LabeledContent("Notifications", value: alertStatusWords)
            if alertStatus == .denied {
                // Where the person is looking, not under the bar (B23).
                VStack(alignment: .leading, spacing: 8) {
                    Text("iOS is holding back this app's alerts, so none of them will show.")
                        .font(.footnote)
                        .foregroundStyle(PlannerTheme.inkSecondary)
                    Button("Turn On in Settings") { openNotificationSettings() }
                }
                .padding(.vertical, 2)
            }
            Toggle(isOn: $preferences.morningPlanningEnabled) {
                Text("Plan Your Day")
                Text("At Wake Up, \(DayKeyFormatter.formatTime(minuteOfDay: preferences.wakeMinuteOfDay))")
            }
            Toggle(isOn: $preferences.overdueNudgeEnabled) {
                Text("Unfinished Tasks")
                Text("An hour before Bedtime, if any are left")
            }
        } header: {
            Text("Alerts").settingsNote()
        }
    }

    /// What the app plays and taps when you tick, glide or drop: not alerts, so not with them.
    private var feelSection: some View {
        Section {
            Toggle("Sound Effects", isOn: $audioHaptics.soundEffectsEnabled)
            Toggle("Haptics", isOn: $audioHaptics.hapticsEnabled)
        } header: {
            Text("Sounds & Haptics").settingsNote()
        }
    }

    private var calendarsSection: some View {
        Section {
            Toggle("Apple Calendar", isOn: $preferences.importCalendarsEnabled)
                .onChange(of: preferences.importCalendarsEnabled) { _, enabled in
                    guard enabled else { return }
                    deniedAccessSource = nil
                    Task {
                        if await EventKitImporter.shared.requestCalendarAccess() {
                            await sync()
                        } else {
                            preferences.importCalendarsEnabled = false
                            deniedAccessSource = "Calendars"
                        }
                    }
                }

            Toggle("Apple Reminders", isOn: $preferences.importRemindersEnabled)
                .onChange(of: preferences.importRemindersEnabled) { _, enabled in
                    guard enabled else { return }
                    deniedAccessSource = nil
                    Task {
                        if await EventKitImporter.shared.requestRemindersAccess() {
                            await sync()
                        } else {
                            preferences.importRemindersEnabled = false
                            deniedAccessSource = "Reminders"
                        }
                    }
                }

            if let deniedAccessSource {
                // Right under the switch that bounced back, not below the card (B23).
                VStack(alignment: .leading, spacing: 8) {
                    Text("Access to \(deniedAccessSource) is off for this app. Turn it on in Settings to copy them in.")
                        .font(.footnote)
                        .foregroundStyle(PlannerTheme.inkSecondary)
                    Button("Open Settings") { openAppSettings() }
                }
                .padding(.vertical, 2)
            }

            // Only when something is read (OBS-12.8).
            if preferences.importCalendarsEnabled || preferences.importRemindersEnabled {
                Button {
                    Task {
                        await sync()
                        lastRead = .now
                    }
                } label: {
                    HStack {
                        // What happened, under the button that did it, not out of sight below.
                        VStack(alignment: .leading, spacing: 2) {
                            Text(isSyncing ? "Checking\u{2026}" : "Check for Changes")
                            if let lastRead, !isSyncing {
                                Text("Up to date at \(lastRead.formatted(date: .omitted, time: .shortened))")
                                    .font(.footnote)
                                    .foregroundStyle(PlannerTheme.inkSecondary)
                            }
                        }
                        Spacer()
                        if isSyncing { ProgressView() }
                    }
                }
                .disabled(isSyncing)
            }
        } header: {
            Text("Calendars").settingsNote()
        } footer: {
            Text("Events and reminders are copied in. Events stay in step both ways: a change here is made in Calendar, and a change there comes here.")
                .settingsNote()
        }
    }

    private var energySection: some View {
        Section {
            Toggle("Track Energy", isOn: $preferences.energyMonitorEnabled)
            if preferences.energyMonitorEnabled {
                // The value beside its name, with its unit (OBS-12.3).
                Stepper(value: $preferences.tiringHoursLimit, in: 1...12) {
                    LabeledContent("Tell Me Above", value: preferences.tiringHoursLimit == 1 ? "1 tiring hour" : "\(preferences.tiringHoursLimit) tiring hours")
                }
            }
        } header: {
            Text("Energy").settingsNote()
        } footer: {
            Text(preferences.energyMonitorEnabled
                ? "Mark a task Restful or Tiring in the task. The day says when it has more tiring hours than this, or two or more in a row."
                : "Mark tasks as restful or tiring, and the day tells you when it has too many tiring hours.")
                .settingsNote()
        }
    }

    private var dataSection: some View {
        Section {
            Button {
                if let data = try? BackupExportService.makeExportData(from: fetchAllTasks()) {
                    exportDocument = PlannerBackupDocument(data: data)
                    showExporter = true
                }
            } label: {
                described("Export My Data", "A file of your tasks, to keep or open elsewhere.")
            }

            // Each restore point has a Restore of its own, up to 30 of them: a page, not here.
            NavigationLink {
                BackupsView(backups: $backups, fetchAllTasks: fetchAllTasks)
            } label: {
                LabeledContent("Backups") {
                    Text(backups.isEmpty ? "None" : "\(backups.count)")
                }
            }

            Button(role: .destructive) {
                confirmsDeleteEverything = true
            } label: {
                Text("Delete Everything")
                    .foregroundStyle(PlannerTheme.destructiveRed)
            }
            .confirmationDialog("Delete everything?", isPresented: $confirmsDeleteEverything, titleVisibility: .visible) {
                Button("Delete Everything", role: .destructive) { deleteEverything() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every task, the Inbox and repeating tasks are deleted from this iPhone. A copy is saved first and can be restored from this list. Calendar and Reminders are not touched.")
            }
        } header: {
            Text("Your Data").settingsNote()
        } footer: {
            if let backupStatus {
                Text(backupStatus).settingsNote()
            } else {
                Text("A backup is made every day, and before anything is replaced or deleted.")
                    .settingsNote()
            }
        }
    }

    private var helpSection: some View {
        Section {
            Button("How It Works") {
                showsGuide = true
            }
            Button("Show the Welcome Tour Again") {
                confirmsWelcomeAgain = true
            }
            .confirmationDialog("Show the welcome tour again?", isPresented: $confirmsWelcomeAgain, titleVisibility: .visible) {
                Button("Show the Tour") { preferences.hasCompletedOnboarding = false }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Settings closes and the first-launch steps start again. Your tasks are kept.")
            }
        } header: {
            Text("Help").settingsNote()
        } footer: {
            Text("How It Works shows the four moves again, to try on a sample day. Your own tasks are not touched.")
                .settingsNote()
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: Self.versionWords)
            NavigationLink("Privacy") { PrivacyView() }
        } header: {
            Text("About").settingsNote()
        }
    }

    // MARK: - Pieces

    /// An action with a line beneath saying what it does (MIN-12.5).
    private func described(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(PlannerTheme.inkSecondary)
        }
    }

    private var alertStatusWords: String {
        switch alertStatus {
        case .authorized, .provisional, .ephemeral: "On"
        case .denied: "Off"
        case .notDetermined: "Asked at the first alert"
        default: ""
        }
    }

    /// "1.1 (7)": the version and the build.
    static var versionWords: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private func readAlertStatus() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        alertStatus = status
    }

    private func openNotificationSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func deleteEverything() {
        do {
            try BackupExportService.deleteEverythingSafely(in: modelContext)
            backupStatus = "Deleted. The copy saved just before is the newest in Backups."
            AudioHapticEngine.shared.playCompletionFeedback()
        } catch {
            backupStatus = "Nothing was deleted: the copy could not be saved (\(error.localizedDescription))."
        }
        backups = BackupExportService.listLocalBackups()
    }

    /// Settings only needs every task to export or back up, so it reads them then instead of
    /// keeping a live query of the whole store open (and redrawing on every change).
    /// Wake-up or bedtime as a time of day. Changing one moves the daily Wake Up or Bedtime
    /// with it, so the timeline and the setting can't disagree.
    private func dayTimeBinding(_ keyPath: ReferenceWritableKeyPath<AppPreferences, Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: preferences[keyPath: keyPath] / 60 % 24,
                    minute: preferences[keyPath: keyPath] % 60,
                    second: 0,
                    of: Date()
                ) ?? Date()
            },
            set: { newValue in
                preferences[keyPath: keyPath] = DayKeyFormatter.minuteOfDay(from: newValue)
                let wake = preferences.wakeMinuteOfDay
                let sleep = DayWindow.normalizedSleepMinute(wake: wake, sleep: preferences.sleepMinuteOfDay)
                preferences.sleepMinuteOfDay = sleep
                for anchor in fetchAllTasks() where anchor.isBookendAnchor {
                    if (anchor.startMinuteOfDay ?? 0) < 720 {
                        anchor.startMinuteOfDay = wake
                    } else {
                        anchor.startMinuteOfDay = DayWindow.windDownStartMinute(wake: wake, sleep: sleep)
                    }
                }
                try? modelContext.save()
            }
        )
    }

    private func fetchAllTasks() -> [PlannerTask] {
        (try? modelContext.fetch(FetchDescriptor<PlannerTask>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    private func sync() async {
        isSyncing = true
        await onSync()
        isSyncing = false
    }

    // MARK: - Dial face

    private var dialFacePicker: some View {
        HStack(spacing: 12) {
            ForEach(DialFace.allCases, id: \.self) { face in
                let chosen = preferences.dialFace == face
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    preferences.dialFace = face
                } label: {
                    VStack(spacing: 8) {
                        MiniDayDial(date: .now, allTasks: dialTasks, diameter: 72, face: face)
                            .frame(width: 72, height: 72)
                        Text(face == .day24 ? "24 Hours" : "12 Hours")
                            .font(.subheadline)
                            .foregroundStyle(PlannerTheme.inkPrimary)
                        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(chosen ? Color.plannerAppTint : Color(.systemGray3))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(face == .day24 ? "24-hour dial" : "12-hour dial")
                .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// Settings › Backups: the restore points, newest first, each with its own Restore, and a way to
/// make one now.
private struct BackupsView: View {
    @Binding var backups: [URL]
    let fetchAllTasks: () -> [PlannerTask]

    @Environment(\.modelContext) private var modelContext
    @State private var preferences = AppPreferences.shared
    @State private var pendingRestoreURL: URL?
    @State private var backupStatus: String?

    var body: some View {
        List {
            Section {
                Button {
                    createBackupNow()
                } label: {
                    Label("Back Up Now", systemImage: "arrow.down.doc")
                }
            } footer: {
                if let backupStatus {
                    Text(backupStatus).settingsNote()
                }
            }

            if !backups.isEmpty {
                Section {
                    ForEach(backups, id: \.self) { url in
                        Button {
                            pendingRestoreURL = url
                        } label: {
                            // Restoring replaces every task, so these rows don't look like the
                            // plain action above them: ink text, with what a tap does spelled out.
                            HStack {
                                Label(BackupExportService.displayName(for: url), systemImage: "clock.arrow.circlepath")
                                    .foregroundStyle(PlannerTheme.inkPrimary)
                                Spacer()
                                Text("Restore")
                                    .foregroundStyle(PlannerTheme.destructiveRed)
                            }
                        }
                        .accessibilityHint("Restores this backup after asking for confirmation")
                        .confirmationDialog(
                            "Restore this backup?",
                            isPresented: Binding(
                                get: { pendingRestoreURL == url },
                                set: { if !$0 { pendingRestoreURL = nil } }
                            ),
                            titleVisibility: .visible
                        ) {
                            Button("Replace My Tasks", role: .destructive) {
                                restore(from: url)
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Your current tasks will be replaced by \"\(BackupExportService.displayName(for: url))\". Calendar and Reminders items are kept. A copy of your current tasks is saved first, so you can switch back from this list.")
                        }
                    }
                } header: {
                    Text("Restore").settingsNote()
                } footer: {
                    Text("Restoring replaces your current tasks. You are asked first, and a copy is kept.")
                        .settingsNote()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .navigationTitle("Backups")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { backups = BackupExportService.listLocalBackups() }
    }

    private func restore(from url: URL) {
        do {
            try BackupExportService.restoreBackupSafely(
                from: url,
                into: modelContext,
                retentionCount: preferences.backupRetentionCount
            )
            backupStatus = "Restored \"\(BackupExportService.displayName(for: url))\". Your previous tasks were saved to the list below."
            AudioHapticEngine.shared.playCompletionFeedback()
        } catch {
            backupStatus = "Couldn't restore backup: \(error.localizedDescription)"
        }
        backups = BackupExportService.listLocalBackups()
        pendingRestoreURL = nil
    }

    private func createBackupNow() {
        guard let directory = BackupExportService.backupsDirectory else {
            backupStatus = "Couldn't find the backups folder."
            return
        }
        do {
            // Always writes (overwriting today's file) so the message below is true.
            try BackupExportService.writeSnapshot(
                tasks: fetchAllTasks(),
                name: "\(BackupExportService.dailyBackupPrefix)\(DayKeyFormatter.string(from: Date()))",
                in: directory
            )
            backupStatus = "Saved a backup of your current tasks."
        } catch {
            backupStatus = "Couldn't save backup: \(error.localizedDescription)"
        }
        backups = BackupExportService.listLocalBackups()
    }
}

private extension View {
    /// Section headings and footers: the app's secondary ink, which reads at 5:1 on the canvas
    /// behind this list. The system's gray is drawn for its own background and fell under 4.5:1.
    func settingsNote() -> some View {
        foregroundStyle(PlannerTheme.inkSecondary)
    }
}
