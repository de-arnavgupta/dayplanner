import Foundation
import SwiftData
import SwiftUI

private enum TaskScheduleMode: String, CaseIterable, Identifiable {
    case timeline = "At a Time"
    case allDay = "All Day"
    case inbox = "Inbox"

    var id: String { rawValue }
}

/// When an all-day task alerts (MED-4.5).
private enum AllDayAlert: Hashable {
    case none, wakeUp, setTime
}

/// The full form for a task, as a system Form: the grouped rows of Settings, Calendar and Reminders,
/// with the system's own pickers, so sizes, Dynamic Type and VoiceOver come from the system. A new
/// task opens it from the add sheet's More; a saved one from its read sheet's Edit.
struct TaskEditorSheet: View {
    let presentation: TaskEditorPresentation
    /// Called after a save with the day the task landed on (nil for the Inbox), so the timeline can follow it.
    var onSaved: ((_ dayKey: String?) -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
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
    /// Once the user picks a category, retyping the title no longer changes it.
    @State private var userManuallyPickedCategory = false
    @State private var userManuallyPickedEnergy = false
    /// Tasks on the same day this one can go inside, for Move Into.
    @State private var nestCandidates: [NestTarget] = []
    /// Sets the task's colour: a colour always means one kind of task.
    @State private var category: TaskCategory = .misc

    @State private var scheduleMode: TaskScheduleMode = .timeline
    @State private var selectedDate: Date = Date()
    /// A repeating task opened from one of its days: that day, and the day the series starts.
    /// The editor shows and acts on the day it was opened on (Delete This Occurrence);
    /// saving keeps the series' start, moved by as many days as the date was changed.
    @State private var openedOccurrence: (dayKey: String, seriesStartKey: String)?
    @State private var startTime: Date = Date()
    @State private var durationMinutes: Double = 15

    @State private var subtaskDrafts: [(id: UUID, title: String, isCompleted: Bool, startMinuteOfDay: Int?)] = []
    @State private var newSubtaskTitle = ""

    /// A new task alerts as Settings › New Tasks says: once, at its start, unless changed there
    /// (MED-4.1). At End is a choice.
    @State private var alertOffsets = Set(AppPreferences.shared.defaultAlertOffsets)
    @State private var alertAtEnd = AppPreferences.shared.defaultAlertAtEnd
    @State private var allDayAlert: AllDayAlert = .wakeUp
    @State private var allDayAlertTime: Date = Date()
    /// That day's Wake Up, which an all-day alert follows unless a time is set.
    @State private var wakeMinute = 450

    @State private var recurrence: RecurrenceFrequency = .none
    @State private var repeatWeekdays: Set<Int> = []
    @State private var endsRepeat = false
    @State private var repeatEndDate: Date = Date()
    @State private var energyImpact: EnergyImpact = .neutral

    @State private var showIconPicker = false
    @State private var showRecurringDeleteDialog = false
    @State private var showDeleteConfirmation = false
    @State private var hasLoaded = false
    @State private var detectedParse: ParsedTaskDetails?
    /// The parse the person waved away with ×. A different parse (after more typing) shows again.
    @State private var dismissedParse: ParsedTaskDetails?
    /// The guess from the title the person waved away with Undo (MED-4.4).
    @State private var guessUndone = false
    /// One focus state for every field, so the keyboard's Done can release any of them.
    enum EditorField: Hashable {
        case title, newSubtask, subtask(UUID), notes
    }
    @FocusState private var focusedField: EditorField?
    /// Snapshot of the draft right after loading, to tell whether Cancel would throw edits away.
    @State private var initialDraftSignature = ""
    @State private var showDiscardConfirmation = false

    private var preferences: AppPreferences { .shared }

    private var editingTask: PlannerTask? {
        editingTasks.first
    }

    /// The minutes before the start a timed task can alert at, and At Start (0).
    static let alertChoices = [0, -5, -15, -30, -60]

    var body: some View {
        let style = TaskColorStyle(token: category.colorToken)
        let accent = style.badgeColor.readable()

        NavigationStack {
            Form {
                headingSection(style: style)

                if let parsed = pendingParse {
                    Section {
                        nlpRow(parsed: parsed, accent: accent)
                    }
                }

                whenSection
                if scheduleMode != .inbox {
                    repeatSection
                    alertSection
                }
                stepsSection(accent: accent)

                Section("Notes") {
                    // A growing field with a real placeholder, read by VoiceOver.
                    TextField("Notes, links or phone numbers", text: $notes, axis: .vertical)
                        .lineLimit(3...10)
                        .focused($focusedField, equals: .notes)
                }

                if let existing = editingTask {
                    actionsSections(for: existing)
                }
            }
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            // Swipe the content down to put the keyboard away, as in Mail and Notes.
            .scrollDismissesKeyboard(.interactively)
            .animation(reduceMotion ? nil : PlannerMotion.quick, value: scheduleMode)
            .animation(reduceMotion ? nil : PlannerMotion.quick, value: recurrence)
            .animation(reduceMotion ? nil : PlannerMotion.quick, value: pendingParse)
            .navigationTitle(editingTask == nil ? "New Task" : "Edit Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { editorToolbar }
        }
        // The app colour for every control, as in the other sheets: a menu keeps the tint it was
        // drawn with, so tinting by the task's kind left rows in the old colour after a change.
        // The kind's colour is on the icon and the step ticks.
        .plannerSheetTint()
        .presentationDetents([.large])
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
        .onAppear {
            loadInitialValuesIfNeeded()
            if let editingTask { loadNestCandidates(for: editingTask) }
            refreshWakeMinute()
            // Snapshot straight after loading, so only real edits count.
            initialDraftSignature = draftSignature
            // New tasks start with the keyboard up on the title, like a quick-capture field.
            if editingTask == nil { focusedField = .title }
        }
        .onChange(of: title) { _, newValue in
            if !userManuallyPickedIcon && editingTask == nil {
                iconName = IconSuggestionEngine.suggestSymbol(for: newValue)
            }
            if !userManuallyPickedCategory && editingTask == nil {
                suggestCategory(for: newValue)
            }
            detectedParse = editingTask == nil ? TaskTitleParser.parse(newValue) : nil
        }
        .onChange(of: selectedDate) { _, _ in refreshWakeMinute() }
        .onChange(of: recurrence) { _, newValue in
            // Every Week starts on the day the task is on; more days can be added.
            if newValue.takesWeekdays && repeatWeekdays.isEmpty {
                repeatWeekdays = [Calendar.current.component(.weekday, from: selectedDate)]
            }
        }
    }

    // MARK: - Heading

    /// The icon, the title and the kind of task, which sets its colour.
    private func headingSection(style: TaskColorStyle) -> some View {
        Section {
            HStack(spacing: 12) {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    showIconPicker = true
                } label: {
                    Capsule()
                        .fill(style.badgeColor)
                        .frame(width: 40, height: 52)
                        .overlay {
                            Image(systemName: iconName)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                                // The replace effect only runs inside an animation; typing a title
                                // that changes the icon isn't one on its own.
                                .animation(reduceMotion ? nil : PlannerMotion.quick, value: iconName)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Icon")
                .accessibilityHint("Opens the icons to choose from.")

                TextField("Title", text: $title, axis: .vertical)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1...4)
                    .submitLabel(.done)
                    .focused($focusedField, equals: .title)
                    // Return ends the title rather than starting a new line in it.
                    .onChange(of: title) { _, newValue in
                        if newValue.contains("\n") {
                            title = newValue.replacingOccurrences(of: "\n", with: "")
                            focusedField = nil
                        }
                    }
            }
            .padding(.vertical, 2)

            Picker(selection: Binding(
                get: { category },
                set: { newValue in
                    AudioHapticEngine.shared.playSelectionTick()
                    userManuallyPickedCategory = true
                    PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
                        category = newValue
                    }
                }
            )) {
                ForEach(TaskCategory.allCases) { option in
                    Label(option.name, systemImage: option.symbol).tag(option)
                }
            } label: {
                Text("Category")
            }
        } footer: {
            if let guess = titleGuess {
                HStack(spacing: 4) {
                    Text("\(guess) guessed from the title.")
                    Button("Undo") { undoGuess() }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
        }
    }

    /// The kind of task guessed from a new task's title, while it stands (MED-4.4): shown as a
    /// guess with Undo, not as fact. Gone once the person picks the icon or category themself.
    private var titleGuess: String? {
        guard editingTask == nil, !guessUndone, !userManuallyPickedCategory, !userManuallyPickedIcon,
              IconSuggestionEngine.suggestion(for: title) != nil else { return nil }
        return category.name
    }

    private func undoGuess() {
        AudioHapticEngine.shared.playSelectionTick()
        guessUndone = true
        userManuallyPickedIcon = true
        userManuallyPickedCategory = true
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            iconName = "checklist"
            category = .misc
        }
    }

    // MARK: - Times read from the title

    /// Shows what was read from the title. Add uses it as is; Apply just shows it in the form first,
    /// and × keeps the title exactly as typed.
    private func nlpRow(parsed: ParsedTaskDetails, accent: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(nlpSummaryText(for: parsed))
                Text("Read from the title")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Apply") { applyParsedDetails(parsed) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            Button {
                AudioHapticEngine.shared.playSelectionTick()
                dismissedParse = parsed
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Ignore detected time")
        }
    }

    // MARK: - When

    private var whenSection: some View {
        Section {
            Picker("When", selection: $scheduleMode) {
                ForEach(TaskScheduleMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)

            if scheduleMode != .inbox {
                DatePicker("Day", selection: $selectedDate, displayedComponents: .date)
            }
            if scheduleMode == .timeline {
                DatePicker("Starts", selection: $startTime, displayedComponents: .hourAndMinute)
                lengthRow
            }
        } footer: {
            if scheduleMode == .timeline {
                let startMin = DayKeyFormatter.minuteOfDay(from: startTime)
                let endMin = (startMin + Int(durationMinutes)) % 1440
                Text("Ends at \(DayKeyFormatter.formatTime(minuteOfDay: endMin)).")
            } else if scheduleMode == .inbox {
                Text("In the Inbox until you give it a day.")
            }
        }
    }

    /// The length: the usual lengths in a menu, and − and + for any other, 5 minutes at a time.
    private var lengthRow: some View {
        LabeledContent("Length") {
            HStack(spacing: 12) {
                Menu {
                    Picker("Length", selection: Binding(
                        get: { Int(durationMinutes) },
                        set: { durationMinutes = Double($0) }
                    )) {
                        ForEach(lengthChoices, id: \.self) { minutes in
                            Text(DayKeyFormatter.formatDuration(minutes: minutes)).tag(minutes)
                        }
                    }
                    .pickerStyle(.inline)
                    Menu("Lengths Listed") {
                        Picker("Lengths Listed", selection: durationPresetBinding) {
                            Text("Standard, 15 min to 2 hr").tag([15, 30, 45, 60, 90, 120])
                            Text("Pomodoro, 10 to 100 min").tag([10, 25, 50, 75, 100])
                        }
                        .pickerStyle(.inline)
                    }
                } label: {
                    Text(DayKeyFormatter.formatDuration(minutes: Int(durationMinutes)))
                        .monospacedDigit()
                }
                .accessibilityLabel("Length")
                .accessibilityValue(DayKeyFormatter.formatDuration(minutes: Int(durationMinutes)))

                Stepper("Length", value: $durationMinutes, in: 5...720, step: 5)
                    .labelsHidden()
                    .fixedSize()
            }
        }
        .plannerFeedback(trigger: durationMinutes)
    }

    /// The listed lengths, with the task's own length among them when it is not one of them.
    private var lengthChoices: [Int] {
        let presets = preferences.durationPresets
        let current = Int(durationMinutes)
        return presets.contains(current) ? presets : (presets + [current]).sorted()
    }

    private var durationPresetBinding: Binding<[Int]> {
        Binding(
            get: { preferences.durationPresets },
            set: { presets in
                AudioHapticEngine.shared.playSelectionTick()
                preferences.durationPresets = presets
            }
        )
    }

    // MARK: - Repeat

    private var repeatSection: some View {
        Section {
            Picker("Repeat", selection: $recurrence) {
                ForEach(RecurrenceFrequency.allCases) { frequency in
                    Text(frequency == .none ? "Never" : frequency.shortName).tag(frequency)
                }
            }

            if recurrence.takesWeekdays {
                NavigationLink {
                    WeekdayChoiceList(weekdays: $repeatWeekdays)
                } label: {
                    LabeledContent("On", value: PlannerTask.weekdayWords(repeatWeekdays))
                }
            }

            if recurrence != .none {
                Picker("End Repeat", selection: $endsRepeat) {
                    Text("Never").tag(false)
                    Text("On Date").tag(true)
                }
                if endsRepeat {
                    DatePicker("End Date", selection: $repeatEndDate, in: selectedDate..., displayedComponents: .date)
                }
            }
        }
        .plannerFeedback(trigger: recurrence)
    }

    // MARK: - Alert

    @ViewBuilder
    private var alertSection: some View {
        if scheduleMode == .allDay {
            Section {
                Picker("Alert", selection: $allDayAlert) {
                    Text("None").tag(AllDayAlert.none)
                    Text("At Wake Up (\(DayKeyFormatter.formatTime(minuteOfDay: wakeMinute)))").tag(AllDayAlert.wakeUp)
                    Text("At a Set Time").tag(AllDayAlert.setTime)
                }
                if allDayAlert == .setTime {
                    DatePicker("Time", selection: $allDayAlertTime, displayedComponents: .hourAndMinute)
                }
            } footer: {
                if allDayAlert == .wakeUp {
                    Text("Moves with Wake Up on that day.")
                }
            }
        } else {
            Section {
                NavigationLink {
                    AlertChoiceList(choices: Self.alertChoices, offsets: $alertOffsets, atEnd: $alertAtEnd)
                } label: {
                    LabeledContent("Alert", value: TaskReadSheet.alertWords(offsets: Array(alertOffsets), atEnd: alertAtEnd))
                }
            }

            if preferences.energyMonitorEnabled {
                energySection
            }
        }
    }

    // MARK: - Energy

    /// Restful, Neutral or Tiring, picked by the person (7.10). What the title suggests is
    /// offered beneath, and set only with a tap (MED-10.2).
    private var energySection: some View {
        Section {
            Picker("Energy", selection: Binding(
                get: { energyImpact.feel },
                set: { newValue in
                    guard newValue != energyImpact.feel else { return }
                    energyImpact = newValue.storedImpact
                    userManuallyPickedEnergy = true
                }
            )) {
                ForEach(EnergyFeel.allCases) { feel in
                    Text(feel.name).tag(feel)
                }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } header: {
            Text("Energy")
        } footer: {
            if editingTask == nil, !userManuallyPickedEnergy, energyImpact.feel == .neutral,
               let suggested = preferences.suggestedFeel(forTitle: title) {
                HStack(spacing: 4) {
                    Text("Sounds \(suggested.name.lowercased()).")
                    Button("Mark \(suggested.name)") {
                        energyImpact = suggested.storedImpact
                        userManuallyPickedEnergy = true
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
        }
        .plannerFeedback(trigger: energyImpact)
    }

    // MARK: - Steps

    private func stepsSection(accent: Color) -> some View {
        Section("Steps") {
            ForEach(Array(subtaskDrafts.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 12) {
                    Button {
                        subtaskDrafts[index].isCompleted.toggle()
                        AudioHapticEngine.shared.playSubtaskToggleFeedback()
                    } label: {
                        Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(item.isCompleted ? accent : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(item.isCompleted ? "Done" : "Not done")

                    TextField("Step", text: Binding(
                        get: { subtaskDrafts.indices.contains(index) ? subtaskDrafts[index].title : "" },
                        set: { if subtaskDrafts.indices.contains(index) { subtaskDrafts[index].title = $0 } }
                    ))
                    .focused($focusedField, equals: .subtask(item.id))
                }
            }
            .onDelete { subtaskDrafts.remove(atOffsets: $0) }

            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                TextField("Add Step", text: $newSubtaskTitle)
                    .focused($focusedField, equals: .newSubtask)
                    .submitLabel(.next)
                    .onSubmit {
                        // Stay in the field so a list of steps can be typed in one go.
                        appendNewSubtask()
                        focusedField = .newSubtask
                    }
            }
        }
    }

    // MARK: - Duplicate, Move Into, Delete

    @ViewBuilder
    private func actionsSections(for existing: PlannerTask) -> some View {
        Section {
            Button("Duplicate", systemImage: "plus.square.on.square") {
                duplicateTask(existing)
            }
            if !nestCandidates.isEmpty {
                // The same as holding it over another task on the timeline, without dragging.
                Menu {
                    ForEach(nestCandidates) { target in
                        Button(target.title) { moveInto(target.id, existing) }
                    }
                } label: {
                    Label("Move Into", systemImage: "arrow.turn.down.right")
                }
            }
        }

        Section {
            Button("Delete Task", role: .destructive) {
                requestDelete(existing)
            }
            .frame(maxWidth: .infinity)
            // The questions open from the button that asked them, not the top of the sheet (B29).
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

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var editorToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                if hasUnsavedChanges {
                    showDiscardConfirmation = true
                } else {
                    dismiss()
                }
            }
        }

        ToolbarItem(placement: .confirmationAction) {
            SheetConfirmButton(
                title: editingTask == nil ? "Add" : "Done",
                isDisabled: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                action: saveAndDismiss
            )
        }
    }

    /// Everything the Add/Done button would save, flattened so a change anywhere is detectable.
    private var draftSignature: String {
        let subtasks = subtaskDrafts.map { "\($0.title)|\($0.isCompleted)" }.joined(separator: ",")
        return [
            title, notes, iconName, category.rawValue, "\(scheduleMode)",
            DayKeyFormatter.string(from: selectedDate),
            "\(DayKeyFormatter.minuteOfDay(from: startTime))",
            "\(Int(durationMinutes))", subtasks, newSubtaskTitle,
            "\(alertOffsets.sorted())\(alertAtEnd)",
            "\(allDayAlert)\(DayKeyFormatter.minuteOfDay(from: allDayAlertTime))",
            "\(recurrence)\(repeatWeekdays.sorted())\(endsRepeat)\(DayKeyFormatter.string(from: repeatEndDate))",
            "\(energyImpact)"
        ].joined(separator: "\u{1F}")
    }

    private var hasUnsavedChanges: Bool {
        // What was typed in the add sheet before More is unsaved too.
        hasLoaded && (draftSignature != initialDraftSignature || (editingTask == nil && presentation.prefilledTitle != nil))
    }

    // MARK: - Helpers

    /// That day's Wake Up: the Wake Up on the timeline, or the one set in Settings.
    private func refreshWakeMinute() {
        let all = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        let blocks = TimelineLayoutEngine.dayBlocks(from: all, on: selectedDate)
        wakeMinute = SpatialDragCoordinator.dayWindow(
            in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
            draggedTaskID: nil,
            fallbackWake: preferences.wakeMinuteOfDay,
            fallbackSleep: preferences.sleepMinuteOfDay
        ).wake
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
        return parts.joined(separator: ", ")
    }

    /// The times found in a new task's title that Add will use, unless dismissed.
    private var pendingParse: ParsedTaskDetails? {
        guard editingTask == nil, let parsed = detectedParse, parsed.hasAnyMatch, parsed != dismissedParse else { return nil }
        return parsed
    }

    /// Sorts a new task into the category its title suggests, crossfading the icon to its colour.
    private func suggestCategory(for title: String) {
        let guess = TaskCategory.guess(title: title)
        guard guess != category else { return }
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            category = guess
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
        if !userManuallyPickedCategory && editingTask == nil {
            suggestCategory(for: parsed.cleanedTitle)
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
        allDayAlertTime = Self.dateForMinute(9 * 60)

        if let existing = editingTask {
            title = existing.title
            notes = existing.notes
            iconName = existing.iconName
            userManuallyPickedIcon = true
            category = existing.category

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
            alertOffsets = Set(existing.alertOffsets)
            alertAtEnd = existing.alertAtEnd
            // A task that was not all-day gets the usual all-day alert if it becomes one.
            if existing.isAllDay {
                if !existing.allDayAlertOn {
                    allDayAlert = .none
                } else if let minute = existing.allDayAlertMinute {
                    allDayAlert = .setTime
                    allDayAlertTime = Self.dateForMinute(minute)
                } else {
                    allDayAlert = .wakeUp
                }
            }
            recurrence = existing.recurrence
            repeatWeekdays = existing.recurrence.takesWeekdays ? existing.repeatWeekdays() : []
            if let endKey = existing.recurrenceEndDayKey, let end = DayKeyFormatter.date(from: endKey) {
                endsRepeat = true
                repeatEndDate = end
            }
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
            if let prefilledTitle = presentation.prefilledTitle {
                title = prefilledTitle
            }
            if let prefilledRecurrence = presentation.prefilledRecurrence {
                recurrence = prefilledRecurrence
                if prefilledRecurrence.takesWeekdays {
                    repeatWeekdays = [Calendar.current.component(.weekday, from: selectedDate)]
                }
            }
            if let offsets = presentation.prefilledAlertOffsets {
                alertOffsets = Set(offsets)
            }
            if let atEnd = presentation.prefilledAlertAtEnd {
                alertAtEnd = atEnd
            }
        }
        if !endsRepeat {
            repeatEndDate = Calendar.current.date(byAdding: .month, value: 1, to: selectedDate) ?? selectedDate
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
        // A step typed but not yet added with Return is kept, not lost.
        appendNewSubtask()

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }

        let targetDayKey: String? = scheduleMode == .inbox ? nil : DayKeyFormatter.string(from: selectedDate)
        let targetStartMinute: Int? = scheduleMode == .timeline ? DayKeyFormatter.minuteOfDay(from: startTime) : nil
        let targetAllDay = scheduleMode == .allDay
        let repeats = scheduleMode == .inbox ? RecurrenceFrequency.none : recurrence

        let task = editingTask ?? PlannerTask(title: trimmedTitle)
        task.title = trimmedTitle
        task.notes = notes
        task.iconName = iconName
        task.category = category
        task.dayKey = Self.seriesDayKey(for: targetDayKey, openedOccurrence: openedOccurrence, keepsRepeating: repeats != .none)
        task.startMinuteOfDay = targetStartMinute
        task.isAllDay = targetAllDay
        task.durationMinutes = Int(durationMinutes)
        task.recurrence = repeats
        task.recurrenceWeekdays = repeats.takesWeekdays ? repeatWeekdays.sorted() : []
        task.recurrenceEndDayKey = repeats != .none && endsRepeat ? DayKeyFormatter.string(from: repeatEndDate) : nil
        task.energyImpact = scheduleMode == .timeline ? energyImpact : .neutral
        // Earliest first, as the read sheet says them.
        task.alertOffsets = alertOffsets.sorted()
        // Kept whatever the kind: alerts fire only for timed tasks anyway, and an Inbox or All-Day
        // task that is later given a time should still say Time's up (B7).
        task.alertAtEnd = alertAtEnd
        if targetAllDay {
            task.allDayAlertOn = allDayAlert != .none
            task.allDayAlertMinute = allDayAlert == .setTime ? DayKeyFormatter.minuteOfDay(from: allDayAlertTime) : nil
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
        // The first task with an alert is when permission to send one is asked (MED-2.2).
        Task { await NotificationScheduler.shared.requestAuthorizationIfNeeded(for: task) }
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

    /// The same Duplicate as the row's menu: a one-off copy just after it, with Undo.
    private func duplicateTask(_ source: PlannerTask) {
        if let dayKey = presentation.prefilledDayKey ?? source.dayKey {
            TaskQuickActions.duplicate(source, on: dayKey, in: modelContext)
        } else {
            // An Inbox task has no day: the copy goes to the Inbox too.
            let copy = PlannerTask(
                title: "\(source.title) Copy",
                notes: source.notes,
                iconName: source.iconName,
                category: source.category,
                durationMinutes: source.durationMinutes
            )
            for sub in source.sortedSubtasks {
                copy.subtasks.append(TaskSubtask(title: sub.title, sortOrder: sub.sortOrder))
            }
            UndoCenter.shared.record("Duplicated \(source.title)", before: [], inserting: [copy.id])
            modelContext.insert(copy)
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playCompletionFeedback()
        dismiss()
    }

    private func requestDelete(_ existing: PlannerTask) {
        if existing.isExternal {
            // Kept out of sight rather than removed, so the next import does not bring it back.
            UndoCenter.shared.record("Deleted \(existing.title)", before: [existing])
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

/// The days a weekly repeat falls on, ticked in a list as the Clock app's alarm Repeat does.
/// At least one stays ticked.
private struct WeekdayChoiceList: View {
    @Binding var weekdays: Set<Int>

    var body: some View {
        let symbols = Calendar.current.weekdaySymbols
        List {
            ForEach(PlannerTask.orderedWeekdays(), id: \.self) { day in
                let isOn = weekdays.contains(day)
                Button {
                    if isOn {
                        guard weekdays.count > 1 else { return }
                        weekdays.remove(day)
                    } else {
                        weekdays.insert(day)
                    }
                    AudioHapticEngine.shared.playSelectionTick()
                } label: {
                    HStack {
                        Text("Every \(symbols[day - 1])")
                        Spacer()
                        if isOn {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(.tint)
                        }
                    }
                    .contentShape(.rect)
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .navigationTitle("Repeat On")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The alerts of a timed task, ticked in a list as Calendar's alerts are; any number, or none.
struct AlertChoiceList: View {
    let choices: [Int]
    @Binding var offsets: Set<Int>
    @Binding var atEnd: Bool

    var body: some View {
        List {
            Section {
                ForEach(choices, id: \.self) { offset in
                    row(offset == 0 ? "At Start" : "\(DayKeyFormatter.formatDuration(minutes: -offset)) Before",
                        isOn: offsets.contains(offset)) {
                        if offsets.contains(offset) { offsets.remove(offset) } else { offsets.insert(offset) }
                    }
                }
                row("At End", isOn: atEnd) { atEnd.toggle() }
            } footer: {
                Text("One at the start is the usual. Untick them all for none.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .navigationTitle("Alert")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, isOn: Bool, toggle: @escaping () -> Void) -> some View {
        Button {
            toggle()
            AudioHapticEngine.shared.playSelectionTick()
        } label: {
            HStack {
                Text(title)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
