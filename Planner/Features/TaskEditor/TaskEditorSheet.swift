import Foundation
import SwiftData
import SwiftUI

private enum TaskScheduleMode: String, CaseIterable, Identifiable {
    case timeline = "At a Time"
    case allDay = "All Day"
    case inbox = "Inbox"

    var id: String { rawValue }
}

/// The screens after the first, pushed in the same sheet.
private enum EditorStep: Hashable {
    case when, details
}

/// When an all-day task alerts (MED-4.5).
private enum AllDayAlert: Hashable {
    case none, wakeUp, setTime
}

/// A task, in three short screens in one sheet. A new task starts with What: the task's own pill,
/// large, in its colour, growing with its length, and its name; words typed in the name ("at 18:00
/// for 1h at Pure Gym") are read at once and shown as tags. Next is When: the day as capsules, the
/// system time wheel and the length. Details, if wanted, holds the rest as system rows: Place,
/// Repeat, Alert, Energy, Steps and Notes. Add works from every screen. A task being changed opens
/// on Details, whose When row opens the When screen.
struct TaskEditorSheet: View {
    let presentation: TaskEditorPresentation
    /// Called after a save with the day the task landed on (nil for the Inbox), so the timeline can follow it.
    var onSaved: ((_ dayKey: String?) -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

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
    /// The other tasks on the chosen day, for the strip and the line that says if it is free.
    @State private var dayBlocks: [TimelineRenderBlock] = []

    @State private var recurrence: RecurrenceFrequency = .none
    @State private var repeatWeekdays: Set<Int> = []
    @State private var endsRepeat = false
    @State private var repeatEndDate: Date = Date()
    @State private var energyImpact: EnergyImpact = .neutral

    @State private var path: [EditorStep] = []
    /// The words read from the name were just taken out of it: that change is not read again.
    @State private var takingWordsOut = false
    @State private var location = ""

    @State private var showIconPicker = false
    @State private var showRecurringDeleteDialog = false
    @State private var showDeleteConfirmation = false
    @State private var deletingCalendarCopy: PlannerTask?
    @State private var choosingDate = false
    @State private var choosingLength = false
    @State private var hasLoaded = false


    /// What was read from a new task's title and is shown in the controls now.
    @State private var appliedParse: ParsedTaskDetails?
    /// The words the person kept in the title instead, by what was read from them. They stay kept
    /// while the rest of the name changes; different words are read again.
    @State private var keptWords: [ParsedTaskDetails.Kind: String] = [:]
    /// The day the repeat was last set against, to move with the task when its day changes.
    @State private var repeatAnchor: Date?
    /// The lines of a list pasted as the name, while asking if each is a task.
    @State private var pastedLines: [String] = []
    @State private var askingAboutLines = false
    /// Where the controls stood before the title's words moved them, to go back to.
    @State private var beforeParse: ScheduleSnapshot?
    /// The time was set by hand, so a new day keeps it rather than finding the next free time.
    @State private var userPickedTime = false
    /// The guess from the title the person waved away with Undo (MED-4.4).
    @State private var guessUndone = false
    /// One focus state for every field, so the keyboard's Done can release any of them.
    enum EditorField: Hashable {
        case title, place, newSubtask, subtask(UUID), notes
    }
    @FocusState private var focusedField: EditorField?
    /// Snapshot of the draft right after loading, to tell whether Cancel would throw edits away.
    @State private var initialDraftSignature = ""
    @State private var showDiscardConfirmation = false

    private struct ScheduleSnapshot: Equatable {
        var mode: TaskScheduleMode
        var date: Date
        var start: Date
        var length: Double
        var place: String
    }

    private var preferences: AppPreferences { .shared }

    private var editingTask: PlannerTask? {
        editingTasks.first
    }

    private var isNew: Bool { presentation.taskID == nil }

    /// The minutes before the start a timed task can alert at, and At Start (0).
    static let alertChoices = [0, -5, -15, -30, -60]

    var body: some View {
        let style = TaskColorStyle(token: category.colorToken)
        let accent = style.badgeColor.readable()

        NavigationStack(path: $path) {
            Group {
                if isNew {
                    whatStep(style: style)
                } else {
                    detailsStep(style: style, accent: accent)
                }
            }
            .navigationDestination(for: EditorStep.self) { step in
                switch step {
                case .when: whenStep(style: style)
                case .details: detailsStep(style: style, accent: accent)
                }
            }
        }
        // The app colour for every control, as in the other sheets: a menu keeps the tint it was
        // drawn with, so tinting by the task's kind left rows in the old colour after a change.
        // The kind's colour is on the icon, the strip and the step ticks.
        .plannerSheetTint()
        // Full height: on iPhone the keyboard takes the lower half, so what most tasks need (the
        // face, day, time and length) sits above it, and the rest of the task is just below.
        .presentationDetents([.large])
        .interactiveDismissDisabled(hasUnsavedChanges)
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
            refreshDay()
            // Snapshot straight after loading, so only real edits count.
            initialDraftSignature = draftSignature
            // New tasks start with the keyboard up on the title, like a quick-capture field.
            if isNew { focusedField = .title }
        }
        .onChange(of: title) { _, newValue in
            if takingWordsOut {
                takingWordsOut = false
                return
            }
            let parsed = isNew ? TaskTitleParser.parse(newValue, keeping: keptWords, readsPlace: true) : nil
            // The icon and kind are guessed from the words that stay in the title.
            let words = parsed?.cleanedTitle ?? newValue
            if !userManuallyPickedIcon && isNew {
                iconName = IconSuggestionEngine.suggestSymbol(for: words)
            }
            if !userManuallyPickedCategory && isNew {
                suggestCategory(for: words)
            }
            followTypedWords(parsed)
        }
        .onChange(of: selectedDate) { _, newDay in
            refreshDay()
            moveRepeat(to: newDay)
        }
        .onChange(of: durationMinutes) { _, _ in findFreeTime() }
        .onChange(of: scheduleMode) { _, mode in
            if mode == .timeline { findFreeTime() }
        }
        .onChange(of: recurrence) { _, newValue in
            // Every Week starts on the day the task is on; more days can be added.
            if newValue.takesWeekdays && repeatWeekdays.isEmpty {
                repeatWeekdays = [Calendar.current.component(.weekday, from: selectedDate)]
            }
        }
    }

