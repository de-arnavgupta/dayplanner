import SwiftData
import SwiftUI
import TipKit
import UIKit

/// One task, made big: an open arch from the task's start to its end, filled as far as the work
/// has gone, with the time left inside, and the task's steps and notes beneath (section 9).
/// Closing only shrinks it: the session runs on in the Now bar, the dial's centre and the Lock
/// Screen (MED-9.1).
struct FocusTimerView: View {
    let task: PlannerTask
    let session: FocusSession
    /// Shrinks Focus; the session keeps running.
    let onClose: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 50

    @AppStorage("focusKeepScreenOn") private var keepScreenOn = true
    @AppStorage("focusHideSeconds") private var hideSeconds = false
    /// Minutes early, while asking whether to free up the rest of the task's time.
    @State private var finishedEarly: Int?

    private var store: FocusSessionStore { .shared }
    private var secondsTip: TapSecondsHideTip { TapSecondsHideTip() }

    var body: some View {
        let style = TaskColorStyle(token: task.colorToken)
        let color = session.isBreak ? TaskPaletteColor.sage.baseColor : style.badgeColor

        NavigationStack {
            List {
                Section {
                    // Redraws the number and the arch on the whole seconds of the deadline.
                    TimelineView(.periodic(from: tickAnchor, by: 1)) { context in
                        arch(at: context.date, color: color)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))

                    Text(task.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(PlannerTheme.inkPrimary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)

                    TipView(secondsTip)
                        .tipImageStyle(color)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                // Ticking steps is what people do while they focus (MED-9.2).
                if !task.sortedSubtasks.isEmpty {
                    Section("Steps") {
                        ForEach(task.sortedSubtasks) { step in
                            stepRow(step, color: color)
                        }
                    }
                }

                if !task.notes.isEmpty {
                    Section("Notes") {
                        Text(task.notes)
                            .font(.body)
                            .foregroundStyle(PlannerTheme.inkPrimary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background {
                LinearGradient(
                    colors: [Color(uiColor: .systemGroupedBackground), color.opacity(colorScheme == .dark ? 0.16 : 0.10)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
            .safeAreaInset(edge: .bottom) {
                controls(style: style)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "chevron.down", action: onClose)
                        .accessibilityHint("Focus keeps running. Open it again from the bar above the tabs.")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    moreMenu
                }
            }
        }
        .tint(color.readable())
        .confirmationDialog(
            "Finished \(finishedEarly ?? 0) Minutes Early",
            isPresented: Binding(get: { finishedEarly != nil }, set: { if !$0 { finishedEarly = nil } }),
            titleVisibility: .visible
        ) {
            Button("Free Up the Time") { complete(shortening: true) }
            Button("Keep the Plan") { complete(shortening: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Free Up the Time ends \(task.title) now, so the rest of its time is open on the day.")
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepScreenOn }
        .onChange(of: keepScreenOn) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: scenePhase) { _, phase in
            // A round that ended while the app was away is caught up on return.
            if phase == .active { store.check() }
        }
        .task(id: session.isRunning) {
            // Offer the hide-seconds tip once the session has settled in.
            guard session.isRunning, !TapSecondsHideTip.hasRunFocusForAWhile else { return }
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { TapSecondsHideTip.hasRunFocusForAWhile = true }
        }
    }

    /// The last whole second of the deadline, so ticks land exactly when the digits change.
    private var tickAnchor: Date {
        guard let end = session.shown.endDate else { return .now }
        return end.addingTimeInterval(-ceil(end.timeIntervalSinceNow))
    }

    // MARK: The arch

    private func arch(at now: Date, color: Color) -> some View {
        let remaining = session.shown.remainingSeconds(at: now)
        let fraction = session.taskFraction(at: now)
        let start = task.startMinuteOfDay
        let label = session.label(at: now)

        return FocusArch(
            fraction: fraction,
            notch: session.roundEndFraction(at: now),
            color: color,
            dimmed: session.isBreak,
            reduceMotion: reduceMotion,
            startLabel: start.map { DayKeyFormatter.formatTime(minuteOfDay: $0 % 1440) },
            endLabel: start.map { DayKeyFormatter.formatTime(minuteOfDay: ($0 + task.durationMinutes) % 1440) }
        ) {
            // Tap the time for a calmer view without seconds (KEEP-9.2).
            Button {
                secondsTip.invalidate(reason: .actionPerformed)
                AudioHapticEngine.shared.playSelectionTick()
                PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) { hideSeconds.toggle() }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: session.isBreak ? "cup.and.saucer.fill" : task.iconName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(color)
                        .padding(.bottom, 4)
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(label == "Focusing" || label == "Break" ? color.readable() : PlannerTheme.inkSecondary)
                    Text(Self.formatted(remaining, hideSeconds: hideSeconds))
                        .font(.system(size: numberSize, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(PlannerTheme.inkPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .contentTransition(.numericText(countsDown: true))
                    Text(caption(at: now))
                        .font(.subheadline)
                        .foregroundStyle(PlannerTheme.inkSecondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label). \(Self.spoken(remaining)) \(caption(at: now)).")
            .accessibilityHint(hideSeconds ? "Shows the seconds." : "Hides the seconds.")
        }
        .frame(maxWidth: .infinity)
    }

    /// What the number is counting: the task, this round, or the break.
    private func caption(at now: Date) -> String {
        if session.isTimeUp(at: now) { return "of \(task.durationMinutes) min" }
        if session.isBreak { return "of break left" }
        return session.phase == nil ? "left in task" : "left in this round"
    }

    /// "36:12", "1:05:12"; without seconds, "36 min" or "1 h 5 min".
    nonisolated static func formatted(_ seconds: Int, hideSeconds: Bool) -> String {
        let seconds = max(0, seconds)
        if hideSeconds {
            let minutes = Int((Double(seconds) / 60).rounded(.up))
            let hours = minutes / 60, rest = minutes % 60
            if hours == 0 { return "\(rest) min" }
            return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
        }
        let hours = seconds / 3600, minutes = (seconds % 3600) / 60, secs = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    private static func spoken(_ seconds: Int) -> String {
        Duration.seconds(max(0, seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    // MARK: Steps

    private func stepRow(_ step: TaskSubtask, color: Color) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : PlannerMotion.crispTap) {
                step.isCompleted.toggle()
            }
            try? modelContext.save()
            AudioHapticEngine.shared.playSubtaskToggleFeedback()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: step.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(step.isCompleted ? color : Color(uiColor: .tertiaryLabel))
                    .contentTransition(.symbolEffect(.replace))
                Text(step.displayTitle)
                    .foregroundStyle(step.isCompleted ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                    .strikethrough(step.isCompleted)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(step.displayTitle)
        .accessibilityValue(step.isCompleted ? "Done" : "Not done")
        .accessibilityAddTraits(step.isCompleted ? .isSelected : [])
    }

    // MARK: More

    /// The timer's mode, Keep Screen On and Hide Seconds, each named, and End Focus (MIN-9.1, 9.2).
    private var moreMenu: some View {
        Menu("More", systemImage: "ellipsis") {
            Picker("Timer", selection: Binding(get: { session.mode }, set: { store.setMode($0) })) {
                ForEach(FocusMode.allCases) { mode in
                    Text(mode.name).tag(mode)
                }
            }
            .pickerStyle(.inline)

            Section {
                Toggle("Keep Screen On", systemImage: "sun.max", isOn: $keepScreenOn)
                Toggle("Hide Seconds", systemImage: "timer", isOn: $hideSeconds)
            }

            Section {
                Button("End Focus", systemImage: "stop.circle", role: .destructive) {
                    store.end()
                    onClose()
                }
            }
        }
    }

    // MARK: Controls

    private func controls(style: TaskColorStyle) -> some View {
        TimelineView(.periodic(from: tickAnchor, by: 1)) { context in
            let timeUp = session.isTimeUp(at: context.date)
            HStack(spacing: 14) {
                if timeUp {
                    // Ran over: more time on the task, and on the day's plan (MED-9.3).
                    Button {
                        addTenMinutes()
                    } label: {
                        Label("10 More Minutes", systemImage: "plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .nativeSecondaryButton()
                    .controlSize(.large)
                } else {
                    Button {
                        AudioHapticEngine.shared.playSelectionTick()
                        store.togglePause()
                    } label: {
                        Label(session.isRunning ? "Pause" : "Resume", systemImage: session.isRunning ? "pause.fill" : "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .nativeSecondaryButton()
                    .controlSize(.large)
                }

                Button {
                    completeTapped(at: context.date)
                } label: {
                    Label("Complete", systemImage: "checkmark")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                // Deepened until white reads on it at 4.5 to 1 (MIN-9.3).
                .nativeProminentButton(tint: style.badgeColor.fillUnderWhite)
                .controlSize(.large)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 8)
        }
    }

    // MARK: Actions

    /// Finishing early on a task under way offers to free the rest of its time (MED-9.3).
    private func completeTapped(at now: Date) {
        let nowMinute = DayKeyFormatter.minuteOfDay(from: now)
        if let start = task.startMinuteOfDay,
           session.dayKey == DayKeyFormatter.string(from: now),
           nowMinute >= start {
            let early = start + task.durationMinutes - nowMinute
            if early >= 5 {
                finishedEarly = early
                return
            }
        }
        complete(shortening: false)
    }

    private func complete(shortening: Bool) {
        let dayKey = session.dayKey
        if shortening, let start = task.startMinuteOfDay {
            let length = max(5, DayKeyFormatter.minuteOfDay(from: Date()) - start)
            TaskQuickActions.change(
                task,
                on: dayKey,
                message: "\(task.title) done at \(DayKeyFormatter.formatTime(minuteOfDay: (start + length) % 1440))",
                in: modelContext
            ) { done in
                done.durationMinutes = length
                if !done.isCompleted(on: dayKey) { done.toggleCompleted(on: dayKey) }
            }
            try? modelContext.save()
        } else if !task.isCompleted(on: dayKey) {
            task.toggleCompleted(on: dayKey)
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playCompletionFeedback()
        store.end()
        onClose()
    }

    /// Ten more minutes from now, and the task made long enough to hold them.
    private func addTenMinutes() {
        let dayKey = session.dayKey
        if let start = task.startMinuteOfDay {
            let wanted = min(1440 - start, DayKeyFormatter.minuteOfDay(from: Date()) + 10 - start)
            if wanted > task.durationMinutes {
                TaskQuickActions.change(task, on: dayKey, message: "\(task.title) runs 10 minutes more", in: modelContext) {
                    $0.durationMinutes = wanted
                }
                try? modelContext.save()
            }
        }
        AudioHapticEngine.shared.playSelectionTick()
        store.addTime(minutes: 10)
    }

    // MARK: When Focus is offered

    /// A full block runs to the block's end when it's already under way (focusing at 18:20 on an
    /// 18:00-19:00 block gives 40 minutes), otherwise for the block's whole length.
    nonisolated static func fullBlockSeconds(startMinute: Int?, durationMinutes: Int, isToday: Bool, nowSecond: Int) -> Int {
        let whole = max(1, durationMinutes) * 60
        guard isToday, let startMinute else { return whole }
        let startSecond = startMinute * 60
        let endSecond = startSecond + whole
        guard nowSecond >= startSecond, nowSecond < endSecond else { return whole }
        return max(60, endSecond - nowSecond)
    }

    /// Focus is offered for a task that is under way or starts within the half hour, on today only:
    /// a task next week, or one already over, can't be focused on now (MIN-4.6).
    nonisolated static func isFocusable(startMinute: Int, durationMinutes: Int, isToday: Bool, nowSecond: Int) -> Bool {
        guard isToday else { return false }
        let start = startMinute * 60
        let end = start + max(1, durationMinutes) * 60
        return nowSecond < end && start - nowSecond <= 30 * 60
    }

    /// The word over the countdown follows what the timer is doing.
    nonisolated static func phaseLabel(remaining: Int, isRunning: Bool, isBreak: Bool) -> String {
        if remaining <= 0 { return "Time's Up" }
        if !isRunning { return "Paused" }
        return isBreak ? "Break" : "Focusing"
    }
}

/// An open arch: three quarters of a circle, open at the bottom so it is never read as a closed
/// progress ring or as the day dial. It runs from the task's start (bottom left) to its end
/// (bottom right) and fills as far as the work has gone.
private struct FocusArch<Center: View>: View {
    let fraction: Double
    let notch: Double?
    let color: Color
    let dimmed: Bool
    let reduceMotion: Bool
    let startLabel: String?
    let endLabel: String?
    @ViewBuilder let center: () -> Center

    @ScaledMetric(relativeTo: .body) private var lineWidth: CGFloat = 14

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let radius = side / 2 - lineWidth / 2
            let middle = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let foot = radius * 0.7071

            ZStack {
                ArchShape(to: 1)
                    .stroke(Color(uiColor: .tertiarySystemFill), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .padding(lineWidth / 2)
                ArchShape(to: fraction)
                    .stroke(color.opacity(dimmed ? 0.45 : 1), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .padding(lineWidth / 2)
                    // Ticks once a second; a one-second linear move keeps the arch running between ticks.
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: fraction)

                // Where this round ends: the number's target, on the arch.
                if let notch {
                    let angle = Angle.degrees(ArchShape.start + ArchShape.sweep * notch).radians
                    Circle()
                        .fill(PlannerTheme.inkPrimary)
                        .frame(width: lineWidth * 0.42, height: lineWidth * 0.42)
                        .position(x: middle.x + radius * cos(angle), y: middle.y + radius * sin(angle))
                }

                center()
                    .frame(width: radius * 1.5)
                    .position(middle)

                if let startLabel, let endLabel {
                    Text(startLabel)
                        .position(x: middle.x - foot, y: middle.y + foot + lineWidth + 6)
                    Text(endLabel)
                        .position(x: middle.x + foot, y: middle.y + foot + lineWidth + 6)
                }
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(PlannerTheme.inkSecondary)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 300)
        .padding(.horizontal, 36)
        .padding(.bottom, 12)
    }
}

/// Three quarters of a circle from bottom left, clockwise over the top, to bottom right, drawn as
/// far as `to` (0 to 1).
private struct ArchShape: Shape {
    static let start = 135.0
    static let sweep = 270.0

    var to: Double

    var animatableData: Double {
        get { to }
        set { to = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let side = min(rect.width, rect.height)
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: side / 2,
            startAngle: .degrees(Self.start),
            endAngle: .degrees(Self.start + Self.sweep * max(0, min(1, to))),
            clockwise: false
        )
        return path
    }
}
