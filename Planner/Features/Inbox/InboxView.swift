import SwiftData
import SwiftUI

/// How the Inbox is ordered (MED-8.3).
enum InboxSort: String, CaseIterable, Identifiable {
    case added, title, length

    var id: String { rawValue }

    var name: String {
        switch self {
        case .added: "Date Added"
        case .title: "Title"
        case .length: "Length"
        }
    }
}

/// Tasks without a time, waiting to be planned (section 8). A system list: a line to type into,
/// each task with its length and a Plan button, the done ones beneath. Search, Sort and Select
/// for a long list; every change can be undone.
struct InboxView: View {
    let onCreateInboxTask: () -> Void
    let onEditTask: (PlannerTask) -> Void
    /// Hold and drag on a row: reports the finger in global coordinates, so the task can be rested
    /// on the Today tab and dropped at a time there.
    let onDragTask: (PlannerTask, CGPoint) -> Void
    let onDragTaskEnded: () -> Void
    /// Told when choosing several starts and ends, so the bar above the tabs can step aside for
    /// the selection's own bar.
    var onSelectingChanged: (Bool) -> Void = { _ in }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isCaptureFocused: Bool

    /// Inbox tasks only (no day), filtered by the store rather than in Swift over every task.
    @Query(
        filter: #Predicate<PlannerTask> { $0.dayKey == nil && !$0.isHiddenLocally },
        sort: \PlannerTask.createdAt,
        order: .reverse,
        animation: PlannerMotion.quick
    ) private var inboxTasks: [PlannerTask]

    @AppStorage("inboxSort") private var sort: InboxSort = .added
    @State private var quickCaptureText = ""
    @State private var searchText = ""
    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<UUID> = []
    /// The task being given a time, while its Plan sheet is open.
    @State private var plan: TaskPlan?
    /// Something worth asking about the task just planned, at most one thing.
    @State private var asked: (question: TimingQuestion, advisor: TaskTimingAdvisor)?
    /// Rows just ticked: their circle fills at once, and the row moves to Completed a moment later.
    @State private var ticked: Set<UUID> = []
    /// Set for a moment after a line is added: the list's update takes the field's focus, and this
    /// hands it straight back so the keyboard stays for the next line.
    @State private var keepTyping = false
    /// Done tasks fold away beneath a heading, as in Reminders; open while looking at them.
    @State private var showsCompleted = false

    private var isSelecting: Bool { editMode.isEditing }

