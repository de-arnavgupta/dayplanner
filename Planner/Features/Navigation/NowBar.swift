import SwiftUI

/// The strip above the tab bar: the mini player of the day. Like Music's, it is there only while
/// something is playing: a task under way at this moment (whatever day the page shows), a change
/// just made (with Undo), or a task being carried, when it becomes the place to drop it on the
/// other screen. With nothing to say it is not shown; the + lives in the top bar.
///
/// On iOS 26 and later it is the tab view's bottom accessory, so the system draws its glass,
/// shrinks it beside the tab bar when the bar is minimised, and moves it with the keyboard.
struct NowBar: View {
    let allTasks: [PlannerTask]
    let selectedTab: RootTab
    let dragCoordinator: SpatialDragCoordinator
    /// A running task was tapped: open Focus for it.
    let onFocus: (PlannerTask) -> Void
    let onUndo: () -> Void

    /// The tasks under way at this moment, the one ending soonest first.
    static func underWay(in tasks: [PlannerTask], at now: Date) -> [TimelineRenderBlock] {
        let minute = DayKeyFormatter.minuteOfDay(from: now)
        return TimelineLayoutEngine.dayBlocks(from: tasks, on: now)
            .filter { !$0.isBookendAnchor && !$0.isCompleted && $0.startMinute <= minute && minute < $0.endMinute }
            .sorted { ($0.endMinute, $0.startMinute) < ($1.endMinute, $1.startMinute) }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Just after the Undo line leaves, a tap meant for Undo must not open Focus in its place.
    @State private var quietUntil = Date.distantPast
    private var preferences: AppPreferences { .shared }

    var body: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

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
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 16)
        .animation(reduceMotion ? nil : PlannerMotion.snappy, value: dragCoordinator.isDragging)
        .animation(reduceMotion ? nil : PlannerMotion.snappy, value: UndoCenter.shared.entry?.id)
        .onChange(of: UndoCenter.shared.entry?.id) { old, new in
            if old != nil, new == nil { quietUntil = Date().addingTimeInterval(0.8) }
        }
    }

    // MARK: What is on

    @ViewBuilder
    private func nowLine(at now: Date) -> some View {
        let minute = DayKeyFormatter.minuteOfDay(from: now)
        let running = Self.underWay(in: allTasks, at: now)
        let tasksByID = Dictionary(allTasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        if let first = running.first, let task = tasksByID[first.taskID] {
            // A tap opens the task ending soonest, the one most likely wanted, in one step, as the
            // mini player in Music opens what is playing. When several share this moment, a small
            // ring stands for each and touch and hold lists them all, to focus on another.
            let others = running.dropFirst().map {
                Ring(progress: Double(minute - $0.startMinute) / Double(max(1, $0.durationMinutes)),
                     color: TaskColorStyle(token: $0.colorToken).badgeColor, symbol: $0.iconName)
            }
            let label = line(
                ring: Ring(progress: Double(minute - first.startMinute) / Double(max(1, first.durationMinutes)),
                           color: TaskColorStyle(token: first.colorToken).badgeColor, symbol: first.iconName),
                others: Array(others),
                title: first.title,
                detail: Self.timeLeft(first.endMinute - minute)
            )
            let button = Button {
                guard Date() >= quietUntil else { return }
                onFocus(task)
            } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel(running.count == 1
                    ? "Now: \(first.title), \(Self.timeLeft(first.endMinute - minute))"
                    : "\(running.count) under way. Ending first: \(first.title), \(Self.timeLeft(first.endMinute - minute))")
                .accessibilityHint("Opens Focus.")
            if running.count == 1 {
                button
            } else {
                button
                    .contextMenu {
                        Section("Under way") {
                            ForEach(running) { block in
                                if let task = tasksByID[block.taskID] {
                                    Button {
                                        onFocus(task)
                                    } label: {
                                        Label("\(block.title), \(Self.timeLeft(block.endMinute - minute))", systemImage: block.iconName)
                                    }
                                }
                            }
                        }
                    }
                    // VoiceOver reaches each one from the actions rotor rather than a hidden press.
                    .accessibilityActions {
                        ForEach(running.dropFirst()) { block in
                            if let task = tasksByID[block.taskID] {
                                Button("Focus on \(block.title)") { onFocus(task) }
                            }
                        }
                    }
            }
        }
    }

    /// A small ring that fills as a task runs, with its symbol inside.
    struct Ring {
        let progress: Double
        let color: Color
        let symbol: String
    }

    private func ringView(_ ring: Ring, size: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(ring.color.opacity(0.28), lineWidth: 3)
            Circle()
                .trim(from: 0, to: min(1, max(0, ring.progress)))
                .stroke(ring.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: ring.symbol)
                .font(size < 28 ? .system(size: 9, weight: .semibold) : .caption2.weight(.semibold))
                .foregroundStyle(ring.color)
        }
        .frame(width: size, height: size)
    }

    /// The ring of the task ending soonest, a smaller ring for one more under way (a count past
    /// that), its title, and a quieter detail: the time left.
    private func line(ring: Ring, others: [Ring], title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ringView(ring, size: 28)
                if let second = others.first {
                    ringView(second, size: 22)
                }
                if others.count > 1 {
                    Text("+\(others.count - 1)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(PlannerTheme.inkSecondary)
                }
            }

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
        // The + has nothing to open: let go on the bar and the new task goes to the Inbox.
        let addingToInbox = !toToday && dragCoordinator.payload == .creatingFromFAB
        return HStack(spacing: 8) {
            Image(systemName: toToday ? RootTab.timeline.iconName : RootTab.inbox.iconName)
            Text(toToday ? "Rest here to open Today" : addingToInbox ? "Let go here to add to Inbox" : "Rest here to open Inbox")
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
