import SwiftData
import SwiftUI

struct InboxView: View {
    let onCreateInboxTask: () -> Void
    let onEditTask: (PlannerTask) -> Void
    /// Long-press + drag on a row: reports the finger in global coordinates so the shell can
    /// reveal the timeline underneath and schedule the task where it is dropped.
    let onDragTask: (PlannerTask, CGPoint) -> Void
    let onDragTaskEnded: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.floatingChromeClearance) private var floatingChromeClearance
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Query(sort: \PlannerTask.createdAt, order: .reverse) private var allTasks: [PlannerTask]
    @State private var quickCaptureText = ""
    @State private var pendingDeleteTask: PlannerTask?

    private var preferences: AppPreferences { .shared }

    private var inboxTasks: [PlannerTask] {
        allTasks.filter { $0.isInbox && !$0.isHiddenLocally }
    }

    var body: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .foregroundStyle(accent)
                        TextField("Quick capture to Inbox…", text: $quickCaptureText)
                            .submitLabel(.done)
                            .onSubmit { quickAdd() }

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

                Section(inboxTasks.isEmpty ? "" : "Unscheduled") {
                    ForEach(inboxTasks) { task in
                        let style = TaskColorStyle(token: task.colorToken)
                        HStack(spacing: 12) {
                            Image(systemName: task.iconName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(style.badgeColor, in: .circle)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                    .strikethrough(task.isCompleted)

                                if !task.sortedSubtasks.isEmpty {
                                    Text("\(task.sortedSubtasks.count) subtasks")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            Button {
                                StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                    task.isCompleted.toggle()
                                    try? modelContext.save()
                                }
                                if task.isCompleted {
                                    AudioHapticEngine.shared.playCompletionFeedback()
                                } else {
                                    AudioHapticEngine.shared.playSelectionTick()
                                }
                            } label: {
                                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(task.isCompleted ? style.badgeColor : Color(uiColor: .tertiaryLabel))
                            }
                            .buttonStyle(.plain)
                        }
                        .contentShape(Rectangle())
                        .tapAndLongPressDrag(
                            onTap: { onEditTask(task) },
                            onDragChanged: { location in onDragTask(task, location) },
                            onDragEnded: onDragTaskEnded
                        )
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                                    task.isCompleted.toggle()
                                    try? modelContext.save()
                                }
                                AudioHapticEngine.shared.playCompletionFeedback()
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

                            Button {
                                task.dayKey = DayKeyFormatter.string(from: Date())
                                task.startMinuteOfDay = TimelineLayoutEngine.snap(minute: DayKeyFormatter.minuteOfDay(from: Date()))
                                try? modelContext.save()
                                AudioHapticEngine.shared.playSelectionTick()
                            } label: {
                                Label("Today", systemImage: "calendar")
                            }
                            .tint(TaskPaletteColor.sky.baseColor)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.bottom, floatingChromeClearance, for: .scrollContent)
            // Same warm canvas as the timeline so tabs don't jump between backgrounds.
            .scrollContentBackground(.hidden)
            .background(StructTheme.paperCanvas)
            .navigationTitle("Inbox")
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
                    modelContext.delete(task)
                    try? modelContext.save()
                    AudioHapticEngine.shared.playCompletionFeedback()
                    pendingDeleteTask = nil
                }
                Button("Cancel", role: .cancel) { pendingDeleteTask = nil }
            } message: { task in
                Text("\"\(task.title)\" will be removed. This can't be undone.")
            }
            .toolbar {
                // On iPhone the floating + button already creates Inbox tasks here; one "+" per screen.
                if horizontalSizeClass == .regular {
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
    }

    private func quickAdd() {
        let trimmed = quickCaptureText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let task = PlannerTask(
            title: trimmed,
            iconName: IconSuggestionEngine.suggestSymbol(for: trimmed),
            colorToken: preferences.defaultColorToken,
            dayKey: nil,
            startMinuteOfDay: nil,
            durationMinutes: 15
        )
        modelContext.insert(task)
        try? modelContext.save()
        quickCaptureText = ""
        AudioHapticEngine.shared.playCompletionFeedback()
    }
}
