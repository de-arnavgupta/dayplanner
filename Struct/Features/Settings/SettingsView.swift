import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    let onSyncTriggered: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query private var allTasks: [PlannerTask]

    @State private var preferences = AppPreferences.shared
    @State private var audioHaptics = AudioHapticEngine.shared
    @State private var exportDocument: PlannerBackupDocument?
    @State private var showExporter = false
    @State private var backups: [URL] = BackupExportService.listLocalBackups()
    @State private var statusBanner: String?
    @State private var selectedAppIcon: String? = UIApplication.shared.alternateIconName

    var body: some View {
        NavigationStack {
            List {
                Section("Customization") {
                    Picker("Timeline Layout", selection: $preferences.densityMode) {
                        ForEach(TimelineDensityMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Picker("Typography", selection: $preferences.fontStyle) {
                        ForEach(AppFontStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    Picker("Default Accent", selection: $preferences.defaultColorToken) {
                        ForEach(TaskPaletteColor.allCases) { palette in
                            Text(palette.displayName).tag(palette.rawValue)
                        }
                    }

                    Toggle("Sound Effects", isOn: $audioHaptics.soundEffectsEnabled)
                    Toggle("Haptic Feedback", isOn: $audioHaptics.hapticsEnabled)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("App Icon")
                            .structText(.subheadline, weight: .medium)
                            .foregroundStyle(StructTheme.inkPrimary)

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
                                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                        .fill(option.pillColor)
                                                        .frame(width: 10, height: 22)
                                                        .offset(x: -8)
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .strokeBorder(
                                                            isSelected ? TaskColorStyle(token: preferences.defaultColorToken).badgeColor : StructTheme.spineLine.opacity(0.6),
                                                            lineWidth: isSelected ? 2.5 : 1
                                                        )
                                                )

                                            Text(option.displayName)
                                                .structText(.caption2, weight: isSelected ? .bold : .medium)
                                                .foregroundStyle(isSelected ? StructTheme.inkPrimary : StructTheme.inkSecondary)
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
                }

                Section("Planning & Energy") {
                    Toggle("Energy Monitor", isOn: $preferences.energyMonitorEnabled)
                    if preferences.energyMonitorEnabled {
                        Stepper("Daily Energy Limit: \(preferences.dailyEnergyLimit) pts", value: $preferences.dailyEnergyLimit, in: 30...250, step: 10)
                    }
                    Toggle("Morning Planning Reminder", isOn: $preferences.morningPlanningEnabled)
                    Toggle("Overdue Nudge (>3 unfinished)", isOn: $preferences.overdueNudgeEnabled)
                }

                Section {
                    Toggle("Import Apple Calendar", isOn: $preferences.importCalendarsEnabled)
                        .onChange(of: preferences.importCalendarsEnabled) { _, enabled in
                            if enabled {
                                Task {
                                    _ = await EventKitImporter.shared.requestCalendarAccess()
                                    onSyncTriggered()
                                }
                            }
                        }

                    Toggle("Import Apple Reminders", isOn: $preferences.importRemindersEnabled)
                        .onChange(of: preferences.importRemindersEnabled) { _, enabled in
                            if enabled {
                                Task {
                                    _ = await EventKitImporter.shared.requestRemindersAccess()
                                    onSyncTriggered()
                                }
                            }
                        }

                    Button("Sync Calendars & Reminders Now") {
                        onSyncTriggered()
                        statusBanner = "Synced external calendars & reminders."
                    }
                } header: {
                    Text("Apple Integrations")
                } footer: {
                    Text("One-way import only: external events appear on your timeline and can be hidden locally without changing your source calendars.")
                }

                Section("Backups & Data") {
                    Button("Export Data as JSON") {
                        if let data = try? BackupExportService.makeExportData(from: allTasks) {
                            exportDocument = PlannerBackupDocument(data: data)
                            showExporter = true
                        }
                    }

                    Button("Create Local Backup Now") {
                        BackupExportService.writeDailyBackupIfNeeded(tasks: allTasks, retentionCount: preferences.backupRetentionCount)
                        backups = BackupExportService.listLocalBackups()
                        statusBanner = "Saved daily backup snapshot."
                    }

                    if !backups.isEmpty {
                        ForEach(backups, id: \.self) { url in
                            Button("Restore \(url.lastPathComponent)") {
                                try? BackupExportService.restoreBackup(from: url, into: modelContext)
                                statusBanner = "Restored backup."
                            }
                        }
                    }
                }

                Section("Setup") {
                    Button("Replay Onboarding Flow") {
                        preferences.hasCompletedOnboarding = false
                    }
                }

                if let statusBanner {
                    Section {
                        Text(statusBanner)
                            .structText(.caption, weight: .semibold)
                            .foregroundStyle(TaskColorStyle(token: preferences.defaultColorToken).badgeColor)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(StructTheme.paperCanvas.ignoresSafeArea())
            .navigationTitle("Settings")
            .fileExporter(
                isPresented: $showExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "struct-backup-\(DayKeyFormatter.string(from: Date()))"
            ) { _ in }
        }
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
    case coralRose
    case sageMint
    case skyCerulean

    var id: String { rawValue }

    var iconName: String? {
        switch self {
        case .warmIvory: nil
        case .espressoDark: "EspressoDark"
        case .coralRose: "CoralRose"
        case .sageMint: "SageMint"
        case .skyCerulean: "SkyCerulean"
        }
    }

    var displayName: String {
        switch self {
        case .warmIvory: "Warm Ivory"
        case .espressoDark: "Espresso"
        case .coralRose: "Coral Rose"
        case .sageMint: "Sage Mint"
        case .skyCerulean: "Sky Blue"
        }
    }

    var topColor: Color {
        switch self {
        case .warmIvory: Color(red: 0.98, green: 0.96, blue: 0.93)
        case .espressoDark: Color(red: 0.14, green: 0.12, blue: 0.11)
        case .coralRose: Color(red: 0.94, green: 0.47, blue: 0.38)
        case .sageMint: Color(red: 0.29, green: 0.68, blue: 0.54)
        case .skyCerulean: Color(red: 0.25, green: 0.56, blue: 0.90)
        }
    }

    var bottomColor: Color {
        switch self {
        case .warmIvory: Color(red: 0.94, green: 0.90, blue: 0.85)
        case .espressoDark: Color(red: 0.09, green: 0.08, blue: 0.07)
        case .coralRose: Color(red: 0.82, green: 0.32, blue: 0.28)
        case .sageMint: Color(red: 0.19, green: 0.52, blue: 0.41)
        case .skyCerulean: Color(red: 0.16, green: 0.40, blue: 0.76)
        }
    }

    var pillColor: Color {
        switch self {
        case .warmIvory: Color(red: 0.92, green: 0.45, blue: 0.36)
        case .espressoDark: Color(red: 0.95, green: 0.50, blue: 0.40)
        case .coralRose, .sageMint, .skyCerulean: .white
        }
    }
}
