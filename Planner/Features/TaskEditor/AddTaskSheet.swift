import SwiftData
import SwiftUI

/// The sheet a task opens in: the one-line add sheet for a new task, and for one that exists a
/// sheet to read it, with the form one tap away (MAJ-4.1). More in the add sheet turns the same
/// sheet into the form, keeping what was typed.
struct TaskSheet: View {
    let presentation: TaskEditorPresentation
    var onSaved: ((_ dayKey: String?) -> Void)?

    @State private var fullForm: TaskEditorPresentation?

    var body: some View {
        if let fullForm {
            TaskEditorSheet(presentation: fullForm, onSaved: onSaved)
        } else if presentation.taskID == nil {
            AddTaskSheet(presentation: presentation, onSaved: onSaved) { form in
                fullForm = form
            }
        } else {
            TaskReadSheet(presentation: presentation, onSaved: onSaved)
        }
    }
}

/// Adding a task in one line (MAJ-4.1). What the app reads from the line (a day, a time, a length)
/// is shown beneath it, each with an × that puts the words back into the title; the title itself is
/// not changed until the task is added (B4). A small dial shows where the task will land. Where it
/// goes follows from what was typed (Q-4.1): a time puts it on a day, a day without a time makes it
/// all-day, and in the Inbox neither is needed. On a day with no time typed, it is offered the next
/// free stretch that fits (B13). Chips set the rest; More opens the whole form.
struct AddTaskSheet: View {
    let presentation: TaskEditorPresentation
    var onSaved: ((_ dayKey: String?) -> Void)?
    /// Opens the whole form with what has been set here.
    var onMore: (TaskEditorPresentation) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query(sort: \PlannerTask.createdAt) private var allTasks: [PlannerTask]

    @State private var text = ""
    /// Readings waved away, with the words they were read from. If the words change, it is read again.
    @State private var wavedAway: [ParsedTaskDetails.Kind: String] = [:]
    /// The kind guessed from the title that was waved away with ×; a different guess shows again.
    @State private var guessWavedAway: TaskCategory?
    @State private var chosenDay: DayChoice?
    @State private var chosenTime: TimeChoice?
    @State private var chosenLength: Int?
    @State private var recurrence: RecurrenceFrequency = .none
    /// One alert, at the start (MED-4.1).
    @State private var alertOffsets = Set(AppPreferences.shared.defaultAlertOffsets)
    @State private var alertAtEnd = AppPreferences.shared.defaultAlertAtEnd
    /// The title of the task Return last added, until the next is typed.
    @State private var lastAdded: String?
    @State private var choosingDate = false
    @State private var choosingTime = false
    @State private var choosingLength = false
    @State private var confirmingDiscard = false
    @State private var contentHeight: CGFloat = 0
    @FocusState private var isTyping: Bool

    enum DayChoice: Hashable {
        case day(Date)
        case inbox
    }

    enum TimeChoice: Hashable {
        case at(Int)
        case allDay
    }

    /// Where the task will go if it is added now.
    enum Landing: Equatable {
        case timed(day: Date, start: Int, length: Int)
        case allDay(Date)
        case inbox

        var day: Date? {
            switch self {
            case .timed(let day, _, _), .allDay(let day): day
            case .inbox: nil
            }
        }
    }

    private static let lengths = [15, 30, 45, 60]
    /// The sheet's own bar and grabber above the content.
    private static let chromeHeight: CGFloat = 76
    private static let dialSize: CGFloat = 76

    private var calendar: Calendar { .current }
    private var today: Date { calendar.startOfDay(for: .now) }

    // MARK: What was typed

    /// What was read from the line, kept until the line, a waved-away reading or the tasks change,
    /// so a keystroke reads the line once rather than once for every control that shows it.
    @State private var parse: ParsedTaskDetails?
    @State private var landing: Landing = .inbox
    /// The next free stretch on the landing day, for the time chip.
    @State private var freeStart = 0

    /// Everything the landing depends on.
    private struct LandingInputs: Equatable {
        var parse: ParsedTaskDetails?
        var day: DayChoice?
        var time: TimeChoice?
        var length: Int?
        var tasks: Int
    }

