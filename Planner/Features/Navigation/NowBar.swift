import SwiftUI

/// The strip above the tab bar, on every tab: the mini player of the day. It says what is on now
/// and how long is left, or what comes next, with the + at its end. After a change it says what
/// changed, with Undo. While a task is carried, it becomes the place to drop it on the other
/// screen: the Inbox from Today, Today from the Inbox.
///
/// On iOS 26 and later it is the tab view's bottom accessory, so the system draws its glass,
/// shrinks it beside the tab bar when the bar is minimised, and moves it with the keyboard.
struct NowBar: View {
    let allTasks: [PlannerTask]
    let selectedTab: RootTab
    let dragCoordinator: SpatialDragCoordinator
    /// The + was tapped.
    let onAdd: () -> Void
    /// The running task was tapped: open Focus for it.
    let onFocus: (PlannerTask) -> Void
    /// The next task was tapped: open it.
    let onOpen: (PlannerTask) -> Void
    let onUndo: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var preferences: AppPreferences { .shared }

    var body: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        HStack(spacing: 10) {
            Group {
                if dragCoordinator.isDragging {
                    dropTarget(accent: accent)
                } else if let entry = UndoCenter.shared.entry {
                    undoLine(entry, accent: accent)
                } else {
                    // Twice a minute is often enough for "36 min left" to keep pace.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        nowLine(at: context.date)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(accent, in: .circle)
                    // The touch area is the 44 pt Apple asks for; the disc inside is smaller so
                    // the bar stays slim.
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.pressScale(0.9))
            .accessibilityLabel("Add Task")
            .disabled(dragCoordinator.isDragging)
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .animation(reduceMotion ? nil : PlannerMotion.snappy, value: dragCoordinator.isDragging)
        .animation(reduceMotion ? nil : PlannerMotion.snappy, value: UndoCenter.shared.entry?.id)
    }

    // MARK: What is on

    @ViewBuilder
    private func nowLine(at now: Date) -> some View {
        let minute = DayKeyFormatter.minuteOfDay(from: now)
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: now)
            .filter { !$0.isBookendAnchor && !$0.isCompleted }
            .sorted { $0.startMinute < $1.startMinute }
        let running = blocks.first { $0.startMinute <= minute && minute < $0.endMinute }
        let next = blocks.first { $0.startMinute > minute }
        let tasksByID = Dictionary(allTasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        if let running, let task = tasksByID[running.taskID] {
            let done = Double(minute - running.startMinute) / Double(max(1, running.durationMinutes))
            Button { onFocus(task) } label: {
                line(
                    progress: done,
                    color: TaskColorStyle(token: running.colorToken).badgeColor,
                    symbol: running.iconName,
                    title: running.title,
                    detail: Self.timeLeft(running.endMinute - minute)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Now: \(running.title), \(Self.timeLeft(running.endMinute - minute))")
            .accessibilityHint("Opens Focus.")
        } else if let next, let task = tasksByID[next.taskID] {
            Button { onOpen(task) } label: {
                line(
                    progress: 0,
                    color: TaskColorStyle(token: next.colorToken).badgeColor,
                    symbol: next.iconName,
                    title: next.title,
                    detail: "at \(DayKeyFormatter.formatTime(minuteOfDay: next.startMinute))"
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next: \(next.title) at \(DayKeyFormatter.formatTime(minuteOfDay: next.startMinute))")
        } else {
            let hasAnyToday = allTasks.contains { !$0.isBookendAnchor && $0.occurs(on: now) && !$0.isAllDay }
            Text(hasAnyToday ? "Nothing more today" : "Nothing planned today")
                .font(.subheadline)
                .foregroundStyle(PlannerTheme.inkSecondary)
                .lineLimit(1)
        }
    }

    /// A small ring that fills as the task runs, the task's symbol inside, its title, and a
    /// quieter detail: the time left, or when it starts.
    private func line(progress: Double, color: Color, symbol: String, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.28), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: min(1, max(0, progress)))
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
            }
            .frame(width: 28, height: 28)

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PlannerTheme.inkPrimary)
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: 4)

            Text(detail)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(PlannerTheme.inkSecondary)
                .lineLimit(1)
        }
        .contentShape(.rect)
    }

    /// "36 min left", "1 h left", "1 h 20 min left".
    static func timeLeft(_ minutes: Int) -> String {
        let minutes = max(1, minutes)
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest) min left" }
        if rest == 0 { return "\(hours) h left" }
        return "\(hours) h \(rest) min left"
    }

    // MARK: After a change

    private func undoLine(_ entry: UndoCenter.Entry, accent: Color) -> some View {
        HStack(spacing: 8) {
            Text(entry.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PlannerTheme.inkPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("Undo", action: onUndo)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent.readable())
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityElement(children: .contain)
        .task(id: entry.id) {
            // VoiceOver users get longer to reach the button.
            let seconds = UIAccessibility.isVoiceOverRunning ? 12 : 6
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { UndoCenter.shared.dismiss(entry.id) }
        }
    }

    // MARK: While a task is carried

    /// The other screen, named, for a carried task to rest on: resting opens that screen under the
    /// finger, as the tab bar used to.
    private func dropTarget(accent: Color) -> some View {
        let toToday = selectedTab == .inbox
        let hovering = toToday ? dragCoordinator.isHoveringTimelineTab : dragCoordinator.isHoveringInboxTab
        return HStack(spacing: 8) {
            Image(systemName: toToday ? RootTab.timeline.iconName : RootTab.inbox.iconName)
            Text(toToday ? "Rest here to open Today" : "Rest here to open Inbox")
                .lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(hovering ? accent.readable() : PlannerTheme.inkPrimary)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(hovering ? accent.opacity(0.22) : Color.clear, in: .capsule)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            // Only the screen named is a target; the other is cleared, since both share this place.
            if toToday {
                dragCoordinator.timelineTabFrame = frame
                dragCoordinator.inboxTabFrame = .zero
            } else {
                dragCoordinator.inboxTabFrame = frame
                dragCoordinator.timelineTabFrame = .zero
            }
        }
        // A new target when the screen it names changes, so its place is measured afresh.
        .id(toToday)
        .onDisappear {
            dragCoordinator.timelineTabFrame = .zero
            dragCoordinator.inboxTabFrame = .zero
        }
    }
}
