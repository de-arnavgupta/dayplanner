import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    /// Imports calendar events and reminders; returns once they're on the timeline.
    let onSync: () async -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var preferences = AppPreferences.shared
    @State private var audioHaptics = AudioHapticEngine.shared
    @State private var exportDocument: PlannerBackupDocument?
    @State private var showExporter = false
    @State private var backups: [URL] = BackupExportService.listLocalBackups()
    @State private var statusBanner: String?
    @State private var isSyncing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set when Calendars or Reminders access was refused, so the toggle can say how to allow it.
    @State private var deniedAccessSource: String?
    @State private var pendingRestoreURL: URL?
    @State private var backupStatus: String?
    @Environment(\.floatingChromeClearance) private var floatingChromeClearance
    @State private var selectedAppIcon: String? = UIApplication.shared.alternateIconName
    @State private var isConfirmingRecolor = false

    var body: some View {
        NavigationStack {
            List {
                // Five groups, by what they are about: your day, how Planner looks, what it tells you,
                // what it imports, and your data.
                Section {
                    DatePicker("Wake-up", selection: dayTimeBinding(\.wakeMinuteOfDay), displayedComponents: .hourAndMinute)
                    DatePicker("Bedtime", selection: dayTimeBinding(\.sleepMinuteOfDay), displayedComponents: .hourAndMinute)
                    Toggle("Track Energy", isOn: $preferences.energyMonitorEnabled)
                    if preferences.energyMonitorEnabled {
                        Stepper("Daily Energy Limit: \(preferences.dailyEnergyLimit)", value: $preferences.dailyEnergyLimit, in: 30...250, step: 10)
                    }
                } header: {
                    Text("Day")
                } footer: {
                    Text(preferences.energyMonitorEnabled
                        ? "The Wake Up and Bedtime markers follow these times. You can still plan a task outside them; the app points it out. Energy adds up what a day's tasks take and give back, against your daily limit."
                        : "The Wake Up and Bedtime markers follow these times. You can still plan a task outside them; the app points it out.")
                }

                Section {
                    Picker("App Color", selection: $preferences.defaultColorToken) {
                        ForEach(TaskPaletteColor.appColorChoices) { palette in
                            Text(palette.displayName).tag(palette.rawValue)
                        }
                    }
                    // A menu picker's value is drawn by a button that keeps the tint it was made with,
                    // so each one is rebuilt when the app colour changes.
                    .id("appColor-\(preferences.defaultColorToken)")
                    Toggle("Color Tasks by Type", isOn: $preferences.taskColorsByType)
                    if preferences.taskColorsByType {
                        Button("Recolor Existing Tasks") { isConfirmingRecolor = true }
                            .confirmationDialog(
                                "Recolor your tasks by type?",
                                isPresented: $isConfirmingRecolor,
                                titleVisibility: .visible
                            ) {
                                Button("Recolor Tasks") { recolorTasksByType() }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Colors you picked yourself are replaced. Calendar items and your wake-up and bedtime keep theirs. You can undo this right after.")
                            }
                    }
                    Picker("Timeline Layout", selection: $preferences.densityMode) {
                        ForEach(TimelineDensityMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .id("layout-\(preferences.defaultColorToken)")

                    Picker("Typography", selection: $preferences.fontStyle) {
                        ForEach(AppFontStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .id("typography-\(preferences.defaultColorToken)")

                    VStack(alignment: .leading, spacing: 10) {
                        Text("App Icon")
                            .plannerText(.subheadline, weight: .medium)
                            .foregroundStyle(PlannerTheme.inkPrimary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(AlternateAppIcon.allCases) { option in
                                    let isSelected = selectedAppIcon == option.iconName
                                    Button {
                                        applyAlternateIcon(option)
                                    } label: {
                                        VStack(spacing: 6) {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(
                                                    LinearGradient(
                                                        colors: [option.topColor, option.bottomColor],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .frame(width: 48, height: 48)
                                                .overlay(
                                                    // The icon's ring of day blocks, with the chosen slot lit.
                                                    ZStack {
                                                        Circle()
                                                            .trim(from: 0.30, to: 0.96)
                                                            .stroke(option.trackColor, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [9, 8]))
                                                        Circle()
                                                            .trim(from: 0.04, to: 0.22)
                                                            .stroke(option.slotColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                                    }
                                                    .rotationEffect(.degrees(-90))
                                                    .frame(width: 24, height: 24)
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .strokeBorder(
                                                            isSelected ? TaskColorStyle(token: preferences.defaultColorToken).badgeColor : PlannerTheme.spineLine.opacity(0.6),
                                                            lineWidth: isSelected ? 2.5 : 1
                                                        )
                                                )

                                            Text(option.displayName)
                                                .plannerText(.caption2, weight: isSelected ? .bold : .medium)
                                                .foregroundStyle(isSelected ? PlannerTheme.inkPrimary : PlannerTheme.inkSecondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(option.displayName) app icon")
                                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Look")
                } footer: {
                    Text(preferences.taskColorsByType
                        ? "The app color is used for buttons and today. New tasks take their type's color, such as green for exercise and blue for work; you can still pick one in the task."
                        : "New tasks use the app color.")
                }

                Section("Alerts") {
                    Toggle("Morning Planning Reminder", isOn: $preferences.morningPlanningEnabled)
                    Toggle("Remind Me About 4+ Overdue Tasks", isOn: $preferences.overdueNudgeEnabled)
                    Toggle("Sound Effects", isOn: $audioHaptics.soundEffectsEnabled)
                    Toggle("Haptic Feedback", isOn: $audioHaptics.hapticsEnabled)
                }

                Section {
                    Toggle("Import Apple Calendar", isOn: $preferences.importCalendarsEnabled)
                        .onChange(of: preferences.importCalendarsEnabled) { _, enabled in
                            guard enabled else { return }
                            Task {
                                if await EventKitImporter.shared.requestCalendarAccess() {
                                    await sync()
                                } else {
                                    preferences.importCalendarsEnabled = false
                                    deniedAccessSource = "Calendars"
                                }
                            }
                        }

                    Toggle("Import Apple Reminders", isOn: $preferences.importRemindersEnabled)
                        .onChange(of: preferences.importRemindersEnabled) { _, enabled in
                            guard enabled else { return }
                            Task {
                                if await EventKitImporter.shared.requestRemindersAccess() {
                                    await sync()
                                } else {
                                    preferences.importRemindersEnabled = false
                                    deniedAccessSource = "Reminders"
                                }
                            }
                        }

                    Button {
                        Task {
                            await sync()
                            statusBanner = "Calendars and Reminders are up to date."
                        }
                    } label: {
                        HStack {
                            Text(isSyncing ? "Syncing\u{2026}" : "Sync Calendars & Reminders Now")
                            Spacer()
                            if isSyncing {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isSyncing)
                } header: {
                    Text("Calendars")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let deniedAccessSource {
                            Text("Access to \(deniedAccessSource) is needed to import them. Turn it on in Settings.")
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                Link("Open Settings", destination: url)
                            }
                        }
                        Text("One-way import only: external events appear on your timeline and can be hidden locally without changing your source calendars.")
                    }
                }

                Section {
                    Button("Export My Data") {
                        if let data = try? BackupExportService.makeExportData(from: fetchAllTasks()) {
                            exportDocument = PlannerBackupDocument(data: data)
                            showExporter = true
                        }
                    }

                    Button("Back Up Now") {
                        createBackupNow()
                    }

                    if !backups.isEmpty {
                        ForEach(backups, id: \.self) { url in
                            Button {
                                pendingRestoreURL = url
                            } label: {
                                // Restoring replaces every task, so these rows don't look like the plain
                                // actions above them: ink text, with what a tap does spelled out.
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
                    }

                    Button("Show the Welcome Tour Again") {
                        preferences.hasCompletedOnboarding = false
                    }
                } header: {
                    Text("Data")
                } footer: {
                    if let backupStatus {
                        Text(backupStatus)
                    } else if !backups.isEmpty {
                        Text("Restoring replaces your current tasks. You are asked first, and a copy is kept.")
                    }
                }

                if let statusBanner {
                    Section {
                        Text(statusBanner)
                            .plannerText(.caption, weight: .semibold)
                            .foregroundStyle(TaskColorStyle(token: preferences.defaultColorToken).badgeColor)
                    }
                }
            }
            .contentMargins(.bottom, floatingChromeClearance, for: .scrollContent)
            // Same warm canvas as the timeline so tabs don't jump between backgrounds.
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            .scrollDismissesKeyboard(.interactively)
            .task(id: statusBanner) {
                // A status line is news, not a setting: let it go after a few seconds.
                guard statusBanner != nil else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
                    statusBanner = nil
                }
            }
            .navigationTitle("Settings")
            // Settings opens as a sheet from the ••• menu.
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "struct-backup-\(DayKeyFormatter.string(from: Date()))"
            ) { _ in }
        }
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

    private func recolorTasksByType() {
        if TaskRecoloring.recolor(fetchAllTasks(), in: modelContext) > 0 {
            AudioHapticEngine.shared.playSelectionTick()
        }
        // Asked for here, so the timeline has no reason to offer it again.
        preferences.hasOfferedRecolor = true
    }

    private func fetchAllTasks() -> [PlannerTask] {
        (try? modelContext.fetch(FetchDescriptor<PlannerTask>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    private func sync() async {
        isSyncing = true
        await onSync()
        isSyncing = false
    }

    private func restore(from url: URL) {
        do {
            try BackupExportService.restoreBackupSafely(
                from: url,
                into: modelContext,
                retentionCount: preferences.backupRetentionCount
            )
            backupStatus = "Restored \"\(BackupExportService.displayName(for: url))\". Your previous tasks were saved to the list above."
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

    private func applyAlternateIcon(_ option: AlternateAppIcon) {
        AudioHapticEngine.shared.playSelectionTick()
        guard UIApplication.shared.supportsAlternateIcons else {
            statusBanner = "Alternate app icons are not supported on this device."
            return
        }
        UIApplication.shared.setAlternateIconName(option.iconName) { error in
            if let error {
                statusBanner = "Could not switch icon: \(error.localizedDescription)"
            } else {
                selectedAppIcon = option.iconName
                statusBanner = "Switched app icon to \(option.displayName)."
            }
        }
    }
}

private enum AlternateAppIcon: String, CaseIterable, Identifiable {
    case warmIvory
    case espressoDark
    case dustyLilac
    case sageMint
    case skyCerulean

    var id: String { rawValue }

    var iconName: String? {
        switch self {
        case .warmIvory: nil
        case .espressoDark: "EspressoDark"
        case .dustyLilac: "DustyLilac"
        case .sageMint: "SageMint"
        case .skyCerulean: "SkyCerulean"
        }
    }

    var displayName: String {
        switch self {
        case .warmIvory: "Warm Ivory"
        case .espressoDark: "Espresso"
        case .dustyLilac: "Dusty Lilac"
        case .sageMint: "Sage Mint"
        case .skyCerulean: "Sky Blue"
        }
    }

    // These follow Support/Tools/make_icons.swift, which draws the icon files.
    var topColor: Color {
        switch self {
        case .warmIvory: Color(hex: "FBF8F2")
        case .espressoDark: Color(hex: "262220")
        case .dustyLilac: Color(hex: "9D90D8")
        case .sageMint: Color(hex: "6FB592")
        case .skyCerulean: Color(hex: "5FA2E0")
        }
    }

    var bottomColor: Color {
        switch self {
        case .warmIvory: Color(hex: "EFE6DA")
        case .espressoDark: Color(hex: "151311")
        case .dustyLilac: Color(hex: "7466B8")
        case .sageMint: Color(hex: "3F8A68")
        case .skyCerulean: Color(hex: "2F6BBF")
        }
    }

    /// The other blocks of the day.
    var trackColor: Color {
        switch self {
        case .warmIvory: Color(hex: "D8CDBF")
        case .espressoDark: Color(hex: "4B443E")
        case .dustyLilac: Color(hex: "B4A9E3")
        case .sageMint: Color(hex: "93C9AD")
        case .skyCerulean: Color(hex: "8DBDEA")
        }
    }

    /// The slot the app picked.
    var slotColor: Color {
        switch self {
        case .warmIvory: Color(hex: "4E9A77")
        case .espressoDark: Color(hex: "7FC49D")
        case .dustyLilac, .sageMint, .skyCerulean: .white
        }
    }
}
