import Foundation
import SwiftData
import SwiftUI

private enum TaskScheduleMode: String, CaseIterable, Identifiable {
    case timeline = "Timeline"
    case allDay = "All-Day"
    case inbox = "Inbox"

    var id: String { rawValue }
}

struct TaskEditorSheet: View {
    let presentation: TaskEditorPresentation

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @Query private var allTasks: [PlannerTask]

    @State private var title = ""
    @State private var notes = ""
    @State private var iconName = "checklist"
    @State private var userManuallyPickedIcon = false
    @State private var colorToken = AppPreferences.shared.defaultColorToken
    @State private var customColor: Color = TaskPaletteColor.coral.baseColor

    @State private var scheduleMode: TaskScheduleMode = .timeline
    @State private var selectedDate: Date = Date()
    @State private var startTime: Date = Date()
    @State private var durationMinutes: Double = 15

    @State private var subtaskDrafts: [(id: UUID, title: String, isCompleted: Bool, startMinuteOfDay: Int?)] = []
    @State private var newSubtaskTitle = ""

    @State private var alertAtStart = true
    @State private var alertAtEnd = true
    @State private var alert5MinBefore = false
    @State private var alert15MinBefore = false

    @State private var recurrence: RecurrenceFrequency = .none
    @State private var energyImpact: EnergyImpact = .neutral

    @State private var showIconPicker = false
    @State private var showPresetEditor = false
    @State private var showRecurringDeleteDialog = false
    @State private var hasLoaded = false
    @State private var detectedParse: ParsedTaskDetails?

    private var preferences: AppPreferences { .shared }

    private var editingTask: PlannerTask? {
        guard let id = presentation.taskID else { return nil }
        return allTasks.first { $0.id == id }
    }

