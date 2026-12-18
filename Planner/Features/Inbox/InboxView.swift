import SwiftData
import SwiftUI

struct InboxView: View {
    let onCreateInboxTask: () -> Void
    let onEditTask: (PlannerTask) -> Void
    /// Long-press + drag on a row: reports the finger in global coordinates. The drag can end on the
    /// Completed box, the trash, or (after resting on the Now bar) Today.
    let onDragTask: (PlannerTask, CGPoint) -> Void
    let onDragTaskEnded: () -> Void
    var dragCoordinator: SpatialDragCoordinator? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isCaptureFocused: Bool
    @Environment(\.floatingChromeClearance) private var floatingChromeClearance
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// Inbox tasks only (no day), filtered by the store rather than in Swift over every task.
    @Query(
        filter: #Predicate<PlannerTask> { $0.dayKey == nil && !$0.isHiddenLocally },
        sort: \PlannerTask.createdAt,
        order: .reverse
    ) private var inboxTasks: [PlannerTask]
    @State private var quickCaptureText = ""
    @State private var pendingDeleteTask: PlannerTask?
    @State private var isConfirmingClearCompleted = false
    /// The task whose day-and-time sheet is open.
    @State private var planningTask: PlannerTask?
    @Environment(\.colorScheme) private var colorScheme

    private var preferences: AppPreferences { .shared }

    private var openTasks: [PlannerTask] { inboxTasks.filter { !$0.isCompleted } }
    private var completedTasks: [PlannerTask] { inboxTasks.filter(\.isCompleted) }

