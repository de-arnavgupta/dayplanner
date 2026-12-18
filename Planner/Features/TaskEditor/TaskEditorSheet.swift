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
    /// Called after a save with the day the task landed on (nil for the Inbox), so the timeline can follow it.
    var onSaved: ((_ dayKey: String?) -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Just the task being edited (or nothing, for a new one), not every task in the store.
    @Query private var editingTasks: [PlannerTask]

    init(presentation: TaskEditorPresentation, onSaved: ((_ dayKey: String?) -> Void)? = nil) {
        self.presentation = presentation
        self.onSaved = onSaved
        if let taskID = presentation.taskID {
            _editingTasks = Query(filter: #Predicate<PlannerTask> { $0.id == taskID })
        } else {
            _editingTasks = Query(filter: #Predicate<PlannerTask> { _ in false })
        }
    }

    @State private var title = ""
    @State private var notes = ""
    @State private var iconName = "checklist"
    @State private var userManuallyPickedIcon = false
    /// Once the user picks a colour, retyping the title no longer changes it.
    @State private var userManuallyPickedColor = false
    @State private var userManuallyPickedEnergy = false
    /// Tasks on the same day this one can go inside, for the More menu's Move Into.
    @State private var nestCandidates: [NestTarget] = []
    @State private var colorToken = AppPreferences.shared.defaultColorToken
    @State private var customColor: Color = TaskPaletteColor.appDefault.baseColor

    @State private var scheduleMode: TaskScheduleMode = .timeline
    @State private var selectedDate: Date = Date()
    /// A repeating task opened from one of its days: that day, and the day the series starts.
    /// The editor shows and acts on the day it was opened on (Done, Delete This Occurrence, Focus);
    /// saving keeps the series' start, moved by as many days as the date was changed.
    @State private var openedOccurrence: (dayKey: String, seriesStartKey: String)?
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
    @State private var showColorTray = false
    @State private var showTimeEditor = false
    @State private var showAlertsTray = false
    /// The slider's top end: 4 hours, or longer if the task already is, so loading doesn't clamp it.
    @State private var showRecurringDeleteDialog = false
    @State private var showDeleteConfirmation = false
    @State private var showFocusCover = false
    @State private var hasLoaded = false
    /// Done-ness is part of the draft like every other field: Cancel undoes it, Done saves it.
    @State private var isCompletedDraft = false
    @State private var detectedParse: ParsedTaskDetails?
    /// The parse the person waved away with ×. A different parse (after more typing) shows again.
    @State private var dismissedParse: ParsedTaskDetails?
    /// One focus state for every field, so the keyboard's Done can release any of them.
    enum EditorField: Hashable {
        case title, newSubtask, subtask(UUID), notes
    }
    @FocusState private var focusedField: EditorField?
    /// Snapshot of the draft right after loading, to tell whether Cancel would throw edits away.
    @State private var initialDraftSignature = ""
    @State private var showDiscardConfirmation = false

    @State private var bannerHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0

    /// Room for the sheet's own bar and grabber above the banner, and the home indicator below.
    private static let sheetChromeHeight: CGFloat = 96

    private var fittedDetents: Set<PresentationDetent> {
        guard bannerHeight > 0, contentHeight > 0 else { return [.medium, .large] }
        return [.height(bannerHeight + contentHeight + Self.sheetChromeHeight), .large]
    }

    private var preferences: AppPreferences { .shared }

    private var editingTask: PlannerTask? {
        editingTasks.first
    }

    var body: some View {
        let style = TaskColorStyle(token: colorToken)

        NavigationStack {
        VStack(spacing: 0) {
            coloredHeaderBanner(accent: style.badgeColor)

            ScrollView {
                VStack(spacing: 14) {
                    if let parsed = pendingParse {
                        nlpBanner(parsed: parsed, accent: style.badgeColor)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }

                    if showColorTray {
                        colorTrayCard(accent: style.badgeColor)
                    }

                    // Only for a block under way or about to start today.
                    if editingTask != nil && scheduleMode == .timeline && FocusTimerView.isFocusable(
                        startMinute: DayKeyFormatter.minuteOfDay(from: startTime),
                        durationMinutes: Int(durationMinutes),
                        isToday: Calendar.current.isDateInToday(selectedDate),
                        nowSecond: DayKeyFormatter.secondOfDay(from: Date())
                    ) {
                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            showFocusCover = true
                        } label: {
                            Label("Focus Now", systemImage: "scope")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(style.badgeColor.readable(against: PlannerTheme.elevatedSurface))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    scheduleGroupCard(accent: style.badgeColor)

                    quickOptionPills(accent: style.badgeColor)

                    subtasksAndNotesCard(accent: style.badgeColor)

                    if let existing = editingTask {
                        // Duplicate and Move Into sit here, beside Delete, rather than in a ••• menu
                        // that usually held one item and opened over Cancel (B28).
                        moreActions(for: existing)

                        Button(role: .destructive) {
                            requestDelete(existing)
                        } label: {
                            Label(
                                existing.isExternal ? "Hide from Timeline" : "Delete Task",
                                systemImage: existing.isExternal ? "eye.slash" : "trash"
                            )
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(PlannerTheme.destructiveRed)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        // The questions open from the button that asked them, not the top of the
                        // sheet (B29).
                        .confirmationDialog(
                            "Delete this task?",
                            isPresented: $showDeleteConfirmation,
                            titleVisibility: .visible
                        ) {
                            Button("Delete Task", role: .destructive) {
                                UndoCenter.shared.record("Deleted \(existing.title)", before: [existing])
                                modelContext.delete(existing)
                                try? modelContext.save()
                                AudioHapticEngine.shared.playDeleteFeedback()
                                dismiss()
                            }
                            Button("Cancel", role: .cancel) {}
                        }
                        .recurringDeleteDialog(
                            isPresented: $showRecurringDeleteDialog,
                            task: existing,
                            on: selectedDate
                        ) {
                            dismiss()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 24)
                .animation(reduceMotion ? .easeInOut(duration: 0.16) : PlannerMotion.snappy, value: pendingParse)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            // Swipe the content down to put the keyboard away, as in Mail and Notes.
            .scrollDismissesKeyboard(.interactively)
            .background(PlannerTheme.paperCanvas)
        }
        .background(PlannerTheme.paperCanvas.ignoresSafeArea())
        // Standard sheet bar: Cancel / Add (or Done), drawn on the task's colour so the band runs to the top.
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { editorToolbar }
        // The sheet opens as tall as the task needs, not at a fixed half screen that cut the form
        // off; pull up for the full screen. (With the keyboard up the system uses the full height.)
        .presentationDetents(fittedDetents)
        }
        .interactiveDismissDisabled(hasUnsavedChanges)
        .confirmationDialog(
            "Discard your changes?",
            isPresented: $showDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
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
            .tint(style.badgeColor)
        }
        .fullScreenCover(isPresented: $showFocusCover) {
            if let existing = editingTask {
                FocusTimerView(task: existing, dayKey: DayKeyFormatter.string(from: selectedDate))
            }
        }
        .onAppear {
            loadInitialValuesIfNeeded()
            if let editingTask { loadNestCandidates(for: editingTask) }
            // Snapshot straight after loading, so only real edits count. The colour onChange can't
            // move it: loading sets customColor from the same token, so the hex already matches.
            initialDraftSignature = draftSignature
            // New tasks start with the keyboard up on the title, like a quick-capture field.
            // Focusing here (not after a delay) means the first keystrokes land.
            if editingTask == nil { focusedField = .title }
        }
        .onChange(of: title) { _, newValue in
            if !userManuallyPickedIcon && editingTask == nil {
                iconName = IconSuggestionEngine.suggestSymbol(for: newValue)
            }
            if !userManuallyPickedColor && editingTask == nil {
                suggestColor(for: newValue)
            }
            if !userManuallyPickedEnergy && editingTask == nil {
                energyImpact = preferences.energyImpact(forNewTaskTitled: newValue)
            }
            if editingTask == nil {
                detectedParse = TaskTitleParser.parse(newValue)
            } else {
                detectedParse = nil
            }
        }
    }

    // MARK: - Colored Top Header Banner

    private func coloredHeaderBanner(accent: Color) -> some View {
        let headerTextColor: Color = colorScheme == .dark ? Color(red: 0.08, green: 0.07, blue: 0.07) : Color(red: 0.12, green: 0.10, blue: 0.10)
        let captionTextColor = headerTextColor.opacity(0.68)

        // One row: icon, title, colour, done. The second row of buttons it used to carry took a
        // fifth of the sheet.
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    showIconPicker = true
                } label: {
                    Capsule()
                        .fill(Color.black.opacity(0.18))
                        .frame(width: 40, height: 50)
                        .overlay {
                            Image(systemName: iconName)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                                // The replace effect only runs inside an animation; typing a title
                                // that changes the icon isn't one on its own.
                                .animation(reduceMotion ? nil : PlannerMotion.snappy, value: iconName)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose task icon")

                VStack(alignment: .leading, spacing: 2) {
                    Text(headerScheduleSubtitle)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(captionTextColor)

                    TextField(
                        "",
                        text: $title,
                        prompt: Text("New Task").foregroundStyle(captionTextColor)
                    )
                    .font(.title3.weight(.bold))
                    .foregroundStyle(headerTextColor)
                    .submitLabel(.done)
                    .focused($focusedField, equals: .title)
                    // Ink cursor on the task-colour band, not system blue.
                    .tint(headerTextColor)
                }

                // The task's colour: opens the swatches under the banner.
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
                        showColorTray.toggle()
                    }
                } label: {
                    Image(systemName: "paintpalette.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.black.opacity(showColorTray ? 0.45 : 0.22), in: .circle)
                        .frame(minWidth: 40, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose task color")
                .accessibilityAddTraits(showColorTray ? .isSelected : [])

                if editingTask != nil {
                    let completed = isCompletedDraft
                    Button {
                        isCompletedDraft.toggle()
                        if isCompletedDraft {
                            AudioHapticEngine.shared.playCompletionFeedback()
                        } else {
                            AudioHapticEngine.shared.playSelectionTick()
                        }
                    } label: {
                        Circle()
                            .strokeBorder(headerTextColor.opacity(0.65), lineWidth: 1.8)
                            .background(Circle().fill(completed ? headerTextColor : Color.clear))
                            .frame(width: 26, height: 26)
                            .overlay {
                                if completed {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(accent)
                                }
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(completed ? "Mark incomplete" : "Mark complete")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 2)
        .padding(.bottom, 12)
        .background(accent.opacity(colorScheme == .dark ? 0.90 : 0.95), ignoresSafeAreaEdges: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bannerHeight = $0 }
    }

    private var headerScheduleSubtitle: String {
        // While a parse is pending, preview what Add will save.
        if let parsed = pendingParse {
            var parts: [String] = []
            if let offset = parsed.dayOffset {
                parts.append(offset == 1 ? "Tomorrow" : "Today")
            }
            let startMin = parsed.startMinute ?? DayKeyFormatter.minuteOfDay(from: startTime)
            let duration = parsed.durationMinutes ?? Int(durationMinutes)
            let endMin = min(1440, startMin + duration)
            parts.append("\(DayKeyFormatter.formatTime(minuteOfDay: startMin))–\(DayKeyFormatter.formatTime(minuteOfDay: endMin)) (\(DayKeyFormatter.formatDuration(minutes: duration)))")
            return parts.joined(separator: " · ")
        }
        switch scheduleMode {
        case .inbox:
            return "Inbox · Unscheduled"
        case .allDay:
            return "\(selectedDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · All-Day"
        case .timeline:
            let startMin = DayKeyFormatter.minuteOfDay(from: startTime)
            let endMin = min(1440, startMin + Int(durationMinutes))
            return "\(DayKeyFormatter.formatTime(minuteOfDay: startMin))–\(DayKeyFormatter.formatTime(minuteOfDay: endMin)) (\(DayKeyFormatter.formatDuration(minutes: Int(durationMinutes))))"
        }
    }

    // MARK: - NLP Suggestion Chip

    /// The times found in a new task's title that Add will use, unless dismissed.
    private var pendingParse: ParsedTaskDetails? {
        guard editingTask == nil, let parsed = detectedParse, parsed.hasAnyMatch, parsed != dismissedParse else { return nil }
        return parsed
    }

    /// Shows what was read from the title. Add uses it as is; Apply just shows it in the form first,
    /// and × keeps the title exactly as typed.
    private func nlpBanner(parsed: ParsedTaskDetails, accent: Color) -> some View {
        HStack(spacing: 8) {
            Button {
                applyParsedDetails(parsed)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(accent)
                    Text(nlpSummaryText(for: parsed))
                        .foregroundStyle(PlannerTheme.inkPrimary)
                    Spacer(minLength: 0)
                    Text("Apply")
                        .fontWeight(.bold)
                        .foregroundStyle(accent)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button {
                AudioHapticEngine.shared.playSelectionTick()
                dismissedParse = parsed
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ignore detected time")
        }
        .font(.caption.weight(.semibold))
        .padding(.leading, 14)
        .frame(minHeight: 44)
        .background(accent.opacity(0.18), in: .rect(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(accent.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Color Tray

    private func colorTrayCard(accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Task Color")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PlannerTheme.inkPrimary)
                Spacer()
                ColorPicker("", selection: $customColor, supportsOpacity: false)
                    .labelsHidden()
                    .onChange(of: customColor) { _, newColor in
                        // Only a genuinely new custom color replaces the token; re-syncing the picker
                        // to a palette swatch must keep the named token (e.g. "sage").
                        let hex = newColor.toHexString()
                        if hex.caseInsensitiveCompare(TaskColorStyle(token: colorToken).hex) != .orderedSame {
                            colorToken = hex
                            userManuallyPickedColor = true
                        }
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
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func colorSwatchButton(token: String, color: Color) -> some View {
        let selected = colorToken.caseInsensitiveCompare(token) == .orderedSame
        return Button {
            AudioHapticEngine.shared.playSelectionTick()
            userManuallyPickedColor = true
            colorToken = token
            customColor = Color(hex: TaskColorStyle(token: token).hex)
        } label: {
            Circle()
                .fill(color)
                .frame(width: 32, height: 32)
                .overlay {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Schedule Card

    private func scheduleGroupCard(accent: Color) -> some View {
        VStack(spacing: 0) {
            Picker("Schedule", selection: $scheduleMode) {
                ForEach(TaskScheduleMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(12)

            if scheduleMode != .inbox {
                Divider().overlay(PlannerTheme.spineLine.opacity(0.6))

                HStack(spacing: 10) {
                    Image(systemName: "calendar")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(width: 24)
                    DatePicker("Date", selection: $selectedDate, displayedComponents: .date)
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            if scheduleMode == .timeline {
                Divider().overlay(PlannerTheme.spineLine.opacity(0.6))

                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
                        showTimeEditor.toggle()
                    }
                } label: {
                    let startMin = DayKeyFormatter.minuteOfDay(from: startTime)
                    let endMin = min(1440, startMin + Int(durationMinutes))
                    HStack(spacing: 10) {
                        Image(systemName: "clock.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(width: 24)

                        Text("\(DayKeyFormatter.formatTime(minuteOfDay: startMin))–\(DayKeyFormatter.formatTime(minuteOfDay: endMin))")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(PlannerTheme.inkPrimary)

                        Spacer()

                        HStack(spacing: 4) {
                            Text(DayKeyFormatter.formatDuration(minutes: Int(durationMinutes)))
                                .font(.subheadline.weight(.medium).monospacedDigit())
                            Image(systemName: showTimeEditor ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(PlannerTheme.inkSecondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showTimeEditor {
                    VStack(spacing: 12) {
                        DatePicker("Start Time", selection: $startTime, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.compact)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(PlannerTheme.inkSecondary)

                        HStack {
                            Text("Duration")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PlannerTheme.inkSecondary)
                            Spacer()
                            Menu {
                                Picker("Duration Chips", selection: durationPresetBinding) {
                                    Text("Standard · 15 to 120 min").tag([15, 30, 45, 60, 90, 120])
                                    Text("Pomodoro · 10 to 100 min").tag([10, 25, 50, 75, 100])
                                }
                                .pickerStyle(.inline)
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .foregroundStyle(PlannerTheme.inkSecondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(.rect)
                            }
                            .accessibilityLabel("Duration chips")
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(preferences.durationPresets, id: \.self) { preset in
                                    let selected = Int(durationMinutes) == preset
                                    if selected {
                                        Button(DayKeyFormatter.formatDuration(minutes: preset)) {
                                            AudioHapticEngine.shared.playSelectionTick()
                                            durationMinutes = Double(preset)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .buttonBorderShape(.capsule)
                                        .tint(accent)
                                        .controlSize(.small)
                                        .accessibilityAddTraits(.isSelected)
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

                        // The chips cover the common lengths; this sets any other, 5 minutes at a time.
                        Stepper(value: $durationMinutes, in: 5...720, step: 5) {
                            Text("Custom: \(DayKeyFormatter.formatDuration(minutes: Int(durationMinutes)))")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(PlannerTheme.inkPrimary)
                                .monospacedDigit()
                        }
                        .plannerFeedback(trigger: durationMinutes)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }

                Divider().overlay(PlannerTheme.spineLine.opacity(0.6))

                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
                        showAlertsTray.toggle()
                    }
                } label: {
                    let count = (alertAtStart ? 1 : 0) + (alertAtEnd ? 1 : 0) + (alert5MinBefore ? 1 : 0) + (alert15MinBefore ? 1 : 0)
                    HStack(spacing: 10) {
                        Image(systemName: "bell.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(width: 24)
                        Text("^[\(count) Alert](inflect: true)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(PlannerTheme.inkPrimary)
                        Spacer()
                        HStack(spacing: 4) {
                            Text(count > 0 ? "Nudge" : "Off")
                                .font(.subheadline)
                            Image(systemName: showAlertsTray ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(PlannerTheme.inkSecondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showAlertsTray {
                    VStack(spacing: 6) {
                        Toggle("At Start", isOn: $alertAtStart).tint(accent)
                        Toggle("At End (Time's Up)", isOn: $alertAtEnd).tint(accent)
                        Toggle("5 minutes before", isOn: $alert5MinBefore).tint(accent)
                        Toggle("15 minutes before", isOn: $alert15MinBefore).tint(accent)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }
        }
        .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Repeat & Energy Quick Option Pills

    private var durationPresetBinding: Binding<[Int]> {
        Binding(
            get: { preferences.durationPresets },
            set: { presets in
                AudioHapticEngine.shared.playSelectionTick()
                preferences.durationPresets = presets
            }
        )
    }

    private func quickOptionPills(accent: Color) -> some View {
        HStack(spacing: 10) {
            if scheduleMode != .inbox {
                Menu {
                    Picker("Repeat", selection: $recurrence) {
                        ForEach(RecurrenceFrequency.allCases) { freq in
                            Text(Self.shortRepeatLabel(for: freq)).tag(freq)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "repeat")
                        // Always say the current choice, so you can tell without opening the menu.
                        Text(recurrence == .none ? "Repeat: Never" : Self.shortRepeatLabel(for: recurrence))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(recurrence == .none ? PlannerTheme.inkSecondary : accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 14, style: .continuous))
                }
            }

            if preferences.energyMonitorEnabled && scheduleMode == .timeline {
                Menu {
                    Picker("Energy", selection: Binding(
                        get: { energyImpact },
                        set: { newValue in
                            energyImpact = newValue
                            // A level picked by hand stays; the title no longer changes it.
                            userManuallyPickedEnergy = true
                        }
                    )) {
                        ForEach(EnergyImpact.allCases) { impact in
                            Text(impact.menuLabel).tag(impact)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                        Text(energyImpact == .neutral ? "Energy: Neutral" : "Energy \(energyImpact.shortLabel)")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(energyImpact == .neutral ? PlannerTheme.inkSecondary : accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .plannerFeedback(trigger: recurrence)
        .plannerFeedback(trigger: energyImpact)
    }

    // MARK: - Subtasks & Notes Card

    private func subtasksAndNotesCard(accent: Color) -> some View {
        let detectedLinks = extractURLs(from: notes)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(subtaskDrafts.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 10) {
                    Button {
                        subtaskDrafts[index].isCompleted.toggle()
                        AudioHapticEngine.shared.playSubtaskToggleFeedback()
                    } label: {
                        Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.isCompleted ? accent : PlannerTheme.inkTertiary)
                    }
                    .buttonStyle(.plain)

                    TextField("Subtask", text: Binding(
                        get: { subtaskDrafts[index].title },
                        set: { subtaskDrafts[index].title = $0 }
                    ))
                    .font(.subheadline)
                    .foregroundStyle(PlannerTheme.inkPrimary)
                    .focused($focusedField, equals: .subtask(item.id))

                    Button {
                        subtaskDrafts.remove(at: index)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(PlannerTheme.inkTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "circle")
                    .font(.subheadline)
                    .foregroundStyle(PlannerTheme.inkTertiary)

                TextField("Add Subtask", text: $newSubtaskTitle)
                    .font(.subheadline)
                    .focused($focusedField, equals: .newSubtask)
                    .submitLabel(.next)
                    .onSubmit {
                        // Stay in the field so a list of subtasks can be typed in one go.
                        appendNewSubtask()
                        focusedField = .newSubtask
                    }

                if !newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        appendNewSubtask()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().overlay(PlannerTheme.spineLine.opacity(0.6))

            // A growing text field: it has a real placeholder (read by VoiceOver) and sizes to its text.
            TextField("Notes, links or phone numbers", text: $notes, axis: .vertical)
                .font(.subheadline)
                .lineLimit(3...8)
                .focused($focusedField, equals: .notes)
                .padding(.vertical, 6)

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
        .padding(14)
        .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Toolbar

    /// Duplicate, and Move Into when another task that day can hold this one, as one row of the
    /// same quiet buttons as Delete.
    @ViewBuilder
    private func moreActions(for existing: PlannerTask) -> some View {
        HStack(spacing: 10) {
            Button {
                duplicateTask(existing)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
                    .moreActionStyle()
            }
            .buttonStyle(.plain)

            if !nestCandidates.isEmpty {
                // The same as holding it over another task on the timeline, without dragging.
                Menu {
                    ForEach(nestCandidates) { target in
                        Button(target.title) { moveInto(target.id, existing) }
                    }
                } label: {
                    Label("Move Into", systemImage: "arrow.turn.down.right")
                        .moreActionStyle()
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ToolbarContentBuilder
    private var editorToolbar: some ToolbarContent {
        let isEmptyTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // Ink on the coloured bar reads in both modes; the band is always a mid-tone task colour.
        let barInk = Color(red: 0.12, green: 0.10, blue: 0.10)

        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                if hasUnsavedChanges {
                    showDiscardConfirmation = true
                } else {
                    dismiss()
                }
            }
            .tint(barInk)
        }

        ToolbarItem(placement: .confirmationAction) {
            // Dark ink in both modes here: the bar behind it is the task's colour, not the page.
            SheetConfirmButton(
                title: editingTask == nil ? "Add" : "Done",
                ink: barInk,
                onInk: .white,
                isDisabled: isEmptyTitle,
                action: saveAndDismiss
            )
        }
    }

    /// Everything the Add/Done button would save, flattened so a change anywhere is detectable.
    private var draftSignature: String {
        let subtasks = subtaskDrafts.map { "\($0.title)|\($0.isCompleted)" }.joined(separator: ",")
        return [
            title, notes, iconName, colorToken, "\(scheduleMode)",
            DayKeyFormatter.string(from: selectedDate),
            "\(Calendar.current.component(.hour, from: startTime)):\(Calendar.current.component(.minute, from: startTime))",
            "\(Int(durationMinutes))", subtasks, newSubtaskTitle,
            "\(alertAtStart)\(alertAtEnd)\(alert5MinBefore)\(alert15MinBefore)",
            "\(recurrence)", "\(energyImpact)", "\(isCompletedDraft)"
        ].joined(separator: "\u{1F}")
    }

    private var hasUnsavedChanges: Bool {
        hasLoaded && draftSignature != initialDraftSignature
    }

    // MARK: - Helpers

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

    /// Recolours a new task from its title (its type's colour), crossfading the banner.
    private func suggestColor(for title: String) {
        let token = preferences.colorToken(forNewTaskTitled: title)
        guard token != colorToken else { return }
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            colorToken = token
            customColor = Color(hex: TaskColorStyle(token: token).hex)
        }
    }

    private func applyParsedDetails(_ parsed: ParsedTaskDetails, playsTick: Bool = true) {
        if playsTick { AudioHapticEngine.shared.playSelectionTick() }
        title = parsed.cleanedTitle
        // Suggest the icon from the cleaned title too ("tomorrow" shouldn't make it a sunrise).
        // Set it here as well as in onChange(title), which runs too late for a save in the same tap.
        if !userManuallyPickedIcon {
            iconName = IconSuggestionEngine.suggestSymbol(for: parsed.cleanedTitle)
        }
        if !userManuallyPickedColor && editingTask == nil {
            suggestColor(for: parsed.cleanedTitle)
        }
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

    private func loadInitialValuesIfNeeded() {
        guard !hasLoaded else { return }
        hasLoaded = true

        if let existing = editingTask {
            title = existing.title
            notes = existing.notes
            iconName = existing.iconName
            userManuallyPickedIcon = true
            colorToken = existing.colorToken
            customColor = Color(hex: TaskColorStyle(token: existing.colorToken).hex)

            if existing.isInbox {
                scheduleMode = .inbox
            } else if existing.isAllDay {
                scheduleMode = .allDay
                selectedDate = Self.shownDate(of: existing, openedOn: presentation.prefilledDayKey)
            } else {
                scheduleMode = .timeline
                selectedDate = Self.shownDate(of: existing, openedOn: presentation.prefilledDayKey)
                startTime = Self.dateForMinute(existing.startMinuteOfDay ?? 540)
            }
            if existing.recurrence != .none, let start = existing.dayKey,
               let opened = presentation.prefilledDayKey, opened != start,
               let openedDate = DayKeyFormatter.date(from: opened), existing.occurs(on: openedDate) {
                openedOccurrence = (opened, start)
            }

            durationMinutes = Double(existing.durationMinutes)
            subtaskDrafts = existing.sortedSubtasks.map { ($0.id, $0.displayTitle, $0.isCompleted, $0.startMinuteOfDay) }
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
                // Without a time from where it was opened, the first free stretch that day: after now
                // on today, from Wake Up on any other day, never the clock time on another day.
                let startMin = presentation.prefilledStartMinute ?? FreeTime.start(
                    length: max(5, presentation.prefilledDuration),
                    on: selectedDate,
                    among: (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
                )
                startTime = Self.dateForMinute(startMin)
                durationMinutes = Double(max(5, presentation.prefilledDuration))
            }
        }

        if let existing = editingTask {
            isCompletedDraft = existing.isCompleted(on: DayKeyFormatter.string(from: selectedDate))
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
        // Add takes the times read from the title, so "gym 6pm tomorrow" doesn't need Apply first.
        if TaskTitleParser.shouldAutoApply(
            parse: detectedParse,
            isDismissed: detectedParse == dismissedParse,
            isEditing: editingTask != nil
        ), let parsed = detectedParse {
            applyParsedDetails(parsed, playsTick: false)
        }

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
        task.dayKey = Self.seriesDayKey(for: targetDayKey, openedOccurrence: openedOccurrence, keepsRepeating: recurrence != .none)
        task.startMinuteOfDay = targetStartMinute
        task.isAllDay = targetAllDay
        task.durationMinutes = Int(durationMinutes)
        task.recurrence = scheduleMode == .inbox ? .none : recurrence
        task.energyImpact = scheduleMode == .timeline ? energyImpact : .neutral
        task.alertOffsets = offsets
        // Kept whatever the kind: alerts fire only for timed tasks anyway, and an Inbox or All-Day
        // task that is later given a time should still say Time's up (B7).
        task.alertAtEnd = alertAtEnd
        if editingTask != nil {
            let completionKey = DayKeyFormatter.string(from: selectedDate)
            if task.isCompleted(on: completionKey) != isCompletedDraft {
                task.toggleCompleted(on: completionKey)
            }
        }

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
        onSaved?(targetDayKey)
        dismiss()
    }

    private func loadNestCandidates(for task: PlannerTask) {
        guard !task.isBookendAnchor, !task.isAllDay, task.startMinuteOfDay != nil,
              let key = presentation.prefilledDayKey ?? task.dayKey,
              let date = DayKeyFormatter.date(from: key) else { return }
        let all = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        nestCandidates = TaskNesting.candidates(for: task, on: date, among: all)
            .map { NestTarget(id: $0.id, title: $0.title) }
    }

    /// Puts this task inside another and closes the editor; the Undo bar can bring it back.
    private func moveInto(_ parentID: UUID, _ task: PlannerTask) {
        let all = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        guard let parent = all.first(where: { $0.id == parentID }) else { return }
        TaskNesting.nest(task, into: parent, on: presentation.prefilledDayKey ?? task.dayKey, in: modelContext)
        AudioHapticEngine.shared.playNudgeFeedback()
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
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return detector.matches(in: text, options: [], range: range).compactMap(\.url)
    }

    private func requestDelete(_ existing: PlannerTask) {
        if existing.isExternal {
            existing.isHiddenLocally = true
            try? modelContext.save()
            AudioHapticEngine.shared.playDeleteFeedback()
            dismiss()
        } else if existing.recurrence != .none {
            showRecurringDeleteDialog = true
        } else {
            showDeleteConfirmation = true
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

    /// The date the editor shows for a task: for a repeating task opened from one of its days,
    /// that day; otherwise the task's own day.
    static func shownDate(of task: PlannerTask, openedOn dayKey: String?) -> Date {
        if task.recurrence != .none, let dayKey, let date = DayKeyFormatter.date(from: dayKey), task.occurs(on: date) {
            return date
        }
        return DayKeyFormatter.date(from: task.dayKey ?? "") ?? Date()
    }

    /// The day a saved task belongs to. A repeating task opened on one of its days keeps the day its
    /// series starts, moved by as many days as the shown date was changed.
    static func seriesDayKey(
        for targetDayKey: String?,
        openedOccurrence: (dayKey: String, seriesStartKey: String)?,
        keepsRepeating: Bool,
        calendar: Calendar = .current
    ) -> String? {
        guard keepsRepeating, let targetDayKey, let opened = openedOccurrence,
              let target = DayKeyFormatter.date(from: targetDayKey, calendar: calendar),
              let shown = DayKeyFormatter.date(from: opened.dayKey, calendar: calendar),
              let start = DayKeyFormatter.date(from: opened.seriesStartKey, calendar: calendar),
              let shift = calendar.dateComponents([.day], from: shown, to: target).day,
              let moved = calendar.date(byAdding: .day, value: shift, to: start)
        else { return targetDayKey }
        return DayKeyFormatter.string(from: moved, calendar: calendar)
    }

    private static func dateForMinute(_ minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = minute / 60
        comps.minute = minute % 60
        return Calendar.current.date(from: comps) ?? Date()
    }
}

private extension View {
    /// The look of the editor's secondary actions: a full-width quiet button on the raised surface.
    func moreActionStyle() -> some View {
        self
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(PlannerTheme.inkPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 16, style: .continuous))
            .contentShape(.rect(cornerRadius: 16, style: .continuous))
    }
}