    // MARK: - What

    /// The first screen of a new task: its pill, its name and what was read from the name.
    private func whatStep(style: TaskColorStyle) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                taskPill(style: style)
                    .padding(.top, 36)
                VStack(spacing: 6) {
                    // Wraps, so the whole name shows while words in it are being read.
                    TextField("New task", text: $title, axis: .vertical)
                        .font(.title.weight(.bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(1...3)
                        .submitLabel(.next)
                        .focused($focusedField, equals: .title)
                        .onSubmit(goToWhen)
                        // Return goes on to When rather than starting a new line.
                        .onChange(of: title) { oldValue, newValue in
                            // Only while What is the screen in front; it stays alive under the others.
                            guard isNew, path.isEmpty, newValue.contains("\n") else { return }
                            if let lines = Self.pastedLines(from: oldValue, to: newValue) {
                                title = lines.joined(separator: " ")
                                pastedLines = lines
                                askingAboutLines = true
                                return
                            }
                            title = newValue.replacingOccurrences(of: "\n", with: "")
                            goToWhen()
                        }
                        .accessibilityHint("A day, a time, a length and a place typed here are understood. Return goes on to when.")
                    // The category, once; guessed from the name, it says so beside it, with Undo.
                    HStack(spacing: 6) {
                        categoryMenu
                        if titleGuess != nil {
                            Text("guessed")
                                .font(.subheadline)
                                .foregroundStyle(.tertiary)
                            Button("Undo") { undoGuess() }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Undo the guessed category")
                        }
                    }
                }
                readingTags(style: style)
                landingWarning
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .background(PlannerTheme.paperCanvas)
        .sheetFooterBar {
            Button(action: goToWhen) {
                Text("Next")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(titleIsEmpty)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: appliedParse)
        .alert("Add \(pastedLines.count) Tasks?", isPresented: $askingAboutLines) {
            Button("Add \(pastedLines.count) Tasks") {
                InboxActions.capture(lines: pastedLines, in: modelContext)
                dismiss()
            }
            Button("Keep as One", role: .cancel) {}
        } message: {
            Text("You pasted a list. Each line can be a task of its own, in the Inbox unless it names a day or a time.")
        }
        .navigationTitle("New Task")
        // Add works from here too, so where the task will go is said before it is added.
        .plannerSubtitle(whenWords)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { editorToolbar(isRoot: true) }
    }

    /// The task as it will sit on the day: a pill in its colour with its icon, as wide as it is
    /// long, so "for 2h" visibly stretches it. Tapping it chooses the icon.
    private func taskPill(style: TaskColorStyle) -> some View {
        let minutes = Int(durationMinutes)
        let width: CGFloat = scheduleMode == .allDay ? 250 : min(280, 96 + CGFloat(minutes) * 1.1)
        let words = scheduleMode == .allDay ? "All day" : DayKeyFormatter.formatDuration(minutes: minutes)
        let showsWords = width >= 150
        return Button {
            AudioHapticEngine.shared.playSelectionTick()
            showIconPicker = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: iconName)
                    .font(.system(size: 32, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                if showsWords {
                    Text(words)
                        .font(.headline)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .transition(.opacity)
                }
            }
            .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
            .padding(.horizontal, 26)
            .frame(width: width, height: 84, alignment: showsWords ? .leading : .center)
            .background(style.badgeColor, in: .capsule)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : PlannerMotion.gentle, value: width)
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: iconName)
        .animation(reduceMotion ? nil : PlannerMotion.gentle, value: category)
        .accessibilityLabel("Icon, \(words)")
        .accessibilityHint("Opens the icons to choose from.")
    }

    /// What was read from the name, as tags, with the way to keep those words in the name. The
    /// kind guessed from it is said beside the category, with Undo (MED-4.4).
    @ViewBuilder
    private func readingTags(style: TaskColorStyle) -> some View {
        let tags = readTags
        if !tags.isEmpty {
            VStack(spacing: 10) {
                if !tags.isEmpty {
                    ViewThatFits {
                        HStack(spacing: 6) { tagViews(tags, style: style) }
                        VStack(spacing: 6) { tagViews(tags, style: style) }
                    }
                    Button("Keep These Words in the Name") { keepWordsInTitle() }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
            .transition(.opacity)
        } else if title.isEmpty {
            Text("A time, a length or a place can go in the name: Gym at 18:00 for 1h at Pure Gym.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func tagViews(_ tags: [(symbol: String, text: String)], style: TaskColorStyle) -> some View {
        ForEach(tags, id: \.text) { tag in
            Label(tag.text, systemImage: tag.symbol)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(.primary)
                .background(style.badgeColor.opacity(0.3), in: .capsule)
        }
    }

    /// "Today 18:00", "1 hr", "Pure Gym": what the name says, kind by kind.
    private var readTags: [(symbol: String, text: String)] {
        guard let parsed = appliedParse else { return [] }
        var tags: [(symbol: String, text: String)] = []
        var when: [String] = []
        if let offset = parsed.dayOffset,
           let day = Calendar.current.date(byAdding: .day, value: offset, to: today) {
            when.append(TaskQuickActions.dayName(DayKeyFormatter.string(from: day)))
        }
        if let minute = parsed.startMinute {
            when.append(DayKeyFormatter.formatTime(minuteOfDay: minute))
        }
        if !when.isEmpty { tags.append(("calendar", when.joined(separator: " "))) }
        if let length = parsed.durationMinutes { tags.append(("hourglass", DayKeyFormatter.formatDuration(minutes: length))) }
        if let place = parsed.place { tags.append(("mappin.and.ellipse", place)) }
        return tags
    }

    /// The lines of a list pasted into the name, or nil when the new line is only Return, which adds
    /// nothing but itself.
    static func pastedLines(from old: String, to new: String) -> [String]? {
        let lines = new.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count > 1, new.replacingOccurrences(of: "\n", with: "") != old else { return nil }
        return lines
    }

    /// Before Add, on the first screen too: the time has passed, or something is there already.
    @ViewBuilder
    private var landingWarning: some View {
        let note = landingNote
        if !titleIsEmpty, scheduleMode == .timeline, note.isWarning {
            VStack(spacing: 8) {
                Label(note.text, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                if hasPassed {
                    Button("Move to Tomorrow") {
                        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today) {
                            choose(day: tomorrow)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                }
            }
            .transition(.opacity)
        }
    }

    private var titleIsEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Return or Next on What. Without a name there is nothing to go on with.
    private func goToWhen() {
        guard !titleIsEmpty else {
            focusedField = .title
            return
        }
        focusedField = nil
        // The words read become the day, time, length and place, and leave the name.
        if let parsed = appliedParse, parsed.cleanedTitle != title {
            takingWordsOut = true
            title = parsed.cleanedTitle
        }
        // A time typed is a time chosen: a new day or length does not move it.
        if appliedParse?.startMinute != nil { userPickedTime = true }
        appliedParse = nil
        beforeParse = nil
        path = [.when]
    }

    // MARK: - Details

    /// Everything else, as system rows; the first screen of a task being changed.
    private func detailsStep(style: TaskColorStyle, accent: Color) -> some View {
        Form {
            faceSection(style: style)
            Section {
                Button {
                    focusedField = nil
                    path = [.when]
                } label: {
                    HStack {
                        Text("When")
                        Spacer()
                        Text(whenWords)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .foregroundStyle(.primary)
                LabeledContent("Place") {
                    TextField("None", text: $location)
                        .multilineTextAlignment(.trailing)
                        .textContentType(.location)
                        .focused($focusedField, equals: .place)
                }
            }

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
        .listSectionSpacing(.compact)
        .contentMargins(.top, 4, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        // Swipe the content down to put the keyboard away, as in Mail and Notes.
        .scrollDismissesKeyboard(.interactively)
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: recurrence)
        .navigationTitle(isNew ? "Details" : "Edit Task")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { editorToolbar(isRoot: !isNew) }
    }

    /// "Today, 18:00 to 19:00", "Tomorrow, all day", "Inbox".
    private var whenWords: String {
        let day = TaskQuickActions.dayName(DayKeyFormatter.string(from: selectedDate))
        switch scheduleMode {
        case .inbox: return "Inbox"
        case .allDay: return "\(day), all day"
        case .timeline: return "\(day), \(timeRangeWords)"
        }
    }

    private var timeRangeWords: String {
        "\(DayKeyFormatter.formatTime(minuteOfDay: startMinute)) to \(DayKeyFormatter.formatTime(minuteOfDay: (startMinute + Int(durationMinutes)) % 1440))"
    }

    // MARK: - Face

    /// The task as it will look: its icon in its colour, its title, and the kind of task, which
    /// sets the colour. The icon and kind follow the title until one is picked.
    private func faceSection(style: TaskColorStyle) -> some View {
        Section {
            HStack(spacing: 14) {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    showIconPicker = true
                } label: {
                    // The same tall capsule the task has in the day's list and when it is read.
                    Capsule()
                        .fill(style.badgeColor)
                        .frame(width: 48, height: 62)
                        .overlay {
                            Image(systemName: iconName)
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                                .contentTransition(.symbolEffect(.replace))
                                // The replace effect only runs inside an animation; typing a title
                                // that changes the icon isn't one on its own.
                                .animation(reduceMotion ? nil : PlannerMotion.quick, value: iconName)
                        }
                        .animation(reduceMotion ? nil : PlannerMotion.gentle, value: category)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Icon")
                .accessibilityHint("Opens the icons to choose from.")

                VStack(alignment: .leading, spacing: 4) {
                    TextField("Name", text: $title, axis: .vertical)
                        .font(.title2.weight(.semibold))
                        .lineLimit(1...4)
                        .submitLabel(.done)
                        .focused($focusedField, equals: .title)
                        // Return ends the name rather than starting a new line in it.
                        .onChange(of: title) { _, newValue in
                            guard newValue.contains("\n") else { return }
                            title = newValue.replacingOccurrences(of: "\n", with: "")
                            focusedField = nil
                        }
                    categoryMenu
                }
            }
            .padding(.vertical, 4)
        } footer: {
            faceFooter
        }
    }

    /// The kind of task, picked from a menu.
    private var categoryMenu: some View {
        Menu {
            Picker("Category", selection: Binding(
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
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: category.symbol)
                Text(category.name)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .accessibilityLabel("Category, \(category.name)")
    }

    /// What was just added, what was read from the title, and what was guessed from it.
    @ViewBuilder
    private var faceFooter: some View {
        if appliedParse != nil || titleGuess != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let parsed = appliedParse {
                    HStack(spacing: 4) {
                        Text("\(readingWords(parsed)), from your words.")
                        Button("Keep in Name") { keepWordsInTitle() }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.borderless)
                    }
                }
                if let guess = titleGuess {
                    HStack(spacing: 4) {
                        Text("\(guess), guessed from the name.")
                        Button("Undo") { undoGuess() }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    /// The kind of task guessed from a new task's title, while it stands (MED-4.4): shown as a
    /// guess with Undo, not as fact. Gone once the person picks the icon or category themself.
    private var titleGuess: String? {
        let words = appliedParse?.cleanedTitle ?? title
        guard isNew, !guessUndone, !userManuallyPickedCategory, !userManuallyPickedIcon,
              IconSuggestionEngine.suggestion(for: words) != nil else { return nil }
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

    // MARK: - Words typed in the title

    /// Moves the controls to what the title says, field by field: a reading that changes moves its
    /// control, one that is gone puts its control back. A control set by hand stays until its
    /// reading changes.
    private func followTypedWords(_ parsed: ParsedTaskDetails?) {
        guard isNew else { return }
        let live: ParsedTaskDetails? = if let parsed, parsed.hasAnyMatch { parsed } else { nil }
        guard live != appliedParse else { return }
        let before = beforeParse ?? currentSchedule
        let previous = appliedParse
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            // Day
            if let offset = live?.dayOffset {
                if offset != previous?.dayOffset, let day = Calendar.current.date(
                    byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now)
                ) {
                    selectedDate = day
                    if scheduleMode == .inbox { scheduleMode = .timeline }
                }
            } else if previous?.dayOffset != nil {
                selectedDate = before.date
            }
            // Time: a day with no time is all day (Q-4.1).
            if let minute = live?.startMinute {
                if minute != previous?.startMinute {
                    startTime = Self.dateForMinute(minute)
                    scheduleMode = .timeline
                }
            } else if live?.dayOffset != nil, !userPickedTime {
                scheduleMode = .allDay
            } else if previous?.startMinute != nil || previous?.dayOffset != nil {
                scheduleMode = before.mode
                startTime = before.start
            }
            // Length
            if let length = live?.durationMinutes {
                if length != previous?.durationMinutes { durationMinutes = Double(length) }
            } else if previous?.durationMinutes != nil {
                durationMinutes = before.length
            }
            // Place
            if let place = live?.place {
                if place != previous?.place { location = place }
            } else if previous?.place != nil {
                location = before.place
            }
        }
        if live != nil, previous?.startMinute != live?.startMinute || previous?.dayOffset != live?.dayOffset {
            AudioHapticEngine.shared.playSelectionTick()
        }
        appliedParse = live
        beforeParse = live == nil ? nil : before
    }

    /// The words stay in the title and the controls go back to where they were.
    private func keepWordsInTitle() {
        AudioHapticEngine.shared.playSelectionTick()
        keptWords = TaskTitleParser.parse(title, readsPlace: true)?.matchedText ?? [:]
        followTypedWords(nil)
    }

    private var currentSchedule: ScheduleSnapshot {
        ScheduleSnapshot(mode: scheduleMode, date: selectedDate, start: startTime, length: durationMinutes, place: location)
    }

    /// "Tomorrow, 18:00, 1 hr".
    private func readingWords(_ parsed: ParsedTaskDetails) -> String {
        var parts: [String] = []
        if let offset = parsed.dayOffset,
           let day = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now)) {
            parts.append(TaskQuickActions.dayName(DayKeyFormatter.string(from: day)))
        }
        if let minute = parsed.startMinute {
            parts.append(DayKeyFormatter.formatTime(minuteOfDay: minute))
        }
        if let length = parsed.durationMinutes {
            parts.append(DayKeyFormatter.formatDuration(minutes: length))
        }
        if let place = parsed.place {
            parts.append(place)
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - When

    /// The second screen: the day, the time on the system wheel, and the length.
    private func whenStep(style: TaskColorStyle) -> some View {
        Form {
            Section {
                dayChoices
            } footer: {
                if scheduleMode == .inbox {
                    Text(recurrence == .none
                        ? "In the Inbox until you give it a day."
                        : "In the Inbox until you give it a day. It will not repeat there.")
                }
            }

            if scheduleMode != .inbox {
                Section {
                    if scheduleMode == .timeline {
                        DatePicker(
                            "Starts",
                            selection: Binding(
                                get: { startTime },
                                set: { startTime = $0; userPickedTime = true }
                            ),
                            displayedComponents: .hourAndMinute
                        )
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                    }
                    Toggle("All Day", isOn: Binding(
                        get: { scheduleMode == .allDay },
                        set: { isOn in
                            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                                scheduleMode = isOn ? .allDay : .timeline
                            }
                        }
                    ))
                } footer: {
                    if scheduleMode == .timeline {
                        let note = landingNote
                        Text("\(timeRangeWords). \(note.text).")
                            .foregroundStyle(note.isWarning ? Color.orange : Color.secondary)
                            .contentTransition(.numericText())
                    }
                }

                if scheduleMode == .timeline {
                    Section("Length") {
                        lengthChoices
                    }
                }
            }
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, 4, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: scheduleMode)
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: startMinute)
        .sheetFooterBar {
            if isNew {
                Button {
                    path = [.when, .details]
                } label: {
                    Text("More Details")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.primary)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            }
        }
        .navigationTitle("When")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { editorToolbar(isRoot: false) }
        .onAppear(perform: refreshDay)
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    /// Today, Tomorrow and the rest of the week, a calendar for any other day, and the Inbox.
    private var dayChoices: some View {
        let calendar = Calendar.current
        let week = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let chosen = calendar.startOfDay(for: selectedDate)
        let isOther = scheduleMode != .inbox && !week.contains(chosen)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if isOther {
                        ChoiceCapsule(title: DayKeyFormatter.shortDate(chosen), isOn: true) {}
                            .id("other")
                    }
                    ForEach(week, id: \.self) { day in
                        ChoiceCapsule(
                            title: TaskQuickActions.dayName(DayKeyFormatter.string(from: day)),
                            isOn: scheduleMode != .inbox && day == chosen
                        ) {
                            choose(day: day)
                        }
                        .id(day)
                    }
                    ChoiceCapsule(title: "Choose a Day", systemImage: "calendar", iconOnly: true, isOn: false) {
                        choosingDate = true
                    }
                    .popover(isPresented: $choosingDate) {
                        DatePicker(
                            "Day",
                            selection: Binding(
                                get: { selectedDate },
                                set: { choose(day: calendar.startOfDay(for: $0)) }
                            ),
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .padding()
                        .frame(width: 340)
                        .presentationCompactAdaptation(.popover)
                    }
                    ChoiceCapsule(title: "Inbox", systemImage: "tray", isOn: scheduleMode == .inbox) {
                        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                            scheduleMode = .inbox
                        }
                    }
                    .id("inbox")
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .onAppear {
                proxy.scrollTo(scheduleMode == .inbox ? AnyHashable("inbox") : isOther ? AnyHashable("other") : AnyHashable(chosen), anchor: .center)
            }
        }
        .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))
        .plannerFeedback(trigger: selectedDate)
    }

    private func choose(day: Date) {
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            selectedDate = day
            if scheduleMode == .inbox { scheduleMode = .timeline }
        }
        findFreeTime()
    }

    /// A new task whose time was not chosen takes the first stretch of its day that is free for all
    /// of its length: again when the day or the length changes.
    private func findFreeTime() {
        guard hasLoaded, isNew, !userPickedTime, appliedParse?.startMinute == nil, scheduleMode == .timeline else { return }
        let all = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        startTime = Self.dateForMinute(FreeTime.start(length: Int(durationMinutes), on: selectedDate, among: all))
    }

    /// A repeat on the task's own weekday moves with it to another day, and an end date the new day
    /// has gone past moves after it. Weekdays picked by hand stay.
    private func moveRepeat(to day: Date) {
        guard let old = repeatAnchor else { return }
        repeatAnchor = day
        repeatWeekdays = Self.weekdays(repeatWeekdays, movedFrom: old, to: day)
        if !endsRepeat || repeatEndDate < Calendar.current.startOfDay(for: day) {
            repeatEndDate = Calendar.current.date(byAdding: .month, value: 1, to: day) ?? day
        }
    }

    static func weekdays(_ weekdays: Set<Int>, movedFrom old: Date, to new: Date, calendar: Calendar = .current) -> Set<Int> {
        guard weekdays == [calendar.component(.weekday, from: old)] else { return weekdays }
        return [calendar.component(.weekday, from: new)]
    }

    private var startMinute: Int { DayKeyFormatter.minuteOfDay(from: startTime) }

    private var hasPassed: Bool {
        Calendar.current.isDateInToday(selectedDate)
            && startMinute + Int(durationMinutes) <= DayKeyFormatter.minuteOfDay(from: .now)
    }

    /// Free, or what it overlaps, or that the time has passed.
    private var landingNote: (text: String, isWarning: Bool) {
        let start = startMinute
        let end = start + Int(durationMinutes)
        // First: what else was on then no longer matters.
        if hasPassed { return ("Has passed", true) }
        let clashes = dayBlocks
            .filter { $0.startMinute < end && start < $0.startMinute + max(1, $0.durationMinutes) }
            .sorted { $0.startMinute < $1.startMinute }
            .map(\.title)
        if !clashes.isEmpty {
            let names = clashes.count == 1 ? clashes[0] : "\(clashes[0]) and \(clashes.count - 1) more"
            return ("Overlaps \(names)", true)
        }
        return ("Free", false)
    }

    /// The listed lengths as capsules, the task's own length among them, and Other for any length.
    private var lengthChoices: some View {
        let current = Int(durationMinutes)
        let presets = preferences.durationPresets
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(presets.contains(current) ? presets : (presets + [current]).sorted(), id: \.self) { minutes in
                    ChoiceCapsule(title: Self.shortLength(minutes), isOn: minutes == current) {
                        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                            durationMinutes = Double(minutes)
                        }
                    }
                    .accessibilityLabel(DayKeyFormatter.formatDuration(minutes: minutes))
                }
                ChoiceCapsule(title: "Other", isOn: false) { choosingLength = true }
                    .accessibilityLabel("Other length")
                    .popover(isPresented: $choosingLength) {
                        VStack(spacing: 8) {
                            Picker("Length", selection: Binding(
                                get: { Int(durationMinutes) },
                                set: { durationMinutes = Double($0) }
                            )) {
                                ForEach(Array(stride(from: 5, through: 720, by: 5)), id: \.self) { minutes in
                                    Text(DayKeyFormatter.formatDuration(minutes: minutes)).tag(minutes)
                                }
                            }
                            .pickerStyle(.wheel)
                            .frame(width: 220)
                            Menu("Lengths Listed") {
                                Picker("Lengths Listed", selection: durationPresetBinding) {
                                    Text("Standard, 15 min to 2 hr").tag([15, 30, 45, 60, 90, 120])
                                    Text("Pomodoro, 10 to 100 min").tag([10, 25, 50, 75, 100])
                                }
                                .pickerStyle(.inline)
                            }
                            .font(.subheadline)
                        }
                        .padding()
                        .presentationCompactAdaptation(.popover)
                    }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))
        .plannerFeedback(trigger: durationMinutes)
    }

    /// "15m", "1h", "1½h", "2h 15m".
    static func shortLength(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(minutes)m" }
        if rest == 0 { return "\(hours)h" }
        if rest == 30 { return "\(hours)½h" }
        return "\(hours)h \(rest)m"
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
            .calendarDeleteDialog(task: $deletingCalendarCopy) {
                dismiss()
            }
        }
    }

    // MARK: - Toolbar

    /// Close on the first screen only; the others have Back. Add or Done on every screen.
    @ToolbarContentBuilder
    private func editorToolbar(isRoot: Bool) -> some ToolbarContent {
        if isRoot {
            ToolbarItem(placement: .cancellationAction) {
                Group {
                    if #available(iOS 26.0, *) {
                        Button("Close", systemImage: "xmark", role: .close, action: close)
                    } else {
                        Button("Cancel", action: close)
                    }
                }
                // Asked from the ✕ itself, so the question comes out of the button that raised it
                // (as Mail does) rather than over the middle of the sheet and its Next button.
                .confirmationDialog(
                    "Discard your changes?",
                    isPresented: $showDiscardConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("Discard Changes", role: .destructive) { dismiss() }
                    Button("Keep Editing", role: .cancel) {}
                }
            }
        }

        ToolbarItem(placement: .confirmationAction) {
            SheetConfirmButton(
                title: editingTask == nil ? "Add" : "Done",
                isDisabled: titleIsEmpty,
                action: saveAndDismiss
            )
        }
    }

    private func close() {
        if hasUnsavedChanges {
            showDiscardConfirmation = true
        } else {
            dismiss()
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
            "\(energyImpact)", location
        ].joined(separator: "\u{1F}")
    }

    private var hasUnsavedChanges: Bool {
        hasLoaded && (draftSignature != initialDraftSignature || (isNew && presentation.prefilledTitle != nil))
    }

    // MARK: - Helpers

    /// The chosen day's other tasks, to say what a time overlaps, and its Wake Up: the Wake Up on the timeline,
    /// or the one set in Settings.
    private func refreshDay() {
        let all = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        let blocks = TimelineLayoutEngine.dayBlocks(from: all, on: selectedDate)
        let editingID = presentation.taskID
        dayBlocks = blocks.filter { !$0.isBookendAnchor && $0.taskID != editingID }
        wakeMinute = SpatialDragCoordinator.dayWindow(
            in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
            draggedTaskID: nil,
            fallbackWake: preferences.wakeMinuteOfDay,
            fallbackSleep: preferences.sleepMinuteOfDay
        ).wake
    }

    /// Sorts a new task into the category its title suggests, crossfading the icon to its colour.
    private func suggestCategory(for title: String) {
        let guess = TaskCategory.guess(title: title)
        guard guess != category else { return }
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            category = guess
        }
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
            location = existing.location ?? ""
        } else {
            // Whatever kind it starts as, its length is there if it is given a time.
            durationMinutes = Double(max(5, presentation.prefilledDuration))
            // Dropped on a time, it was put there on purpose.
            userPickedTime = presentation.prefilledStartMinute != nil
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
        repeatAnchor = selectedDate
    }

    private func appendNewSubtask() {
        let trimmed = newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        subtaskDrafts.append((UUID(), trimmed, false, nil))
        newSubtaskTitle = ""
        AudioHapticEngine.shared.playSelectionTick()
    }

    private func saveAndDismiss() {
        if save() != nil { dismiss() }
    }

    /// Saves the task and says where a new one went. Nil when there is no title.
    @discardableResult
    private func save() -> PlannerTask? {
        // The words read from the title leave it; the controls already show them.
        if let parsed = appliedParse {
            title = parsed.cleanedTitle
        }
        // A step typed but not yet added with Return is kept, not lost.
        appendNewSubtask()

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return nil }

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
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        task.location = place.isEmpty ? nil : place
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
            // Says where it went, which matters most when that is not the day on screen (B14).
            let words: String = switch scheduleMode {
            case .timeline:
                "Added to \(TaskQuickActions.dayName(DayKeyFormatter.string(from: selectedDate))) at \(DayKeyFormatter.formatTime(minuteOfDay: targetStartMinute ?? 0))"
            case .allDay:
                "Added to \(TaskQuickActions.dayName(DayKeyFormatter.string(from: selectedDate))), all day"
            case .inbox:
                "Added to Inbox"
            }
            UndoCenter.shared.record(words, before: [], inserting: [task.id])
        }
        try? modelContext.save()
        AudioHapticEngine.shared.playCompletionFeedback()
        onSaved?(targetDayKey)
        // The first task with an alert is when permission to send one is asked (MED-2.2).
        Task { await NotificationScheduler.shared.requestAuthorizationIfNeeded(for: task) }
        return task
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
        if existing.isCalendarCopy {
            deletingCalendarCopy = existing
        } else if existing.isExternal {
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

/// One choice in a row of capsules: filled when chosen, gray otherwise, as system bordered buttons.
private struct ChoiceCapsule: View {
    let title: String
    var systemImage: String? = nil
    var iconOnly = false
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            if let systemImage {
                if iconOnly {
                    Label(title, systemImage: systemImage).labelStyle(.iconOnly)
                } else {
                    Label(title, systemImage: systemImage)
                }
            } else {
                Text(title)
            }
        }
        .buttonBorderShape(.capsule)
        .accessibilityAddTraits(isOn ? .isSelected : [])

        if isOn {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered).tint(.primary)
        }
    }
}