    private func readLine() -> ParsedTaskDetails? {
        let everything = TaskTitleParser.parse(text)
        let ignoring = Set(wavedAway.filter { everything?.matchedText[$0.key] == $0.value }.keys)
        return ignoring.isEmpty ? everything : TaskTitleParser.parse(text, ignoring: ignoring)
    }

    private var title: String {
        (parse?.cleanedTitle ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var typedDay: Date? {
        parse?.dayOffset.flatMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    /// The day the sheet was opened on, or nil when it was opened from the Inbox.
    private var openedDay: Date? {
        guard !presentation.prefilledInbox else { return nil }
        return presentation.prefilledDayKey.flatMap { DayKeyFormatter.date(from: $0) }.map { calendar.startOfDay(for: $0) } ?? today
    }

    private var length: Int {
        chosenLength ?? parse?.durationMinutes ?? max(5, presentation.prefilledDuration)
    }

    private func findLanding() -> Landing {
        let day: Date? = switch chosenDay {
        case .day(let chosen): chosen
        case .inbox: nil
        case nil: typedDay ?? openedDay
        }
        switch chosenTime {
        case .allDay: return .allDay(day ?? today)
        case .at(let minute): return .timed(day: day ?? today, start: minute, length: length)
        case nil: break
        }
        if let typed = parse?.startMinute, chosenDay != .inbox {
            return .timed(day: day ?? today, start: typed, length: length)
        }
        guard let day else { return .inbox }
        if (typedDay != nil && chosenDay == nil) || presentation.prefilledAllDay {
            return .allDay(day)
        }
        if let start = presentation.prefilledStartMinute, day == openedDay {
            return .timed(day: day, start: start, length: length)
        }
        return .timed(day: day, start: nextFree(on: day), length: length)
    }

    private func nextFree(on day: Date) -> Int {
        FreeTime.start(length: length, on: day, among: allTasks)
    }

    /// The kind of task guessed from the title, shown as a guess that can be waved away (MED-4.4).
    private var guess: TaskCategory? {
        guard IconSuggestionEngine.suggestion(for: title) != nil else { return nil }
        let guess = TaskCategory.guess(title: title)
        return guess == guessWavedAway ? nil : guess
    }
    private var category: TaskCategory { guess ?? .misc }
    private var symbol: String { guess == nil ? "checklist" : IconSuggestionEngine.suggestSymbol(for: title) }
    private var accent: Color { TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor }

    // MARK: The sheet

    private func refreshLanding() {
        landing = findLanding()
        freeStart = nextFree(on: landing.day ?? today)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                field
                understood
                landingRow
                chips
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            .navigationTitle("New Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .presentationDetents(contentHeight > 0 ? [.height(contentHeight + Self.chromeHeight)] : [.medium])
        .interactiveDismissDisabled(!text.trimmingCharacters(in: .whitespaces).isEmpty)
        .onAppear { isTyping = true }
        .onChange(of: text, initial: true) { parse = readLine() }
        .onChange(of: wavedAway) { parse = readLine() }
        .onChange(
            of: LandingInputs(parse: parse, day: chosenDay, time: chosenTime, length: chosenLength, tasks: allTasks.count),
            initial: true
        ) { refreshLanding() }
        .onChange(of: parse?.dayOffset) { _, new in if new != nil { chosenDay = nil } }
        .onChange(of: parse?.startMinute) { _, new in if new != nil { chosenTime = nil } }
        .onChange(of: parse?.durationMinutes) { _, new in if new != nil { chosenLength = nil } }
        .onChange(of: text) { _, new in if !new.isEmpty { lastAdded = nil } }
    }

    private var field: some View {
        TextField("New task", text: $text)
            .font(.body)
            .focused($isTyping)
            .submitLabel(.next)
            .onSubmit(addAndContinue)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(Color(.tertiarySystemFill), in: .capsule)
            .accessibilityHint("A day, a time and a length typed here are understood. Return adds the task and starts the next.")
    }

    /// What was read from the line, each with an × that keeps its words in the title.
    @ViewBuilder
    private var understood: some View {
        let kinds = ParsedTaskDetails.Kind.allCases.filter { parse?.matchedText[$0] != nil }
        if !kinds.isEmpty || guess != nil {
            HStack(spacing: 8) {
                if let guess {
                    guessChip(guess)
                }
                ForEach(kinds, id: \.self) { kind in
                    Button {
                        AudioHapticEngine.shared.playSelectionTick()
                        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                            wavedAway[kind] = parse?.matchedText[kind]
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(reading(kind))
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .imageScale(.small)
                        }
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(accent.opacity(0.32), in: .capsule)
                        .contentShape(.capsule)
                    }
                    // Plain, so the words keep full contrast: a bordered button draws them in the tint.
                    .buttonStyle(.plain)
                    .accessibilityLabel(reading(kind))
                    .accessibilityHint("Keeps “\(parse?.matchedText[kind] ?? "")” in the title instead.")
                }
            }
            .transition(.opacity)
        }
    }

    /// The kind guessed from the title, in its colour, with an × that leaves the task unsorted.
    private func guessChip(_ guess: TaskCategory) -> some View {
        let style = TaskColorStyle(token: guess.colorToken)
        return Button {
            AudioHapticEngine.shared.playSelectionTick()
            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                guessWavedAway = guess
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: guess.symbol)
                    .font(.caption.weight(.semibold))
                Text(guess.name)
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .imageScale(.small)
            }
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(style.badgeColor.opacity(0.32), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(guess.name), guessed from the title")
        .accessibilityHint("Removes the guess.")
    }

    private func reading(_ kind: ParsedTaskDetails.Kind) -> String {
        switch kind {
        case .day: typedDay.map { Self.dayName($0) } ?? ""
        case .time: parse?.startMinute.map { DayKeyFormatter.formatTime(minuteOfDay: $0) } ?? ""
        case .length: parse?.durationMinutes.map { DayKeyFormatter.formatDuration(minutes: $0) } ?? ""
        }
    }

    /// A small dial with the task where it will land, and one line that says so.
    private var landingRow: some View {
        HStack(spacing: 14) {
            landingDial
                .frame(width: Self.dialSize, height: Self.dialSize)
                .accessibilityHidden(true)
            Text(landingLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.updatesFrequently)
        }
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: landing)
    }

    @ViewBuilder
    private var landingDial: some View {
        if let day = landing.day {
            let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
            let window = SpatialDragCoordinator.dayWindow(
                in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
                draggedTaskID: nil,
                fallbackWake: AppPreferences.shared.wakeMinuteOfDay,
                fallbackSleep: AppPreferences.shared.sleepMinuteOfDay
            )
            // The day in gray and the new task in its colour, laid out among the others as it will be.
            let others = DayDialPill.pills(
                for: blocks,
                on: day,
                now: .now,
                nowSecond: DayKeyFormatter.secondOfDay(from: .now, calendar: calendar),
                colorScheme: colorScheme
            ).map { pill in
                var gray = pill
                gray.state = .upcoming
                return gray
            }
            let newPill: [DayDialPill] = if case .timed(_, let start, let length) = landing {
                [DayDialPill(
                    id: "new",
                    startMinute: start,
                    endMinute: min(1440, start + length),
                    color: TaskColorStyle(token: category.colorToken).badgeColor,
                    onColor: TaskColorStyle(token: category.colorToken).onBadgeColor(colorScheme: colorScheme),
                    symbol: symbol,
                    state: .done
                )]
            } else {
                []
            }
            DayDial(
                pills: others + newPill,
                wakeMinute: window.wake,
                sleepMinute: window.sleep,
                diameter: Self.dialSize,
                showsHours: false
            ) { _ in
                if case .allDay = landing {
                    Image(systemName: "sun.max")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .allowsHitTesting(false)
        } else {
            Image(systemName: "tray")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: Self.dialSize * 0.75, height: Self.dialSize * 0.75)
                .background(Color(.tertiarySystemFill), in: .circle)
        }
    }

    private var landingLine: String {
        if text.trimmingCharacters(in: .whitespaces).isEmpty, let lastAdded {
            return "Added “\(lastAdded)”. Type the next, or close."
        }
        switch landing {
        case .inbox:
            return "Inbox, with no day yet."
        case .allDay(let day):
            return "\(Self.dayName(day)), all day."
        case .timed(let day, let start, let length):
            let range = "\(Self.dayName(day)), \(DayKeyFormatter.formatTime(minuteOfDay: start)) to \(DayKeyFormatter.formatTime(minuteOfDay: (start + length) % 1440))"
            let clashes = overlapping(day: day, start: start, length: length)
            if !clashes.isEmpty {
                let names = clashes.count <= 2
                    ? clashes.formatted(.list(type: .and))
                    : "\(clashes[0]) and \(clashes.count - 1) others"
                return "\(range). Overlaps \(names)."
            }
            if calendar.isDateInToday(day), start + length <= DayKeyFormatter.minuteOfDay(from: .now) {
                return "\(range). That time has passed."
            }
            if chosenTime == nil, parse?.startMinute == nil, presentation.prefilledStartMinute == nil {
                return "\(range), the next free time."
            }
            return "\(range). Free."
        }
    }

    private func overlapping(day: Date, start: Int, length: Int) -> [String] {
        TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
            .filter { !$0.isBookendAnchor }
            .filter { $0.startMinute < start + length && start < $0.startMinute + max(1, $0.durationMinutes) }
            .sorted { $0.startMinute < $1.startMinute }
            .map(\.title)
    }

    /// "Today", "Tomorrow", a weekday this week, else the date.
    private static func dayName(_ day: Date) -> String {
        TaskQuickActions.dayName(DayKeyFormatter.string(from: day))
    }

    // MARK: Chips

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                dayChip
                if landing != .inbox { timeChip }
                if case .allDay = landing {} else { lengthChip }
                if landing != .inbox { repeatChip }
                if case .timed = landing { alertChip }
                Button {
                    onMore(fullFormPresentation)
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .accessibilityHint("Opens every detail: notes, steps, icon and colour.")
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(.primary)
            .labelStyle(.titleAndIcon)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private var dayChip: some View {
        Menu {
            Picker("Day", selection: Binding<Date?>(
                get: { landing.day },
                set: { day in
                    if let day {
                        chosenDay = .day(day)
                    } else {
                        chosenDay = .inbox
                        chosenTime = nil
                    }
                }
            )) {
                ForEach(0..<7, id: \.self) { offset in
                    let day = calendar.date(byAdding: .day, value: offset, to: today) ?? today
                    Text(Self.dayName(day)).tag(Optional(day))
                }
                if let day = landing.day, (calendar.dateComponents([.day], from: today, to: day).day ?? 0) >= 7
                    || day < today {
                    Text(DayKeyFormatter.shortDate(day)).tag(Optional(day))
                }
                Text("Inbox").tag(Date?.none)
            }
            .pickerStyle(.inline)
            Button("Choose a Day…", systemImage: "calendar") { choosingDate = true }
        } label: {
            Label(landing.day.map { Self.dayName($0) } ?? "Inbox", systemImage: landing.day == nil ? "tray" : "calendar")
        }
        .accessibilityLabel("Day, \(landing.day.map { Self.dayName($0) } ?? "Inbox")")
        .popover(isPresented: $choosingDate) {
            DatePicker(
                "Day",
                selection: Binding(
                    get: { landing.day ?? today },
                    set: { chosenDay = .day(calendar.startOfDay(for: $0)) }
                ),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            .padding()
            .frame(width: 340)
            .presentationCompactAdaptation(.popover)
        }
    }

    private var currentStart: Int? {
        if case .timed(_, let start, _) = landing { return start }
        return nil
    }

    private var timeChip: some View {
        let day = landing.day ?? today
        let free = freeStart
        return Menu {
            Picker("Time", selection: Binding<TimeChoice>(
                get: { currentStart.map(TimeChoice.at) ?? .allDay },
                set: { choice in
                    if chosenDay == .inbox { chosenDay = nil }
                    chosenTime = choice
                }
            )) {
                Text("Next Free Time, \(DayKeyFormatter.formatTime(minuteOfDay: free))").tag(TimeChoice.at(free))
                if let start = currentStart, start != free {
                    Text(DayKeyFormatter.formatTime(minuteOfDay: start)).tag(TimeChoice.at(start))
                }
                Text("All Day").tag(TimeChoice.allDay)
            }
            .pickerStyle(.inline)
            Button("Choose a Time…", systemImage: "clock") { choosingTime = true }
        } label: {
            Label(currentStart.map { DayKeyFormatter.formatTime(minuteOfDay: $0) } ?? "All Day", systemImage: "clock")
        }
        .accessibilityLabel("Time, \(currentStart.map { DayKeyFormatter.formatTime(minuteOfDay: $0) } ?? "all day")")
        .popover(isPresented: $choosingTime) {
            DatePicker(
                "Time",
                selection: Binding(
                    get: { Self.date(atMinute: currentStart ?? free, on: day) },
                    set: { chosenTime = .at(DayKeyFormatter.minuteOfDay(from: $0)) }
                ),
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            .padding()
            .presentationCompactAdaptation(.popover)
        }
    }

    private var lengthChip: some View {
        Menu {
            Picker("Length", selection: Binding<Int>(
                get: { length },
                set: { chosenLength = $0 }
            )) {
                ForEach(Self.lengths, id: \.self) { minutes in
                    Text(DayKeyFormatter.formatDuration(minutes: minutes)).tag(minutes)
                }
                if !Self.lengths.contains(length) {
                    Text(DayKeyFormatter.formatDuration(minutes: length)).tag(length)
                }
            }
            .pickerStyle(.inline)
            Button("Other…", systemImage: "timer") { choosingLength = true }
        } label: {
            Label(DayKeyFormatter.formatDuration(minutes: length), systemImage: "timer")
        }
        .accessibilityLabel("Length, \(DayKeyFormatter.formatDuration(minutes: length))")
        .popover(isPresented: $choosingLength) {
            Picker("Length", selection: Binding<Int>(
                get: { length },
                set: { chosenLength = $0 }
            )) {
                ForEach(Array(stride(from: 5, through: 720, by: 5)), id: \.self) { minutes in
                    Text(DayKeyFormatter.formatDuration(minutes: minutes)).tag(minutes)
                }
            }
            .pickerStyle(.wheel)
            .frame(width: 220)
            .padding()
            .presentationCompactAdaptation(.popover)
        }
    }

    private var repeatChip: some View {
        Menu {
            Picker("Repeat", selection: $recurrence) {
                ForEach(RecurrenceFrequency.allCases) { frequency in
                    Text(frequency.displayName).tag(frequency)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(recurrence == .none ? "Repeat" : recurrence.shortName, systemImage: "repeat")
        }
        .accessibilityLabel("Repeat, \(recurrence.displayName)")
    }

    private var alertChip: some View {
        let count = alertOffsets.count + (alertAtEnd ? 1 : 0)
        let name: String = switch count {
        case 0: "No Alert"
        case 1 where alertOffsets == [0]: "At Start"
        case 1 where alertAtEnd: "At End"
        case 1: "1 Alert"
        default: "\(count) Alerts"
        }
        return Menu {
            alertToggle("At Start", offset: 0)
            alertToggle("5 Minutes Before", offset: -5)
            alertToggle("15 Minutes Before", offset: -15)
            Toggle("At End", isOn: $alertAtEnd)
                .menuActionDismissBehavior(.disabled)
        } label: {
            Label(name, systemImage: count == 0 ? "bell.slash" : "bell")
        }
        .accessibilityLabel("Alerts, \(name)")
    }

    private func alertToggle(_ title: String, offset: Int) -> some View {
        Toggle(title, isOn: Binding(
            get: { alertOffsets.contains(offset) },
            set: { on in
                if on { alertOffsets.insert(offset) } else { alertOffsets.remove(offset) }
            }
        ))
        .menuActionDismissBehavior(.disabled)
    }

    // MARK: Bar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        let isEmpty = title.isEmpty
        ToolbarItem(placement: .cancellationAction) {
            Group {
                if #available(iOS 26.0, *) {
                    Button("Close", systemImage: "xmark", role: .close, action: close)
                } else {
                    Button("Cancel", action: close)
                }
            }
            .confirmationDialog("Discard this task?", isPresented: $confirmingDiscard) {
                Button("Discard Task", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            SheetConfirmButton(title: "Add", isDisabled: isEmpty, action: addAndClose)
        }
    }

    private func close() {
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            dismiss()
        } else {
            confirmingDiscard = true
        }
    }

    // MARK: Adding

    private func addAndClose() {
        if add() { dismiss() }
    }

    /// Return adds the task and clears the line for the next (KEEP-8.1).
    private func addAndContinue() {
        let added = title
        guard add() else { return }
        lastAdded = added
        text = ""
        wavedAway = [:]
        guessWavedAway = nil
        chosenDay = nil
        chosenTime = nil
        chosenLength = nil
        recurrence = .none
        alertOffsets = Set(AppPreferences.shared.defaultAlertOffsets)
        alertAtEnd = AppPreferences.shared.defaultAlertAtEnd
        isTyping = true
    }

    @discardableResult
    private func add() -> Bool {
        let title = title
        guard !title.isEmpty else { return false }
        let landing = landing
        let task = PlannerTask(
            title: title,
            iconName: symbol,
            category: category,
            durationMinutes: length,
            alertOffsets: alertOffsets.sorted(by: >),
            alertAtEnd: alertAtEnd
        )
        switch landing {
        case .timed(let day, let start, _):
            task.dayKey = DayKeyFormatter.string(from: day)
            task.startMinuteOfDay = start
            task.recurrence = recurrence
            task.energyImpact = AppPreferences.shared.energyImpact(forNewTaskTitled: title)
        case .allDay(let day):
            task.dayKey = DayKeyFormatter.string(from: day)
            task.isAllDay = true
            task.recurrence = recurrence
            // All-day tasks alert at Wake Up unless the form says otherwise (MED-4.5).
            task.allDayAlertOn = true
        case .inbox:
            break
        }
        modelContext.insert(task)
        try? modelContext.save()
        // Says where it went, which matters most when that is not the day on screen (B14).
        UndoCenter.shared.record(Self.addedMessage(landing), before: [], inserting: [task.id])
        AudioHapticEngine.shared.playCompletionFeedback()
        onSaved?(task.dayKey)
        // The first task with an alert is when permission to send one is asked (MED-2.2).
        Task { await NotificationScheduler.shared.requestAuthorizationIfNeeded(for: task) }
        return true
    }

    private static func addedMessage(_ landing: Landing) -> String {
        switch landing {
        case .timed(let day, let start, _):
            "Added to \(dayName(day)) at \(DayKeyFormatter.formatTime(minuteOfDay: start))"
        case .allDay(let day):
            "Added to \(dayName(day)), all day"
        case .inbox:
            "Added to Inbox"
        }
    }

    /// What More hands the form: everything set here, with the title as it will be saved.
    private var fullFormPresentation: TaskEditorPresentation {
        var form = TaskEditorPresentation()
        form.prefilledTitle = title
        form.prefilledDuration = length
        form.prefilledRecurrence = recurrence
        form.prefilledAlertOffsets = alertOffsets.sorted(by: >)
        form.prefilledAlertAtEnd = alertAtEnd
        switch landing {
        case .timed(let day, let start, _):
            form.prefilledDayKey = DayKeyFormatter.string(from: day)
            form.prefilledStartMinute = start
        case .allDay(let day):
            form.prefilledDayKey = DayKeyFormatter.string(from: day)
            form.prefilledAllDay = true
        case .inbox:
            form.prefilledInbox = true
        }
        return form
    }

    private static func date(atMinute minute: Int, on day: Date) -> Date {
        Calendar.current.date(byAdding: .minute, value: minute, to: Calendar.current.startOfDay(for: day)) ?? day
    }
}
