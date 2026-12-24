import SwiftData
import SwiftUI

/// A task opens to read (MAJ-4.1): the whole title, when it is, its steps to tick and its notes,
/// at half height. Beside when it is, a small dial of its day shows where it sits among the rest.
/// Edit is one tap away and opens the form over it, as Calendar does, so Cancel comes back here;
/// the More menu holds the moves the row's hold menu has, and the commonest are buttons at the
/// bottom: to the next day, Duplicate, and Focus while the task can be focused on. It acts on the
/// day it was opened from, for a repeating task too (B1).
struct TaskReadSheet: View {
    let presentation: TaskEditorPresentation
    var onSaved: ((_ dayKey: String?) -> Void)?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Just this task, not every task in the store.
    @Query private var tasks: [PlannerTask]
    /// The rest of the store, for the day's dial.
    @Query private var allTasks: [PlannerTask]

    @State private var isEditing = false
    @State private var isFocusing = false
    @State private var askingRecurringDelete = false
    @State private var deletingCalendarCopy: PlannerTask?

    init(presentation: TaskEditorPresentation, onSaved: ((_ dayKey: String?) -> Void)? = nil) {
        self.presentation = presentation
        self.onSaved = onSaved
        let id = presentation.taskID ?? UUID()
        _tasks = Query(filter: #Predicate<PlannerTask> { $0.id == id })
    }

    private var task: PlannerTask? { tasks.first }

    /// The day the task was opened on for a repeating task (which of its times this is); any
    /// other task's own day, so a move made in Edit shows here at once.
    private var dayKey: String? {
        guard let task, task.recurrence != .none else { return task?.dayKey ?? presentation.prefilledDayKey }
        return presentation.prefilledDayKey ?? task.dayKey
    }

    private var todayKey: String { DayKeyFormatter.string(from: Date()) }

    /// Deleted, hidden, or taken off this day: nothing is left here to read.
    private var isGone: Bool {
        guard let task else { return true }
        if task.isHiddenLocally { return true }
        if let dayKey, task.excludedDayKeys.contains(dayKey) { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Group {
                if let task, !isGone {
                    page(task)
                } else {
                    Color.clear
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $isEditing) {
            TaskEditorSheet(presentation: presentation, onSaved: onSaved)
                .plannerSheetTint()
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        // Opened over this sheet; the session is the app's, and runs on once Focus is closed.
        .fullScreenCover(isPresented: $isFocusing) {
            if let task, let session = FocusSessionStore.shared.session, session.taskID == task.id {
                FocusTimerView(task: task, session: session) { isFocusing = false }
            }
        }
        // Deleted from the form, or a repeating task's day taken out: close too.
        .onChange(of: isGone) { _, gone in
            if gone { dismiss() }
        }
    }

    // MARK: Page

    private func page(_ task: PlannerTask) -> some View {
        let style = TaskColorStyle(token: task.colorToken)
        return List {
            Section {
                heading(task, style: style)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))

            Section {
                if let day = dialDay(task) {
                    whenWithDial(task, on: day)
                } else {
                    LabeledContent("When") {
                        VStack(alignment: .trailing, spacing: 2) {
                            ForEach(whenLines(task), id: \.self) { Text($0) }
                        }
                        .monospacedDigit()
                    }
                    // Read as one: "When, Today, 18 December, 9:00 to 10:30".
                    .accessibilityElement(children: .combine)
                }
                if let place = task.location {
                    LabeledContent("Place", value: place)
                }
                if task.recurrence != .none {
                    LabeledContent("Repeat", value: task.repeatWords())
                }
                if !task.isInbox, !task.isBookendAnchor {
                    LabeledContent("Alert", value: alertText(task))
                }
                if task.isExternal {
                    LabeledContent("Copied From", value: task.externalSource == .appleReminders ? "Reminders" : "Calendar")
                }
            }

            if !task.subtasks.isEmpty {
                Section("Steps") {
                    ForEach(task.sortedSubtasks) { step in
                        stepRow(step, style: style)
                    }
                }
            }

            let notes = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty {
                Section("Notes") {
                    Text(notes)
                        .textSelection(.enabled)
                    ForEach(Self.links(in: notes), id: \.self) { url in
                        Link(destination: url) {
                            Label(url.host() ?? url.absoluteString, systemImage: "link")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .sheetFooterBar {
            quickButtons(task, style: style)
        }
    }

    /// The day on the dial: a task with a time on a day. An all-day one is not on the line, and
    /// one in the Inbox has no day.
    private func dialDay(_ task: PlannerTask) -> Date? {
        guard let dayKey, !task.isInbox, !task.isAllDay, task.startMinuteOfDay != nil else { return nil }
        return DayKeyFormatter.date(from: dayKey)
    }

    /// When, as the day's dial with this task picked out, and beside it the day and the time.
    private func whenWithDial(_ task: PlannerTask, on day: Date) -> some View {
        let lines = whenLines(task)
        return HStack(spacing: 16) {
            MiniDayDial(date: day, allTasks: allTasks, diameter: 76, highlight: task.id)
            VStack(alignment: .leading, spacing: 3) {
                Text(lines.first ?? "")
                    .font(.body.weight(.semibold))
                ForEach(lines.dropFirst(), id: \.self) { line in
                    Text(line)
                        .foregroundStyle(PlannerTheme.inkSecondary)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        // The line beneath starts at the row's edge, as under the rows below, not at the words.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        // Read as one: "When, Today, 18 December, 9:00 to 10:30".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("When")
        .accessibilityValue(lines.joined(separator: ", "))
    }

    /// The commonest moves, a tap away: to the next day, Duplicate, and Focus while the task can
    /// be focused on, the one that stands out. Not for the Inbox (no day) or Wake Up and Bedtime.
    /// The first two in words, or, when the words do not fit (large text), in symbols.
    @ViewBuilder
    private func quickButtons(_ task: PlannerTask, style: TaskColorStyle) -> some View {
        if let dayKey, !task.isInbox, !task.isBookendAnchor {
            ViewThatFits(in: .horizontal) {
                quickRow(task, on: dayKey, style: style, compact: false)
                quickRow(task, on: dayKey, style: style, compact: true)
            }
            .lineLimit(1)
            .controlSize(.large)
            .tint(Color.plannerAppTint)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }

    private func quickRow(_ task: PlannerTask, on dayKey: String, style: TaskColorStyle, compact: Bool) -> some View {
        HStack(spacing: 10) {
            Group {
                if let nextKey = Self.dayAfter(dayKey) {
                    Button {
                        TaskQuickActions.move(task, from: dayKey, toDay: nextKey, in: modelContext)
                        AudioHapticEngine.shared.playSelectionTick()
                        dismiss()
                    } label: {
                        Label(TaskQuickActions.dayName(nextKey), systemImage: "arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("Move to \(TaskQuickActions.dayName(nextKey))")
                }
                Button {
                    TaskQuickActions.duplicate(task, on: dayKey, in: modelContext)
                    AudioHapticEngine.shared.playSelectionTick()
                    dismiss()
                } label: {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                        .frame(maxWidth: .infinity)
                }
            }
            .nativeSecondaryButton()
            .labelStyle(QuickButtonLabelStyle(compact: compact))
            if canFocus(task) {
                Button {
                    FocusSessionStore.shared.open(task, present: false)
                    isFocusing = true
                } label: {
                    Label("Focus", systemImage: "timer")
                        .frame(maxWidth: .infinity)
                }
                .nativeProminentButton(tint: style.badgeColor.fillUnderWhite)
                .labelStyle(.titleAndIcon)
            }
        }
    }

    /// The day after the one the task was opened on.
    static func dayAfter(_ dayKey: String) -> String? {
        DayKeyFormatter.date(from: dayKey)
            .flatMap { Calendar.current.date(byAdding: .day, value: 1, to: $0) }
            .map { DayKeyFormatter.string(from: $0) }
    }

    /// The task's symbol in its pill, the whole title, its kind, and its tick.
    private func heading(_ task: PlannerTask, style: TaskColorStyle) -> some View {
        let isDone = isCompleted(task)
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: task.iconName)
                .font(.title3.weight(.semibold))
                .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                .frame(width: 40, height: 54)
                .background(style.badgeColor.opacity(isDone ? 0.5 : 1), in: .capsule)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(isDone ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                    .strikethrough(isDone)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(task.category.name)
                    .font(.subheadline)
                    .foregroundStyle(PlannerTheme.inkSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !task.isBookendAnchor {
                Button {
                    toggleCompleted(task)
                } label: {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                        .font(.title)
                        .foregroundStyle(isDone ? style.badgeColor : Color(uiColor: .tertiaryLabel))
                        .contentTransition(.symbolEffect(.replace))
                        .contentShape(.circle.inset(by: -8))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isDone ? "Mark incomplete" : "Mark complete")
            }
        }
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: isDone)
    }

    /// A step, ticked here and saved at once.
    private func stepRow(_ step: TaskSubtask, style: TaskColorStyle) -> some View {
        Button {
            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                step.isCompleted.toggle()
                try? modelContext.save()
            }
            if step.isCompleted {
                AudioHapticEngine.shared.playCompletionFeedback()
            } else {
                AudioHapticEngine.shared.playSelectionTick()
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: step.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(step.isCompleted ? style.badgeColor : Color(uiColor: .tertiaryLabel))
                    .contentTransition(.symbolEffect(.replace))
                Text(step.displayTitle)
                    .foregroundStyle(step.isCompleted ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                    .strikethrough(step.isCompleted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(step.displayTitle)
        .accessibilityValue(step.isCompleted ? "Done" : "Not done")
    }

    // MARK: Bar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if #available(iOS 26.0, *) {
                Button("Close", systemImage: "xmark", role: .close) { dismiss() }
            } else {
                Button("Close") { dismiss() }
            }
        }
        if let task, !isGone {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { isEditing = true }
            }
            if !task.isBookendAnchor {
                ToolbarItem(placement: .primaryAction) {
                    moreMenu(task)
                }
            }
        }
    }

    /// The moves the row's hold menu has, for the day the task was opened on.
    private func moreMenu(_ task: PlannerTask) -> some View {
        Menu {
            if let dayKey {
                let nextKey = Calendar.current.date(byAdding: .day, value: 1, to: DayKeyFormatter.date(from: dayKey) ?? Date())
                    .map { DayKeyFormatter.string(from: $0) }
                if dayKey != todayKey {
                    Button("Move to Today", systemImage: "arrow.uturn.backward") {
                        TaskQuickActions.move(task, from: dayKey, toDay: todayKey, in: modelContext)
                        dismiss()
                    }
                }
                if let nextKey, nextKey != todayKey {
                    Button("Move to \(TaskQuickActions.dayName(nextKey))", systemImage: "arrow.right") {
                        TaskQuickActions.move(task, from: dayKey, toDay: nextKey, in: modelContext)
                        dismiss()
                    }
                }
                Button("Move to Inbox", systemImage: "tray") {
                    TaskQuickActions.moveToInbox(task, from: dayKey, in: modelContext)
                    dismiss()
                }
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    TaskQuickActions.duplicate(task, on: dayKey, in: modelContext)
                    dismiss()
                }
                Divider()
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                delete(task)
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .recurringDeleteDialog(
            isPresented: $askingRecurringDelete,
            task: task,
            on: dayKey.flatMap { DayKeyFormatter.date(from: $0) } ?? Date()
        ) {
            dismiss()
        }
        .calendarDeleteDialog(task: $deletingCalendarCopy) {
            dismiss()
        }
    }

    // MARK: Words

    /// When the task is, in two lines: the day, then the time with its length.
    private func whenLines(_ task: PlannerTask) -> [String] {
        guard let dayKey, !task.isInbox else { return ["Inbox, no day yet"] }
        let day = Self.dayWords(dayKey)
        guard !task.isAllDay, let start = task.startMinuteOfDay else { return [day, "All day"] }
        if task.isBookendAnchor {
            return [day, DayKeyFormatter.formatTime(minuteOfDay: start % 1440)]
        }
        // The range carries its length: "9:00–10:30 (1 hr, 30 min)".
        return [day, DayKeyFormatter.formatTimeRange(startMinute: start, durationMinutes: task.durationMinutes)]
    }

    /// Today, Tomorrow or a weekday when near, else the date; the year only if it is not this one.
    static func dayWords(_ dayKey: String) -> String {
        let near = TaskQuickActions.dayName(dayKey)
        guard let date = DayKeyFormatter.date(from: dayKey) else { return near }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) || calendar.isDateInTomorrow(date) || calendar.isDateInYesterday(date) {
            return "\(near), \(date.formatted(.dateTime.day().month(.wide)))"
        }
        if calendar.component(.year, from: date) != calendar.component(.year, from: .now) {
            return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// The alerts in words, earliest first: before the start, at the start, at the end. An offset is
    /// minutes from the start, so one before it is negative (-15 is 15 minutes before).
    static func alertWords(offsets: [Int], atEnd: Bool) -> String {
        var parts = offsets.sorted().map { offset in
            offset == 0 ? "At start" : "\(DayKeyFormatter.formatDuration(minutes: abs(offset))) before"
        }
        if atEnd { parts.append("At end") }
        guard !parts.isEmpty else { return "None" }
        return parts.joined(separator: ", ")
    }

    private func alertText(_ task: PlannerTask) -> String {
        if task.isAllDay {
            guard task.allDayAlertOn else { return "None" }
            return task.allDayAlertMinute.map { DayKeyFormatter.formatTime(minuteOfDay: $0) } ?? "At Wake Up"
        }
        return Self.alertWords(offsets: task.alertOffsets, atEnd: task.alertAtEnd)
    }

    /// The web links in the notes, each once, to open as buttons.
    static func links(in notes: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var seen = Set<URL>()
        return detector.matches(in: notes, range: NSRange(notes.startIndex..., in: notes)).compactMap { match in
            guard let url = match.url, url.scheme == "http" || url.scheme == "https", seen.insert(url).inserted else { return nil }
            return url
        }
    }

    // MARK: Acting

    private func isCompleted(_ task: PlannerTask) -> Bool {
        if let dayKey, !task.isInbox { return task.isCompleted(on: dayKey) }
        return task.isCompleted
    }

    private func toggleCompleted(_ task: PlannerTask) {
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            if let dayKey, !task.isInbox {
                task.toggleCompleted(on: dayKey)
            } else {
                task.isCompleted.toggle()
            }
            try? modelContext.save()
        }
        if isCompleted(task) {
            AudioHapticEngine.shared.playCompletionFeedback()
        } else {
            AudioHapticEngine.shared.playSelectionTick()
        }
    }

    private func canFocus(_ task: PlannerTask) -> Bool {
        guard let start = task.startMinuteOfDay, !task.isAllDay, !task.isBookendAnchor, let dayKey else { return false }
        return FocusTimerView.isFocusable(
            startMinute: start,
            durationMinutes: task.durationMinutes,
            isToday: dayKey == todayKey,
            nowSecond: DayKeyFormatter.secondOfDay(from: Date())
        )
    }

    /// As the row's Delete: a repeating task asks which; anything else goes, with Undo.
    private func delete(_ task: PlannerTask) {
        if task.isCalendarCopy {
            deletingCalendarCopy = task
            return
        }
        if task.recurrence != .none, !task.isExternal {
            askingRecurringDelete = true
            return
        }
        UndoCenter.shared.record("Deleted \(task.title)", before: [task])
        if task.isExternal {
            task.isHiddenLocally = true
        } else {
            modelContext.delete(task)
        }
        try? modelContext.save()
        AudioHapticEngine.shared.playDeleteFeedback()
        dismiss()
    }
}

/// A quick button's words, or, when they do not fit, its symbol.
private struct QuickButtonLabelStyle: LabelStyle {
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        if compact {
            configuration.icon
        } else {
            configuration.title
        }
    }
}