    private func matches(_ task: PlannerTask) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || task.title.localizedStandardContains(query)
    }

    private var openTasks: [PlannerTask] {
        let open = inboxTasks.filter { !$0.isCompleted && matches($0) }
        switch sort {
        case .added:
            return open
        case .title:
            return open.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .length:
            return open.sorted { ($0.durationMinutes, $1.createdAt) < ($1.durationMinutes, $0.createdAt) }
        }
    }

    private var completedTasks: [PlannerTask] { inboxTasks.filter { $0.isCompleted && matches($0) } }

    /// When a task was added, for grouping the list while it is in that order, so what has waited
    /// longest collects under Earlier instead of looking like what came in a minute ago.
    enum Age: String, CaseIterable {
        case today = "Today"
        case week = "This Week"
        case earlier = "Earlier"

        static func of(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Age {
            if calendar.isDate(date, inSameDayAs: now) { return .today }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
            return days < 7 ? .week : .earlier
        }
    }

    /// The open tasks in groups: by age while in the order they were added, else one group.
    private func groups(_ open: [PlannerTask]) -> [(age: Age?, tasks: [PlannerTask])] {
        guard sort == .added else { return open.isEmpty ? [] : [(nil, open)] }
        return Age.allCases.compactMap { age in
            let tasks = open.filter { Age.of($0.createdAt) == age }
            return tasks.isEmpty ? nil : (age, tasks)
        }
    }
    private var waitingCount: Int { inboxTasks.filter { !$0.isCompleted }.count }

    var body: some View {
        let open = openTasks
        let completed = completedTasks
        let chosen = inboxTasks.filter { selection.contains($0.id) }

        NavigationStack {
            List(selection: $selection) {
                if !isSelecting && searchText.isEmpty {
                    Section { captureRow }
                }

                if let asked, !isSelecting, searchText.isEmpty {
                    Section { questionRow(asked.question, asked.advisor) }
                }

                if inboxTasks.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("Nothing Waiting", systemImage: "tray")
                        } description: {
                            Text("Tasks without a time wait here until you plan them. Type one above, or tap +.")
                        }
                        .listRowBackground(Color.clear)
                    }
                } else if open.isEmpty && completed.isEmpty {
                    Section {
                        ContentUnavailableView.search(text: searchText)
                            .listRowBackground(Color.clear)
                    }
                }

                // An empty section still leaves its header's gap, so leave it out.
                let grouped = groups(open)
                ForEach(grouped.indices, id: \.self) { index in
                    let group = grouped[index]
                    Section {
                        ForEach(group.tasks) { task in
                            row(task)
                                .tag(task.id)
                        }
                    } header: {
                        if let age = group.age {
                            Text(age.rawValue)
                        }
                    } footer: {
                        // The one way of planning that the row cannot show, while the Inbox is
                        // still small: someone new to it. Past that it is only in the way.
                        if index == grouped.count - 1, !isSelecting, searchText.isEmpty, open.count <= 3 {
                            Text("Plan suggests a good time. You can also hold a task and drag it onto Today.")
                        }
                    }
                }

                if !completed.isEmpty {
                    // Folded away until asked for (or searched for): it only grows.
                    let opened = showsCompleted || !searchText.isEmpty || isSelecting
                    Section {
                        if opened {
                            ForEach(completed) { task in
                                row(task)
                                    .tag(task.id)
                            }
                        }
                    } header: {
                        Button {
                            withAnimation(reduceMotion ? nil : PlannerMotion.quick) { showsCompleted.toggle() }
                        } label: {
                            HStack(spacing: 6) {
                                Text("Completed")
                                Text("\(completed.count)")
                                    .foregroundStyle(PlannerTheme.inkTertiary)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .rotationEffect(.degrees(opened ? 90 : 0))
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(!searchText.isEmpty || isSelecting)
                        .accessibilityLabel("Completed, \(completed.count)")
                        .accessibilityValue(opened ? "Shown" : "Hidden")
                        .accessibilityHint(opened ? "Hides them" : "Shows them")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .environment(\.editMode, $editMode)
            // Swipe the list down to put the keyboard away.
            .scrollDismissesKeyboard(.interactively)
            // Same warm canvas as the timeline so tabs don't jump between backgrounds.
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            // Nothing to search in an empty Inbox, so no field.
            .modifier(InboxSearch(text: $searchText, shown: !inboxTasks.isEmpty))
            .navigationTitle(isSelecting && !chosen.isEmpty ? "\(chosen.count) Selected" : "Inbox")
            // Small, as on Today and Week, so the three tabs read alike.
            .navigationBarTitleDisplayMode(.inline)
            // Always a line, so the title never changes height under the search field.
            .plannerSubtitle(waitingCount == 0 ? "None waiting" : "\(waitingCount) waiting")
            // While choosing several, the actions take the tab bar's place, as in Mail and Photos.
            .toolbar(isSelecting ? .hidden : .automatic, for: .tabBar)
            .toolbar { toolbar(chosen) }
            // While typing, the keyboard covers the bar where Undo usually shows, so it shows here,
            // above the keys: a line that went to another day says so where it was typed (OBS-8.2).
            // While choosing several, that bar is put away, and Undo shows above the selection's bar.
            .safeAreaInset(edge: .bottom) {
                if isCaptureFocused || isSelecting, let entry = UndoCenter.shared.entry {
                    UndoToast(
                        entry: entry,
                        onUndo: {
                            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                                UndoCenter.shared.undo(in: modelContext)
                            }
                            AudioHapticEngine.shared.playSelectionTick()
                        },
                        onExpire: {
                            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                                UndoCenter.shared.dismiss(entry.id)
                            }
                        }
                    )
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onChange(of: isSelecting) { _, selecting in
                onSelectingChanged(selecting)
            }
            .onChange(of: open.isEmpty && completed.isEmpty) { _, nothing in
                if nothing { editMode = .inactive }
            }
            // Planning is done with the line: the keyboard should not come back when the sheet goes.
            .onChange(of: plan?.id) { _, id in
                if id != nil { isCaptureFocused = false }
            }
            .sheet(item: $plan) { plan in
                PlanSheet(plan: plan) { finish(plan) }
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ chosen: [PlannerTask]) -> some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                let all = Set((openTasks + completedTasks).map(\.id))
                let everything = !all.isEmpty && all.isSubset(of: selection)
                Button(everything ? "Deselect All" : "Select All") {
                    withAnimation(reduceMotion ? nil : PlannerMotion.quick) {
                        selection = everything ? [] : all
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { setSelecting(false) }
                    .fontWeight(.semibold)
            }
            ToolbarItemGroup(placement: .bottomBar) {
                selectionBar(chosen)
            }
        } else {
            // The + in the top bar, as on Today and Week: here it adds to the Inbox.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    onCreateInboxTask()
                } label: {
                    Label("Add Task", systemImage: "plus")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Select", systemImage: "checkmark.circle") { setSelecting(true) }
                        .disabled(inboxTasks.isEmpty)
                    // A submenu whose label carries the order in use under its name, so the menu
                    // says it without opening.
                    Menu {
                        Picker("Sort By", selection: $sort) {
                            ForEach(InboxSort.allCases) { Text($0.name).tag($0) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Button {} label: {
                            Text("Sort By")
                            Text(sort.name)
                            Image(systemName: "arrow.up.arrow.down")
                        }
                    }
                    Divider()
                    let done = inboxTasks.filter(\.isCompleted)
                    Button("Delete Completed", systemImage: "trash", role: .destructive) {
                        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
                            InboxActions.delete(done, completed: true, in: modelContext)
                        }
                    }
                    .disabled(done.isEmpty)
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
    }

    /// Done, Plan (Today, Tomorrow) and Delete for every task chosen.
    @ViewBuilder
    private func selectionBar(_ chosen: [PlannerTask]) -> some View {
        Button("Mark Done", systemImage: "checkmark.circle") {
            act { InboxActions.setDone(true, chosen, in: modelContext) }
        }
        .disabled(chosen.isEmpty || chosen.allSatisfy(\.isCompleted))

        Spacer()

        Menu {
            Button("Today", systemImage: "clock") { act { plan(chosen, daysFromToday: 0) } }
            Button("Tomorrow", systemImage: "arrow.right") { act { plan(chosen, daysFromToday: 1) } }
        } label: {
            Label("Plan", systemImage: "calendar.badge.plus")
        }
        .disabled(chosen.filter { !$0.isCompleted }.isEmpty)

        Spacer()

        Button("Delete", systemImage: "trash", role: .destructive) {
            act { InboxActions.delete(chosen, in: modelContext) }
        }
        .disabled(chosen.isEmpty)
    }

    private func setSelecting(_ on: Bool) {
        isCaptureFocused = false
        withAnimation(reduceMotion ? nil : PlannerMotion.quick) {
            editMode = on ? .active : .inactive
            selection = []
        }
    }

    private func act(_ change: () -> Void) {
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            change()
            selection = []
        }
    }

    // MARK: Capture

    /// The line to type into. A day or a time typed in it is read, as in the add sheet, and shown
    /// beneath before Return, so where the task will go is never a surprise (MED-8.1).
    private var captureRow: some View {
        let accent = TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor
        let parse = InboxActions.reading(of: quickCaptureText)
        let landing = InboxActions.landing(for: parse)
        let hasText = !quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let length = parse?.durationMinutes ?? AppPreferences.shared.defaultTaskMinutes
        let passed = InboxActions.hasPassed(landing, length: length)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                // Several lines, so Return arrives as a new line and the keyboard stays up for the
                // next idea; a one-line field would put it away and bring it back each time.
                TextField("Add a task to Inbox", text: $quickCaptureText, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($isCaptureFocused)
                    .submitLabel(.next)
                    // Return on a keyboard with real keys submits rather than starting a new line.
                    .onSubmit {
                        guard hasText else { return }
                        takeLines(quickCaptureText + "\n")
                    }
                    .onChange(of: quickCaptureText) { _, typed in
                        takeLines(typed)
                    }
                    .onChange(of: isCaptureFocused) { _, focused in
                        if !focused && keepTyping { isCaptureFocused = true }
                    }

                if hasText {
                    Button(action: quickAdd) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title3)
                    }
                    .tint(accent)
                    .accessibilityLabel("Add")
                }
            }

            // A plain stack, not a Label: in a list a Label sets its icon in a wide column of its own.
            if hasText, let words = landing.words {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                    Text(passed ? "Goes to \(words), which has passed" : "Goes to \(words)")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(passed ? PlannerTheme.inkPrimary : accent.readable())
                .padding(.leading, 30)
                .transition(.opacity)
            } else if hasText, let length = parse?.durationMinutes {
                HStack(spacing: 5) {
                    Image(systemName: "timer")
                    Text(DayKeyFormatter.formatDuration(minutes: length))
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(PlannerTheme.inkSecondary)
                .padding(.leading, 30)
                .transition(.opacity)
            }

            // The place leaves the name as well, so it is shown too.
            if hasText, let place = parse?.place {
                HStack(spacing: 5) {
                    Image(systemName: "mappin.and.ellipse")
                    Text(place)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(PlannerTheme.inkSecondary)
                .padding(.leading, 30)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: landing)
    }

    /// Return adds the line and leaves the field ready; an empty Return puts the keyboard away. A
    /// pasted list adds a task for each of its lines.
    private func takeLines(_ typed: String) {
        guard typed.contains(where: \.isNewline) else { return }
        var lines = typed.components(separatedBy: .newlines)
        let rest = lines.removeLast()
        let complete = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        quickCaptureText = rest
        if complete.isEmpty {
            if rest.trimmingCharacters(in: .whitespaces).isEmpty { isCaptureFocused = false }
            return
        }
        keepTyping = true
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            InboxActions.capture(lines: complete, in: modelContext)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            keepTyping = false
        }
    }

    private func quickAdd() {
        let line = quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            InboxActions.capture(line, in: modelContext)
        }
        quickCaptureText = ""
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ task: PlannerTask) -> some View {
        if isSelecting {
            // Choosing: a tap picks the row, so nothing inside it answers a touch.
            rowContent(task)
        } else {
            // The row is a button, so the list highlights it on touch like any other row.
            Button { onEditTask(task) } label: {
                rowContent(task)
                    .contentShape(Rectangle())
            }
            .gesture(LongPressDragRecognizer(
                onDragChanged: { location in onDragTask(task, location) },
                onDragEnded: onDragTaskEnded
            ))
            // The length chip is its own control, so the row says the length itself.
            .accessibilityValue(DayKeyFormatter.formatDuration(minutes: task.durationMinutes))
            .accessibilityActions {
                if !task.isCompleted {
                    Button("Plan for Today") { planToday(task) }
                    Button("Plan…") { startPlanning(task) }
                }
                Button(task.isCompleted ? "Mark incomplete" : "Mark complete") { tick(task) }
                Button("Delete") { delete(task) }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if task.isCompleted {
                    Button {
                        tick(task)
                    } label: {
                        Label("Not Done", systemImage: "arrow.uturn.backward")
                    }
                    .tint(TaskPaletteColor.sky.baseColor.fillUnderWhite)
                } else {
                    Button {
                        planToday(task)
                    } label: {
                        Label("Today", systemImage: "calendar")
                    }
                    .tint(Color.plannerAppTint.fillUnderWhite)

                    Button {
                        tick(task)
                    } label: {
                        Label("Done", systemImage: "checkmark")
                    }
                    // Swipe buttons have white labels: colours deepened until they read.
                    .tint(TaskColorStyle(token: task.colorToken).badgeColor.fillUnderWhite)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                // Deleted at once, with Undo, and red whatever the app's colour (B33).
                Button(role: .destructive) {
                    delete(task)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .tint(.red)
            }
        }
    }

    /// Icon, title with its length, then Plan and the tick.
    private func rowContent(_ task: PlannerTask) -> some View {
        let style = TaskColorStyle(token: task.colorToken)
        let isDone = task.isCompleted || ticked.contains(task.id)
        let steps = task.subtasks.count

        return TaskRowStack {
            // The pill the task will have on the dial.
            Image(systemName: task.iconName)
                .font(.footnote.weight(.semibold))
                .taskRowPillSymbol()
                .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                .frame(width: 30, height: 40)
                .background(style.badgeColor.opacity(task.isCompleted ? 0.5 : 1), in: .capsule)
                .accessibilityHidden(true)
        } words: {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.body.weight(.medium))
                    // Explicit ink: inside a button, .primary would take the tint.
                    .foregroundStyle(isDone ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                    .strikethrough(task.isCompleted)

                // How long it takes, then Plan, which finds room that long: the two belong
                // together, and beneath the name they leave it the row's whole width.
                TaskRowDetails(spacing: 8) {
                    if task.isCompleted || isSelecting {
                        Text(DayKeyFormatter.formatDuration(minutes: task.durationMinutes))
                    } else {
                        lengthChip(task)
                    }
                    if steps > 0 {
                        // As on Today: how far, not only how many.
                        HStack(spacing: 3) {
                            Image(systemName: "checklist")
                                .accessibilityHidden(true)
                            Text("\(task.subtasks.filter(\.isCompleted).count)/\(steps)")
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(task.subtasks.filter(\.isCompleted).count) of \(steps) steps done")
                    }
                    if !task.isCompleted && !isSelecting {
                        // At the row's end, so the Plans stand in one column down the list.
                        Spacer(minLength: 4)
                        planButton(task)
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(PlannerTheme.inkSecondary)
            }
        } controls: {
            if !isSelecting {
                Button {
                    tick(task)
                } label: {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isDone ? style.badgeColor : Color(uiColor: .tertiaryLabel))
                        .contentTransition(.symbolEffect(.replace))
                        // 44pt to touch, without making the row taller.
                        .contentShape(.circle.inset(by: -10))
                }
                // Borderless keeps it a separate target inside the row's button.
                .buttonStyle(.borderless)
                .disabled(ticked.contains(task.id))
                .accessibilityLabel(task.isCompleted ? "Mark incomplete" : "Mark complete")
            }
        }
    }

    /// Plan: opens on a good day and time for the task.
    private func planButton(_ task: PlannerTask) -> some View {
        Button {
            AudioHapticEngine.shared.playSelectionTick()
            startPlanning(task)
        } label: {
            // The symbol alone: on a long Inbox the word was the same on every row.
            Label("Plan", systemImage: "calendar.badge.plus")
                .labelStyle(.iconOnly)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.plannerChipText)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.mini)
        // The app colour, as Move on a late task: the row's one action.
        .tint(Color.plannerAppTint)
        .disabled(ticked.contains(task.id))
        .accessibilityLabel("Plan \(task.title)")
        .accessibilityHint("Picks a day and a time")
    }

    /// "30 min ⌃⌄": how long the task takes, so Plan knows how much room to find (MED-8.2).
    private func lengthChip(_ task: PlannerTask) -> some View {
        let lengths = Set(InboxActions.lengths + [task.durationMinutes]).sorted()
        return Menu {
            Picker("Length", selection: Binding(
                get: { task.durationMinutes },
                set: { InboxActions.setLength($0, of: task, in: modelContext) }
            )) {
                ForEach(lengths, id: \.self) { minutes in
                    Text(DayKeyFormatter.formatDuration(minutes: minutes)).tag(minutes)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(DayKeyFormatter.formatDuration(minutes: task.durationMinutes))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(PlannerTheme.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Length, \(DayKeyFormatter.formatDuration(minutes: task.durationMinutes))")
        .accessibilityHint("Changes how long it takes")
    }

    // MARK: Changes

    /// The circle fills in the task's colour with the haptic at once; a moment later the row moves
    /// to Completed. A done task comes back at once.
    private func tick(_ task: PlannerTask) {
        isCaptureFocused = false
        guard !task.isCompleted else {
            PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
                InboxActions.setDone(false, [task], in: modelContext)
            }
            return
        }
        withAnimation(reduceMotion ? nil : PlannerMotion.crispTap) {
            _ = ticked.insert(task.id)
        }
        AudioHapticEngine.shared.playCompletionFeedback()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
                InboxActions.setDone(true, [task], in: modelContext, feedback: false)
                ticked.remove(task.id)
            }
        }
    }

    private func delete(_ task: PlannerTask) {
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            InboxActions.delete([task], in: modelContext)
        }
    }

    private func planToday(_ task: PlannerTask) {
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            plan([task], daysFromToday: 0)
        }
    }

    private func plan(_ tasks: [PlannerTask], daysFromToday: Int) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let day = calendar.date(byAdding: .day, value: daysFromToday, to: today) ?? today
        let everything = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        InboxActions.plan(tasks.filter { !$0.isCompleted }, on: day, among: everything, in: modelContext)
    }

    private func startPlanning(_ task: PlannerTask) {
        asked = nil
        plan = TaskPlan(task: task, tasks: (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? [])
    }

    /// The time was taken: it is kept for learning, the task leaves the Inbox, and if there is
    /// something to ask about a task like it, that shows at the top of the list.
    private func finish(_ plan: TaskPlan) {
        plan.commit()
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            InboxActions.plan(plan.task, day: plan.day, minute: plan.minute, in: modelContext)
            asked = plan.advisor.question(after: plan.answer).map { ($0, plan.advisor) }
        }
    }

    // MARK: A question

    private func questionRow(_ question: TimingQuestion, _ advisor: TaskTimingAdvisor) -> some View {
        func reply(_ yes: Bool?) {
            advisor.answer(question, yes)
            AudioHapticEngine.shared.playSelectionTick()
            PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) { asked = nil }
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(TaskTimingWords.question(question))
                        .font(.body.weight(.medium))
                        .foregroundStyle(PlannerTheme.inkPrimary)
                    Text(TaskTimingWords.questionNote(question))
                        .font(.footnote)
                        .foregroundStyle(PlannerTheme.inkSecondary)
                }
                Spacer(minLength: 8)
                Button { reply(nil) } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PlannerTheme.inkSecondary)
                        .contentShape(.circle.inset(by: -14))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Not now")
            }
            HStack(spacing: 8) {
                Button("Yes") { reply(true) }
                Button("Not really") { reply(false) }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(Color.plannerAppTint)
        }
        .padding(.vertical, 4)
    }
}

/// The Inbox's search field, left out while there is nothing to search.
private struct InboxSearch: ViewModifier {
    @Binding var text: String
    let shown: Bool

    func body(content: Content) -> some View {
        if shown {
            content.searchable(text: $text, prompt: "Search Inbox")
        } else {
            content
        }
    }
}
