import SwiftData
import SwiftUI

/// Everything left undone on earlier days, as a system list grouped by day (MED-11.1, OBS-11.6).
/// Each row has its tick and a Move menu; Select chooses several to tick, move or delete at once
/// (MAJ-11.1). Every change can be undone (MIN-11.1). Opened from Today's "not done from earlier"
/// row and from the ••• menu.
struct UnfinishedTasksSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Animated too, for tasks that come or go as a whole (deleted, or put back by Undo).
    @Query(sort: \PlannerTask.createdAt, animation: PlannerMotion.quick) private var allTasks: [PlannerTask]

    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<String> = []
    @State private var pickingLate: LateTask?
    /// Rows just ticked: their circle fills at once, and the row leaves a moment later.
    @State private var ticked: Set<String> = []

    private var isSelecting: Bool { editMode.isEditing }

    var body: some View {
        let lates = LateTasks.earlier(from: allTasks)
        let chosen = lates.filter { selection.contains($0.id) }

        NavigationStack {
            Group {
                if lates.isEmpty {
                    ContentUnavailableView(
                        "All Caught Up",
                        systemImage: "checkmark.circle",
                        description: Text("Nothing from earlier days is left undone.")
                    )
                    .transition(.opacity)
                } else {
                    List(selection: $selection) {
                        ForEach(Self.days(of: lates), id: \.key) { day in
                            Section(Self.dayTitle(day.key)) {
                                ForEach(day.lates) { late in
                                    row(late)
                                        .tag(late.id)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .transition(.opacity)
                }
            }
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas.ignoresSafeArea())
            .navigationTitle(isSelecting && !chosen.isEmpty ? "\(chosen.count) Selected" : "Unfinished Tasks")
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.editMode, $editMode)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if #available(iOS 26.0, *) {
                        Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                    } else {
                        Button("Close") { dismiss() }
                    }
                }
                if !lates.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button(isSelecting ? "Done" : "Select") {
                            withAnimation(reduceMotion ? nil : PlannerMotion.quick) {
                                editMode = isSelecting ? .inactive : .active
                                selection = []
                            }
                        }
                    }
                }
                if isSelecting {
                    ToolbarItemGroup(placement: .bottomBar) {
                        selectionBar(chosen)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                undoBar
            }
            .onChange(of: lates.isEmpty) {
                if lates.isEmpty { editMode = .inactive }
            }
        }
        .plannerSheetTint()
        .sheet(item: $pickingLate) { late in
            LatePickTimeSheet(late: late, allTasks: allTasks)
        }
    }

    // MARK: Rows

    /// Icon, title and its time, the Move menu and the tick, as on Today.
    private func row(_ late: LateTask) -> some View {
        let task = late.task
        let style = TaskColorStyle(token: task.colorToken)
        let isTicked = ticked.contains(late.id)

        return TaskRowStack {
            Image(systemName: task.iconName)
                .font(.footnote.weight(.semibold))
                .taskRowPillSymbol()
                .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                .frame(width: 30, height: 40)
                .background(style.badgeColor, in: .capsule)
        } words: {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isTicked ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                Text(Self.timeWords(task))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(PlannerTheme.inkSecondary)
            }
        } controls: {
            if !isSelecting {
                // Its choices are among the row's own VoiceOver actions, so it is not read again here.
                LateMoveButton(late: late, allTasks: allTasks) { pickingLate = $0 }
                    .accessibilityHidden(true)

                Button {
                    tick(late)
                } label: {
                    Image(systemName: isTicked ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isTicked ? style.badgeColor : Color(uiColor: .tertiaryLabel))
                        .contentTransition(.symbolEffect(.replace))
                        .contentShape(.circle.inset(by: -10))
                }
                .buttonStyle(.borderless)
                .disabled(isTicked)
                // Mark Complete is one of the row's own actions, so the row reads as just the task.
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            Button("Mark complete") { TaskQuickActions.markDone([late], in: modelContext) }
            LateMoveItems(late: late, allTasks: allTasks) { pickingLate = $0 }
            Button("Delete") { TaskQuickActions.delete([late], in: modelContext) }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
                    TaskQuickActions.markDone([late], in: modelContext)
                }
            } label: {
                Label("Done", systemImage: "checkmark")
            }
            .tint(style.badgeColor.fillUnderWhite)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
                    TaskQuickActions.delete([late], in: modelContext)
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
        }
    }

    /// The circle fills with the task's colour and the haptic plays at once, as on Today; the row
    /// stays long enough to be seen ticked, then leaves the list with the system's own row motion.
    private func tick(_ late: LateTask) {
        withAnimation(reduceMotion ? nil : PlannerMotion.crispTap) {
            _ = ticked.insert(late.id)
        }
        AudioHapticEngine.shared.playCompletionFeedback()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            // A tick only changes the task, so the query's own animation does not see it: the row
            // leaves inside this one.
            PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
                TaskQuickActions.markDone([late], in: modelContext, feedback: false)
                ticked.remove(late.id)
            }
        }
    }

    // MARK: Selecting several

    /// Done, Move (Today, Tomorrow, Inbox) and Delete for every task chosen.
    @ViewBuilder
    private func selectionBar(_ chosen: [LateTask]) -> some View {
        Button("Mark Done", systemImage: "checkmark.circle") {
            act { TaskQuickActions.markDone(chosen, in: modelContext) }
        }
        .disabled(chosen.isEmpty)

        Spacer()

        Menu {
            Button("Today", systemImage: "clock") { act { TaskQuickActions.moveAll(chosen, .nextFreeTime, among: allTasks, in: modelContext) } }
            Button("Tomorrow", systemImage: "arrow.right") { act { TaskQuickActions.moveAll(chosen, .tomorrow, among: allTasks, in: modelContext) } }
            Button("Inbox", systemImage: "tray") { act { TaskQuickActions.moveAll(chosen, .inbox, among: allTasks, in: modelContext) } }
        } label: {
            Label("Move", systemImage: "arrow.right.circle")
        }
        .disabled(chosen.isEmpty)

        Spacer()

        Button("Delete", systemImage: "trash", role: .destructive) {
            act { TaskQuickActions.delete(chosen, in: modelContext) }
        }
        .disabled(chosen.isEmpty)
    }

    private func act(_ change: () -> Void) {
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            change()
            selection = []
        }
    }

    // MARK: Undo

    @ViewBuilder
    private var undoBar: some View {
        if let entry = UndoCenter.shared.entry {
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

    // MARK: Words

    /// The late tasks by day, newest day first, as `LateTasks` orders them.
    private static func days(of lates: [LateTask]) -> [(key: String, lates: [LateTask])] {
        var days: [(key: String, lates: [LateTask])] = []
        for late in lates {
            if let last = days.indices.last, days[last].key == late.dayKey {
                days[last].lates.append(late)
            } else {
                days.append((late.dayKey, [late]))
            }
        }
        return days
    }

    /// "Yesterday", or "Wednesday, 16 December".
    static func dayTitle(_ dayKey: String) -> String {
        guard let date = DayKeyFormatter.date(from: dayKey) else { return dayKey }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// "15:00–15:15 (15 min)", or "All day".
    static func timeWords(_ task: PlannerTask) -> String {
        guard !task.isAllDay, let start = task.startMinuteOfDay else { return "All day" }
        return DayKeyFormatter.formatTimeRange(startMinute: start, durationMinutes: task.durationMinutes)
    }
}
