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
    /// Beside the minimised tab bar, scrolled down: one ring, and the time left only if it fits.
    var compact: Bool = false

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
    /// A finger sliding along the bar: a swipe meant for the page beneath, not a tap.
    @GestureState private var isSliding = false
    private var preferences: AppPreferences { .shared }

    var body: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        Group {
                if let entry = UndoCenter.shared.entry {
                    undoLine(entry, accent: accent)
                } else if let session = FocusSessionStore.shared.session,
                          let task = allTasks.first(where: { $0.id == session.taskID }) {
                    // A focus session runs on here while Focus is closed; a tap opens it again.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        focusLine(session, task: task, at: context.date)
                    }
                } else {
                    // Twice a minute is often enough for "36 min left" to keep pace.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        nowLine(at: context.date)
                    }
                }
            }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 16)
        // A bar of fixed height above the tabs, as the tab bar itself: its words stop growing
        // where the bar would no longer hold them. VoiceOver reads it in full.
        .railTextSize()
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: dragCoordinator.isDragging)
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: UndoCenter.shared.entry?.id)
        // A button counts a finger that slid along it and lifted as a tap; the bar does not.
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .updating($isSliding) { _, sliding, _ in sliding = true }
                .onChanged { _ in quietUntil = Date().addingTimeInterval(0.5) }
                .onEnded { _ in quietUntil = Date().addingTimeInterval(0.3) }
        )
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
                guard !isSliding, Date() >= quietUntil else { return }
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

    /// The session's task, how far through it, and the time left, or Paused.
    private func focusLine(_ session: FocusSession, task: PlannerTask, at now: Date) -> some View {
        let style = TaskColorStyle(token: task.colorToken)
        let remaining = session.shown.remainingSeconds(at: now)
        let state = session.label(at: now)
        let time = FocusTimerView.formatted(remaining, hideSeconds: false)
        let detail = state == "Focusing" ? time : session.isTimeUp(at: now) ? state : "\(state) · \(time)"
        return Button {
            guard !isSliding, Date() >= quietUntil else { return }
            onFocus(task)
        } label: {
            line(
                ring: Ring(progress: session.taskFraction(at: now), color: style.badgeColor,
                           symbol: session.isBreak ? "cup.and.saucer.fill" : task.iconName),
                others: [],
                title: task.title,
                detail: detail
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Focus: \(task.title), \(state), \(time)")
        .accessibilityHint("Opens Focus.")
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
    @ViewBuilder
    private func line(ring: Ring, others: [Ring], title: String, detail: String) -> some View {
        if compact {
            // Half the width: the other rings go, and the time left goes before the name is cut.
            ViewThatFits(in: .horizontal) {
                fullLine(ring: ring, others: [], title: title, detail: detail)
                // "44 min left" as "44 min" first.
                fullLine(ring: ring, others: [], title: title, detail: detail.replacingOccurrences(of: " left", with: ""))
                fullLine(ring: ring, others: [], title: title, detail: nil)
            }
        } else {
            fullLine(ring: ring, others: others, title: title, detail: detail)
        }
    }

    private func fullLine(ring: Ring, others: [Ring], title: String, detail: String?) -> some View {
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

            if let detail {
                Text(detail)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .lineLimit(1)
            }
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
}

/// Tells the Now bar whether it sits beside the minimised tab bar (iOS 26), so it can shorten.
@available(iOS 26.0, *)
struct NowBarPlacementReader<Content: View>: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let content: (Bool) -> Content
    var body: some View { content(placement == .inline) }
}