    var body: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .foregroundStyle(accent)
                        TextField("Quick capture to Inbox…", text: $quickCaptureText)
                            .focused($isCaptureFocused)
                            // "Next": the field stays ready for the next idea. An empty Return puts it away.
                            .submitLabel(.next)
                            .onSubmit {
                                if quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    isCaptureFocused = false
                                } else {
                                    quickAdd()
                                    isCaptureFocused = true
                                }
                            }

                        if !quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button {
                                quickAdd()
                            } label: {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.title3)
                            }
                            .tint(accent)
                        }
                    }
                }

                if inboxTasks.isEmpty {
                    // Quick capture stays available above; the empty state just explains the Inbox.
                    Section {
                        ContentUnavailableView {
                            Label("Inbox Zero", systemImage: "tray")
                        } description: {
                            Text("Capture ideas here, then long-press and drag one onto your timeline when you're ready to schedule it.")
                        }
                        .listRowBackground(Color.clear)
                    }
                }

                // An empty section still leaves its header's gap, so leave it out.
                if !openTasks.isEmpty {
                    Section {
                        ForEach(openTasks) { task in
                            inboxRow(task)
                        }
                    } header: {
                        Text("Unscheduled")
                    } footer: {
                        // Neither way of planning a task is visible on the row itself.
                        Text("To plan a task, tap its calendar button, swipe it left for today, or hold it and rest it on the Today tab.")
                    }
                }

                // The drop box is for a drag in progress; with nothing completed and no drag it is
                // only an empty frame.
                if !completedTasks.isEmpty || dragCoordinator?.isDraggingFromInbox == true {
                    completedSection(accent: accent)
                }
            }
            .listStyle(.insetGrouped)
            // Swipe the list down to put the keyboard away.
            .scrollDismissesKeyboard(.interactively)
            .animation(reduceMotion ? nil : PlannerMotion.snappy, value: completedTasks.map(\.id))
            .animation(reduceMotion ? nil : PlannerMotion.snappy, value: openTasks.map(\.id))
            .contentMargins(.bottom, floatingChromeClearance, for: .scrollContent)
            // Same warm canvas as the timeline so tabs don't jump between backgrounds.
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            .navigationTitle("Inbox")
            .sheet(item: $planningTask) { task in
                InboxPlanSheet(task: task)
                    .plannerSheetTint()
                    .presentationDetents([.height(330), .large])
                    .presentationCornerRadius(28)
            }
            .confirmationDialog(
                "Delete this task?",
                isPresented: Binding(
                    get: { pendingDeleteTask != nil },
                    set: { if !$0 { pendingDeleteTask = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDeleteTask
            ) { task in
                Button("Delete Task", role: .destructive) {
                    UndoCenter.shared.record("Deleted \(task.title)", before: [task])
                    modelContext.delete(task)
                    try? modelContext.save()
                    AudioHapticEngine.shared.playDeleteFeedback()
                    pendingDeleteTask = nil
                }
                Button("Cancel", role: .cancel) { pendingDeleteTask = nil }
            } message: { task in
                Text("\"\(task.title)\" will be removed.")
            }

            .toolbar {
                // The + in the top bar, as on Today and Week: here it adds to the Inbox.
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onCreateInboxTask()
                    } label: {
                        Label("New Inbox Task", systemImage: "plus")
                    }
                }
            }
        }
    }

    // MARK: - Completed box

    /// Shown while an Inbox task is being dragged or once something is completed: a box to drop a
    /// task on to mark it done, then the completed tasks (struck through; tap the circle to bring one
    /// back), with Clear in the header.
    @ViewBuilder
    private func completedSection(accent: Color) -> some View {
        let isDragging = dragCoordinator?.isDraggingFromInbox == true
            && dragCoordinator?.isTimelineRevealedForInboxDrag == false
        let isTargeted = dragCoordinator?.currentTarget == .completeInboxTask
        Section {
            HStack(spacing: 10) {
                Image(systemName: isTargeted ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.title3)
                    .foregroundStyle(isTargeted || isDragging ? PlannerTheme.energyRecharge : Color(uiColor: .tertiaryLabel))
                    .symbolEffect(.bounce, value: isTargeted)
                Text(isTargeted ? "Release to complete" : (isDragging ? "Drop here to complete" : "Drag a task here to complete it"))
                    .font(.subheadline.weight(isDragging ? .semibold : .regular))
                    .foregroundStyle(isDragging ? PlannerTheme.inkPrimary : PlannerTheme.inkTertiary)
                Spacer()
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 12)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(PlannerTheme.energyRecharge.opacity(isTargeted ? 0.18 : (isDragging ? 0.08 : 0)))
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isTargeted || isDragging ? PlannerTheme.energyRecharge.opacity(0.8) : PlannerTheme.spineLine,
                        style: StrokeStyle(lineWidth: 1.5, dash: isTargeted ? [] : [5, 4])
                    )
            }
            .scaleEffect(isTargeted && !reduceMotion ? 1.02 : 1)
            .animation(reduceMotion ? nil : PlannerMotion.snappy, value: isTargeted)
            .animation(reduceMotion ? nil : PlannerMotion.snappy, value: isDragging)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                dragCoordinator?.inboxCompleteFrame = frame
            }
            .onDisappear { dragCoordinator?.inboxCompleteFrame = .zero }
            .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
            .accessibilityElement(children: .combine)
            .accessibilityHint("Drag an Inbox task here, or swipe right on a task, to complete it.")

            ForEach(completedTasks) { task in
                inboxRow(task)
            }
        } header: {
            HStack {
                Text("Completed")
                Spacer()
                if !completedTasks.isEmpty {
                    Button("Clear") { isConfirmingClearCompleted = true }
                        .font(.subheadline.weight(.semibold))
                        .textCase(nil)
                        .tint(accent.readable())
                        .accessibilityLabel("Clear completed tasks")
                        // Attached here so on iPad and iOS 26 the dialog points at Clear.
                        .confirmationDialog(
                            completedTasks.count == 1
                                ? "Delete 1 completed task?"
                                : "Delete \(completedTasks.count) completed tasks?",
                            isPresented: $isConfirmingClearCompleted,
                            titleVisibility: .visible
                        ) {
                            Button(completedTasks.count == 1 ? "Delete Task" : "Delete Tasks", role: .destructive) {
                                clearCompleted()
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("You can undo this right after.")
                        }
                }
            }
        }
    }

    private func clearCompleted() {
        let tasks = completedTasks
        guard !tasks.isEmpty else { return }
        UndoCenter.shared.record(
            tasks.count == 1 ? "Deleted \(tasks[0].title)" : "Deleted \(tasks.count) completed tasks",
            before: tasks
        )
        PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
            tasks.forEach(modelContext.delete)
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playDeleteFeedback()
    }

    // MARK: - Row

    private func inboxRow(_ task: PlannerTask) -> some View {
        let style = TaskColorStyle(token: task.colorToken)
        // The row is a button, so the list highlights it on touch like any other row.
        return Button { onEditTask(task) } label: {
            HStack(spacing: 12) {
                // The pill the task will have on the timeline's spine.
                Image(systemName: task.iconName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                    .frame(width: 30, height: 40)
                    .background(style.badgeColor.opacity(task.isCompleted ? 0.5 : 1), in: .capsule)

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.body.weight(.medium))
                        // Explicit ink: inside a button, .primary would take the tint.
                        .foregroundStyle(task.isCompleted ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                        .strikethrough(task.isCompleted)

                    if !task.sortedSubtasks.isEmpty {
                        Text("^[\(task.sortedSubtasks.count) subtask](inflect: true)")
                            .font(.caption)
                            .foregroundStyle(PlannerTheme.inkSecondary)
                    }
                }

                Spacer()

                if !task.isCompleted {
                    Button {
                        AudioHapticEngine.shared.playSelectionTick()
                        planningTask = task
                    } label: {
                        Image(systemName: "calendar.badge.plus")
                            .font(.body)
                            .foregroundStyle(TaskColorStyle(token: preferences.defaultColorToken).badgeColor.readable(against: PlannerTheme.elevatedSurface))
                            .frame(width: 36, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Plan \(task.title)")
                    .accessibilityHint("Pick a day and time")
                }

                Button {
                    toggleCompleted(task)
                } label: {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(task.isCompleted ? style.badgeColor : Color(uiColor: .tertiaryLabel))
                        // 44pt to touch, without making the row taller.
                        .contentShape(.circle.inset(by: -10))
                }
                // Borderless keeps it a separate target inside the row's button.
                .buttonStyle(.borderless)
                .accessibilityLabel(task.isCompleted ? "Mark incomplete" : "Mark complete")
            }
            .contentShape(Rectangle())
        }
        .gesture(LongPressDragRecognizer(
            onDragChanged: { location in onDragTask(task, location) },
            onDragEnded: onDragTaskEnded
        ))
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                toggleCompleted(task)
            } label: {
                Label(task.isCompleted ? "Undo" : "Done", systemImage: "checkmark")
            }
            .tint(style.badgeColor)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                pendingDeleteTask = task
            } label: {
                Label("Delete", systemImage: "trash")
            }
            // Destructive is red, whatever the app's color.
            .tint(.red)

            Button {
                planForToday(task)
            } label: {
                Label("Today", systemImage: "calendar")
            }
            .tint(TaskPaletteColor.sky.baseColor)
        }
    }

    /// Today, at the first free time from now, so it lands on nothing (B14), with Undo.
    private func planForToday(_ task: PlannerTask) {
        let today = Date()
        let everything = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        let minute = FreeTime.start(for: task, on: today, among: everything)
        UndoCenter.shared.record("Planned for today, \(DayKeyFormatter.formatTime(minuteOfDay: minute))", before: [task])
        task.dayKey = DayKeyFormatter.string(from: today)
        task.isAllDay = false
        task.startMinuteOfDay = minute
        try? modelContext.save()
        AudioHapticEngine.shared.playSelectionTick()
    }

    /// The circle and the leading swipe share this: the chime only when a task is done, a tick
    /// when it is brought back.
    private func toggleCompleted(_ task: PlannerTask) {
        PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
            task.isCompleted.toggle()
            try? modelContext.save()
        }
        if task.isCompleted {
            AudioHapticEngine.shared.playCompletionFeedback()
        } else {
            AudioHapticEngine.shared.playSelectionTick()
        }
    }

    private func quickAdd() {
        let trimmed = quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let task = PlannerTask(
            title: trimmed,
            iconName: IconSuggestionEngine.suggestSymbol(for: trimmed),
            colorToken: preferences.colorToken(forNewTaskTitled: trimmed),
            dayKey: nil,
            startMinuteOfDay: nil,
            durationMinutes: 15,
            energyImpact: preferences.energyImpact(forNewTaskTitled: trimmed)
        )
        modelContext.insert(task)
        try? modelContext.save()
        quickCaptureText = ""
        // Capturing isn't finishing anything: a light tick, not the completion chime.
        AudioHapticEngine.shared.playSelectionTick()
    }
}
