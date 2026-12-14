import SwiftData
import SwiftUI

struct InboxView: View {
    let dragCoordinator: SpatialDragCoordinator
    let onCreateInboxTask: () -> Void
    let onEditTask: (PlannerTask) -> Void
    let onDropComplete: ((ActiveDragPayload, DragDropTarget)) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query(sort: \PlannerTask.createdAt, order: .reverse) private var allTasks: [PlannerTask]
    @State private var quickCaptureText = ""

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
                    Section {
                        ContentUnavailableView {
                            Label("Inbox is clear", systemImage: "tray")
                        } description: {
                            Text("Jot down untimed tasks here or drag scheduled tasks to Inbox to unschedule them.")
                        } actions: {
                            Button("Add Task to Inbox") {
                                onCreateInboxTask()
                            }
                            .nativeProminentButton(tint: accent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                } else {
                    Section("Unscheduled") {
                        ForEach(inboxTasks) { task in
                            let style = TaskColorStyle(token: task.colorToken)
                            HStack(spacing: 12) {
                                Image(systemName: task.iconName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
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
                            .onTapGesture {
                                onEditTask(task)
                            }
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
                                    modelContext.delete(task)
                                    try? modelContext.save()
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
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Inbox")
            .toolbar {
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