    var body: some View {
        let style = TaskColorStyle(token: colorToken)

        NavigationStack {
            Form {
                Section {
                    heroTitleCard(accent: style.badgeColor)
                }

                scheduleCard(accent: style.badgeColor)
                colorCard(accent: style.badgeColor)
                subtasksCard(accent: style.badgeColor)
                notesCard(accent: style.badgeColor)
                alertsAndEnergyCard(accent: style.badgeColor)

                if let existing = editingTask {
                    Section {
                        Button(role: .destructive) {
                            requestDelete(existing)
                        } label: {
                            Label(
                                existing.isExternal ? "Hide from Timeline" : "Delete Task",
                                systemImage: existing.isExternal ? "eye.slash" : "trash"
                            )
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                pinnedBottomCTA(accent: style.badgeColor)
            }
            .navigationTitle(editingTask == nil ? "New Task" : "Edit Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(StructTheme.inkSecondary)
                }

                if let existing = editingTask {
                    ToolbarItem(placement: .confirmationAction) {
                        Menu {
                            Button {
                                duplicateTask(existing)
                            } label: {
                                Label("Duplicate", systemImage: "doc.on.doc")
                            }

                            if existing.isExternal {
                                Button(role: .destructive) {
                                    existing.isHiddenLocally = true
                                    try? modelContext.save()
                                    dismiss()
                                } label: {
                                    Label("Hide from Timeline", systemImage: "eye.slash")
                                }
                            } else {
                                Button(role: .destructive) {
                                    requestDelete(existing)
                                } label: {
                                    Label("Delete Task", systemImage: "trash")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(StructTheme.inkSecondary)
                        }
                    }
                }
            }
            .sheet(isPresented: $showIconPicker) {
                IconPickerSheet(
                    selectedSymbol: Binding(
                        get: { iconName },
                        set: { newIcon in
                            iconName = newIcon
                            userManuallyPickedIcon = true
                        }
                    ),
                    accentColor: style.badgeColor
                )
            }
            .alert("Duration Presets", isPresented: $showPresetEditor) {
                Button("Standard (15, 30, 45, 60, 90, 120)") {
                    preferences.durationPresets = [15, 30, 45, 60, 90, 120]
                }
                Button("Pomodoro (10, 25, 50, 75, 100)") {
                    preferences.durationPresets = [10, 25, 50, 75, 100]
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Choose quick duration chips shown inside the task editor.")
            }
            .onAppear {
                loadInitialValuesIfNeeded()
            }
            .onChange(of: title) { _, newValue in
                if !userManuallyPickedIcon && editingTask == nil {
                    iconName = IconSuggestionEngine.suggestSymbol(for: newValue)
                }
                if editingTask == nil {
                    detectedParse = TaskTitleParser.parse(newValue)
                } else {
                    detectedParse = nil
                }
            }
            .confirmationDialog(
                "Delete Recurring Task",
                isPresented: $showRecurringDeleteDialog,
                titleVisibility: .visible
            ) {
                if let existing = editingTask {
                    Button("Delete This Occurrence Only", role: .destructive) {
                        let key = DayKeyFormatter.string(from: selectedDate)
                        if !existing.excludedDayKeys.contains(key) {
                            existing.excludedDayKeys.append(key)
                        }
                        try? modelContext.save()
                        AudioHapticEngine.shared.playCompletionFeedback()
                        dismiss()
                    }
                    Button("Delete All Future Occurrences", role: .destructive) {
                        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: selectedDate) {
                            existing.recurrenceEndDayKey = DayKeyFormatter.string(from: yesterday)
                        }
                        try? modelContext.save()
                        AudioHapticEngine.shared.playCompletionFeedback()
                        dismiss()
                    }
                    Button("Delete Entire Series", role: .destructive) {
                        modelContext.delete(existing)
                        try? modelContext.save()
                        AudioHapticEngine.shared.playCompletionFeedback()
                        dismiss()
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
    }

    private func heroTitleCard(accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    showIconPicker = true
                } label: {
                    ZStack {
                        Circle()
                            .fill(accent)
                            .frame(width: 52, height: 52)
                        Image(systemName: iconName)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose task icon")

                VStack(alignment: .leading, spacing: 4) {
                    TextField("Task name", text: $title)
                        .structText(.title3, weight: .semibold)
                        .foregroundStyle(StructTheme.inkPrimary)
                        .submitLabel(.done)

                    Text(userManuallyPickedIcon ? "Tap icon to change" : "Auto-suggested icon · tap to browse")
                        .structText(.caption2)
                        .foregroundStyle(StructTheme.inkSecondary)
                }
            }

            if let parsed = detectedParse, parsed.hasAnyMatch {
                Button {
                    applyParsedDetails(parsed)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "wand.and.stars")
                        Text(nlpSummaryText(for: parsed))
                        Spacer(minLength: 0)
                        Text("Apply")
                            .fontWeight(.semibold)
                    }
                    .font(.caption)
                }
                .nativeSecondaryButton()
                .controlSize(.small)
                .tint(accent)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(StructMotion.snappy, value: detectedParse)
    }

    private func pinnedBottomCTA(accent: Color) -> some View {
        let isEmptyTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button {
            saveAndDismiss()
        } label: {
            Text(editingTask == nil ? "Create Task" : "Update Task")
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
        .nativeProminentButton(tint: accent)
        .controlSize(.large)
        .disabled(isEmptyTitle)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func nlpSummaryText(for parsed: ParsedTaskDetails) -> String {
        var parts: [String] = []
        if let offset = parsed.dayOffset {
            parts.append(offset == 0 ? "Today" : "Tomorrow")
        }
        if let minute = parsed.startMinute {
            parts.append(DayKeyFormatter.formatTime(minuteOfDay: minute))
        }
        if let duration = parsed.durationMinutes {
            parts.append(DayKeyFormatter.formatDuration(minutes: duration))
        }
        return parts.joined(separator: " · ")
    }

    private func applyParsedDetails(_ parsed: ParsedTaskDetails) {
        AudioHapticEngine.shared.playSelectionTick()
        title = parsed.cleanedTitle
        if let offset = parsed.dayOffset,
           let newDate = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date())) {
            selectedDate = newDate
        }
        if let minute = parsed.startMinute {
            startTime = Self.dateForMinute(minute)
            scheduleMode = .timeline
        }
        if let duration = parsed.durationMinutes {
            durationMinutes = Double(duration)
        }
        detectedParse = nil
    }

    private func scheduleCard(accent: Color) -> some View {
        Section("Schedule") {
            Picker("Schedule", selection: $scheduleMode) {
                ForEach(TaskScheduleMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if scheduleMode != .inbox {
                DatePicker("Date", selection: $selectedDate, displayedComponents: .date)
            }

            if scheduleMode == .timeline {
                DatePicker("Starts", selection: $startTime, displayedComponents: .hourAndMinute)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Duration")
                        Spacer()
                        Text(DayKeyFormatter.formatDuration(minutes: Int(durationMinutes)))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .foregroundStyle(accent)

                        Button {
                            showPresetEditor = true
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Customize duration presets")
                    }

                    Slider(value: $durationMinutes, in: 5...240, step: 5)
                        .tint(accent)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(preferences.durationPresets, id: \.self) { preset in
                                let selected = Int(durationMinutes) == preset
                                if selected {
                                    Button(DayKeyFormatter.formatDuration(minutes: preset)) {
                                        AudioHapticEngine.shared.playSelectionTick()
                                        durationMinutes = Double(preset)
                                    }
                                    .nativeProminentButton(tint: accent)
                                    .controlSize(.small)
                                } else {
                                    Button(DayKeyFormatter.formatDuration(minutes: preset)) {
                                        AudioHapticEngine.shared.playSelectionTick()
                                        durationMinutes = Double(preset)
                                    }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }

            if scheduleMode != .inbox {
                Picker("Repeat", selection: $recurrence) {
                    ForEach(RecurrenceFrequency.allCases) { freq in
                        Text(Self.shortRepeatLabel(for: freq)).tag(freq)
                    }
                }
            }
        }
    }

    private func colorCard(accent: Color) -> some View {
        Section("Color") {
            HStack {
                ColorPicker("Custom Color", selection: $customColor, supportsOpacity: false)
                    .onChange(of: customColor) { _, newColor in
                        let hex = newColor.toHexString()
                        colorToken = hex
                    }

                Button("Save Preset") {
                    let hex = customColor.toHexString()
                    var current = preferences.savedCustomHexColors
                    if !current.contains(hex) {
                        current.insert(hex, at: 0)
                        preferences.savedCustomHexColors = current
                    }
                    AudioHapticEngine.shared.playSelectionTick()
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(accent)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(TaskPaletteColor.allCases) { palette in
                        colorSwatchButton(token: palette.rawValue, color: palette.baseColor)
                    }
                    ForEach(preferences.savedCustomHexColors, id: \.self) { hex in
                        colorSwatchButton(token: hex, color: Color(hex: hex))
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func colorSwatchButton(token: String, color: Color) -> some View {
        let selected = colorToken.caseInsensitiveCompare(token) == .orderedSame
        return Button {
            AudioHapticEngine.shared.playSelectionTick()
            colorToken = token
            customColor = color
        } label: {
            Circle()
                .fill(color)
                .frame(width: 34, height: 34)
                .overlay {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private func subtasksCard(accent: Color) -> some View {
        Section("Subtasks") {
            ForEach(Array(subtaskDrafts.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 10) {
                    Button {
                        subtaskDrafts[index].isCompleted.toggle()
                        AudioHapticEngine.shared.playSubtaskToggleFeedback()
                    } label: {
                        Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.isCompleted ? accent : Color(uiColor: .tertiaryLabel))
                    }
                    .buttonStyle(.plain)

                    TextField("Subtask", text: Binding(
                        get: { subtaskDrafts[index].title },
                        set: { subtaskDrafts[index].title = $0 }
                    ))

                    Button {
                        subtaskDrafts.remove(at: index)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                TextField("Add a step…", text: $newSubtaskTitle)
                    .onSubmit { appendNewSubtask() }

                Button {
                    appendNewSubtask()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func notesCard(accent: Color) -> some View {
        let detectedLinks = extractURLs(from: notes)
        return Section("Notes & Links") {
            TextEditor(text: $notes)
                .frame(minHeight: 74)

            if !detectedLinks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(detectedLinks, id: \.self) { url in
                            Link(destination: url) {
                                Label(url.host ?? url.absoluteString, systemImage: "link")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .tint(accent)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func alertsAndEnergyCard(accent: Color) -> some View {
        if scheduleMode == .timeline {
            Section("Alerts") {
                Toggle("At Start", isOn: $alertAtStart).tint(accent)
                Toggle("At End (Time's Up)", isOn: $alertAtEnd).tint(accent)
                Toggle("5 minutes before", isOn: $alert5MinBefore).tint(accent)
                Toggle("15 minutes before", isOn: $alert15MinBefore).tint(accent)
            }
        }

        if preferences.energyMonitorEnabled {
            Section("Energy Monitor Impact") {
                if scheduleMode != .timeline {
                    Text("Energy Points apply only to timed daily tasks.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Impact", selection: $energyImpact) {
                        ForEach(EnergyImpact.allCases) { impact in
                            Text("\(impact.displayName) (\(impact.shortLabel))").tag(impact)
                        }
                    }
                }
            }
        }
    }

    private func loadInitialValuesIfNeeded() {
        guard !hasLoaded else { return }
        hasLoaded = true

        if let existing = editingTask {
            title = existing.title
            notes = existing.notes
            iconName = existing.iconName
            userManuallyPickedIcon = true
            colorToken = existing.colorToken
            customColor = TaskColorStyle(token: existing.colorToken).badgeColor

            if existing.isInbox {
                scheduleMode = .inbox
            } else if existing.isAllDay {
                scheduleMode = .allDay
                selectedDate = DayKeyFormatter.date(from: existing.dayKey ?? "") ?? Date()
            } else {
                scheduleMode = .timeline
                selectedDate = DayKeyFormatter.date(from: existing.dayKey ?? "") ?? Date()
                startTime = Self.dateForMinute(existing.startMinuteOfDay ?? 540)
            }

            durationMinutes = Double(existing.durationMinutes)
            subtaskDrafts = existing.sortedSubtasks.map { ($0.id, $0.title, $0.isCompleted, $0.startMinuteOfDay) }
            alertAtStart = existing.alertOffsets.contains(0)
            alertAtEnd = existing.alertAtEnd
            alert5MinBefore = existing.alertOffsets.contains(-5)
            alert15MinBefore = existing.alertOffsets.contains(-15)
            recurrence = existing.recurrence
            energyImpact = existing.energyImpact
        } else {
            if presentation.prefilledInbox {
                scheduleMode = .inbox
            } else if presentation.prefilledAllDay {
                scheduleMode = .allDay
                selectedDate = DayKeyFormatter.date(from: presentation.prefilledDayKey ?? "") ?? Date()
            } else {
                scheduleMode = .timeline
                selectedDate = DayKeyFormatter.date(from: presentation.prefilledDayKey ?? "") ?? Date()
                let startMin = presentation.prefilledStartMinute ?? TimelineLayoutEngine.snap(minute: DayKeyFormatter.minuteOfDay(from: Date()))
                startTime = Self.dateForMinute(startMin)
                durationMinutes = Double(max(5, presentation.prefilledDuration))
            }
        }
    }

    private func appendNewSubtask() {
        let trimmed = newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        subtaskDrafts.append((UUID(), trimmed, false, nil))
        newSubtaskTitle = ""
        AudioHapticEngine.shared.playSelectionTick()
    }

    private func saveAndDismiss() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }

        var offsets: [Int] = []
        if alertAtStart { offsets.append(0) }
        if alert5MinBefore { offsets.append(-5) }
        if alert15MinBefore { offsets.append(-15) }

        let targetDayKey: String? = scheduleMode == .inbox ? nil : DayKeyFormatter.string(from: selectedDate)
        let targetStartMinute: Int? = scheduleMode == .timeline ? DayKeyFormatter.minuteOfDay(from: startTime) : nil
        let targetAllDay = scheduleMode == .allDay

        let task = editingTask ?? PlannerTask(title: trimmedTitle)
        task.title = trimmedTitle
        task.notes = notes
        task.iconName = iconName
        task.colorToken = colorToken
        task.dayKey = targetDayKey
        task.startMinuteOfDay = targetStartMinute
        task.isAllDay = targetAllDay
        task.durationMinutes = Int(durationMinutes)
        task.recurrence = scheduleMode == .inbox ? .none : recurrence
        task.energyImpact = scheduleMode == .timeline ? energyImpact : .neutral
        task.alertOffsets = offsets
        task.alertAtEnd = scheduleMode == .timeline ? alertAtEnd : false

        // Sync subtasks cleanly
        for existingSub in task.subtasks {
            modelContext.delete(existingSub)
        }
        task.subtasks = []
        for (idx, draft) in subtaskDrafts.enumerated() where !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let sub = TaskSubtask(
                id: draft.id,
                title: draft.title,
                isCompleted: draft.isCompleted,
                sortOrder: idx,
                startMinuteOfDay: draft.startMinuteOfDay
            )
            task.subtasks.append(sub)
        }

        if editingTask == nil {
            modelContext.insert(task)
        }
        try? modelContext.save()
        AudioHapticEngine.shared.playCompletionFeedback()
        dismiss()
    }

    private func duplicateTask(_ source: PlannerTask) {
        let copy = PlannerTask(
            title: "\(source.title) Copy",
            notes: source.notes,
            iconName: source.iconName,
            colorToken: source.colorToken,
            dayKey: source.dayKey,
            startMinuteOfDay: source.startMinuteOfDay.map { min(1425, $0 + source.durationMinutes) },
            durationMinutes: source.durationMinutes,
            isAllDay: source.isAllDay,
            recurrence: .none,
            energyImpact: source.energyImpact,
            alertOffsets: source.alertOffsets,
            alertAtEnd: source.alertAtEnd
        )
        for sub in source.sortedSubtasks {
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
        try? modelContext.save()
        AudioHapticEngine.shared.playCompletionFeedback()
        dismiss()
    }

    private func extractURLs(from text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, options: [], range: range).compactMap(\.url)
    }

    private func deleteActionCard(for existing: PlannerTask) -> some View {
        Button(role: .destructive) {
            requestDelete(existing)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: existing.isExternal ? "eye.slash" : "trash.fill")
                    .font(.system(size: 14, weight: .semibold))
                Text(existing.isExternal ? "Hide from Timeline" : "Delete Task")
                    .structText(.subheadline, weight: .bold)
            }
            .foregroundStyle(StructTheme.destructiveRed)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                StructTheme.destructiveRed.opacity(colorScheme == .dark ? 0.16 : 0.10),
                in: .rect(cornerRadius: 18, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(StructTheme.destructiveRed.opacity(0.28), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func requestDelete(_ existing: PlannerTask) {
        if existing.isExternal {
            existing.isHiddenLocally = true
            try? modelContext.save()
            AudioHapticEngine.shared.playCompletionFeedback()
            dismiss()
        } else if existing.recurrence != .none {
            showRecurringDeleteDialog = true
        } else {
            modelContext.delete(existing)
            try? modelContext.save()
            AudioHapticEngine.shared.playCompletionFeedback()
            dismiss()
        }
    }

    private static func shortRepeatLabel(for freq: RecurrenceFrequency) -> String {
        switch freq {
        case .none: "Once"
        case .daily: "Every Day"
        case .weekdays: "Weekdays"
        case .weekends: "Weekends"
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        }
    }

    private static func dateForMinute(_ minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = minute / 60
        comps.minute = minute % 60
        return Calendar.current.date(from: comps) ?? Date()
    }
}
