import SwiftData
import SwiftUI

/// The choices for a task that was not done in its time: into free time today, this evening,
/// tomorrow, the Inbox, or a time picked by hand (MED-3.1, OBS-11.4). Used as the items of a Move
/// button's menu and as VoiceOver actions, so both offer the same.
struct LateMoveItems: View {
    let late: LateTask
    let allTasks: [PlannerTask]
    let onPickTime: (LateTask) -> Void

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        let timed = !late.task.isAllDay && late.task.startMinuteOfDay != nil
        let beforeEvening = DayKeyFormatter.minuteOfDay(from: .now) < LateMove.eveningMinute

        Button(timed ? "Next Free Time" : "Today", systemImage: "clock") {
            move(.nextFreeTime)
        }
        if timed && beforeEvening {
            Button("This Evening", systemImage: "moon") {
                move(.thisEvening)
            }
        }
        Button("Tomorrow", systemImage: "arrow.right") {
            move(.tomorrow)
        }
        Button("Inbox", systemImage: "tray") {
            move(.inbox)
        }
        Button("Pick a Time…", systemImage: "calendar") {
            onPickTime(late)
        }
    }

    private func move(_ choice: LateMove) {
        TaskQuickActions.move(late, choice, among: allTasks, in: modelContext)
    }
}

/// A small "Move" button that opens the choices above.
struct LateMoveButton: View {
    let late: LateTask
    let allTasks: [PlannerTask]
    let onPickTime: (LateTask) -> Void

    var body: some View {
        Menu {
            LateMoveItems(late: late, allTasks: allTasks, onPickTime: onPickTime)
        } label: {
            Text("Move")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.plannerChipText)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        // The app colour, so it reads as the row's one action, apart from the task's own colour.
        .tint(Color.plannerAppTint)
        .accessibilityLabel("Move \(late.task.title)")
    }
}

/// Opens the Pick a Time sheet on the free time Next Free Time would choose, and moves the task
/// to what is picked.
struct LatePickTimeSheet: View {
    let late: LateTask
    let allTasks: [PlannerTask]

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        let task = late.task
        let timed = !task.isAllDay && task.startMinuteOfDay != nil
        let today = Calendar.current.startOfDay(for: .now)
        let minute = timed ? FreeTime.start(for: task, on: today, among: allTasks) : 0
        let start = Calendar.current.date(byAdding: .minute, value: minute, to: today) ?? today

        PickTimeSheet(title: task.title, startingAt: start, pickTime: timed) { day, minute in
            TaskQuickActions.move(late, .at(day: day, minute: minute), among: allTasks, in: modelContext)
        }
    }
}
