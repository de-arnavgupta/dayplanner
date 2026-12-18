import SwiftData
import SwiftUI
import TipKit
import UIKit

enum FocusIntervalPreset: String, CaseIterable, Identifiable {
    case block = "Whole Task"
    case pomodoro = "Pomodoro (25/5)"
    case deepWork = "Deep Focus (50/10)"

    var id: String { rawValue }
}

struct FocusTimerView: View {
    let task: PlannerTask
    let dayKey: String

    @ScaledMetric(relativeTo: .largeTitle) private var countdownSize: CGFloat = 52
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var preset: FocusIntervalPreset = .block
    @State private var totalSeconds: Int = 900
    /// What the ring measures against: the whole block in Full Block, so a task a third done
    /// starts a third full; the phase's own length otherwise (B15).
    @State private var ringSeconds: Int = 900
    /// The phase's deadline. The display reads it on each tick, so the time left stays right while
    /// the app is in the background, and it matches the Live Activity, which counts to the same date.
    @State private var countdown = FocusCountdown(seconds: 900, startingAt: .now)
    @State private var isBreakPhase = false
    @State private var showSeconds = true
    @State private var keepScreenAwake = true

    private var secondsTip: TapSecondsHideTip { TapSecondsHideTip() }

    var body: some View {
        let style = TaskColorStyle(token: task.colorToken)
        let activeColor = isBreakPhase ? TaskPaletteColor.sage.baseColor : style.badgeColor

        ZStack {
            LinearGradient(
                colors: [
                    PlannerTheme.paperCanvas,
                    activeColor.opacity(colorScheme == .dark ? 0.18 : 0.12)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 20) {
                // Top Bar
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(PlannerTheme.inkPrimary)
                            .frame(width: 44, height: 44)
                            .background(PlannerTheme.elevatedSurface, in: .circle)
                    }
                    .accessibilityLabel("Exit Focus Mode")

                    Spacer()

                    Picker("Interval", selection: $preset) {
                        ForEach(FocusIntervalPreset.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(activeColor)
                    .onChange(of: preset) { _, newPreset in
                        configurePreset(newPreset)
                    }

                    Spacer()

                    Button {
                        keepScreenAwake.toggle()
                        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
                        AudioHapticEngine.shared.playSelectionTick()
                    } label: {
                        Image(systemName: keepScreenAwake ? "sun.max.fill" : "moon.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(keepScreenAwake ? activeColor : PlannerTheme.inkSecondary)
                            .frame(width: 44, height: 44)
                            .background(PlannerTheme.elevatedSurface, in: .circle)
                    }
                    .accessibilityLabel(keepScreenAwake ? "Keeping screen awake" : "Auto-lock allowed")
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                // Redraws only the digits and the ring, on the whole seconds of the deadline.
                TimelineView(.periodic(from: tickAnchor, by: 1)) { context in
                    let remainingSeconds = countdown.remainingSeconds(at: context.date)
                    let progress = ringSeconds > 0 ? min(1, max(0, 1.0 - (Double(remainingSeconds) / Double(ringSeconds)))) : 1.0
                    VStack(spacing: 20) {
                        // Tap-to-Hide-Seconds Countdown
                        Button {
                            secondsTip.invalidate(reason: .actionPerformed)
                            AudioHapticEngine.shared.playSelectionTick()
                            PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
                                showSeconds.toggle()
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Text(Self.phaseLabel(remaining: remainingSeconds, isRunning: countdown.isRunning, isBreak: isBreakPhase))
                                    .font(.subheadline.weight(.semibold))
                                    .fontDesign(.rounded)
                                    .foregroundStyle(activeColor.readable())

                                Text(formattedCountdown(remainingSeconds))
                                    .font(.system(size: countdownSize, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                                    .monospacedDigit()
                                    .foregroundStyle(PlannerTheme.inkPrimary)
                                    .contentTransition(.numericText())
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remaining time \(formattedCountdown(remainingSeconds)). Tap to toggle seconds.")

                        // Circular Progress Ring around Task Icon
                        ZStack {
                            Circle()
                                .inset(by: 8)
                                .stroke(activeColor.opacity(0.18), lineWidth: 16)

                            Circle()
                                .inset(by: 8)
                                .trim(from: 0, to: CGFloat(max(0, min(1, progress))))
                                .stroke(activeColor, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                // Ticks once a second; a one-second linear move makes the ring run smoothly between ticks.
                                .animation(reduceMotion ? nil : .linear(duration: 1), value: progress)

                            Circle()
                                .inset(by: 37)
                                .fill(activeColor.opacity(0.14))

                            Image(systemName: isBreakPhase ? "cup.and.saucer.fill" : task.iconName)
                                .font(.system(size: 46, weight: .semibold))
                                .foregroundStyle(activeColor)
                        }
                        // Sized from the screen rather than a fixed 210pt: a bit over half the width,
                        // at most 260pt, and no more than a quarter of the height so it fits in
                        // landscape. Circles draw at the smaller side, so the ring stays round.
                        .containerRelativeFrame([.horizontal, .vertical]) { length, axis in
                            min(260, axis == .horizontal ? length * 0.56 : length * 0.27)
                        }
                    }
                }

                VStack(spacing: 6) {
                    Text(task.title)
                        .plannerText(.title2, weight: .bold)
                        .foregroundStyle(PlannerTheme.inkPrimary)
                        .multilineTextAlignment(.center)
                    if !task.notes.isEmpty {
                        Text(task.notes)
                            .plannerText(.subheadline)
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 28)

                // Subtasks directly inside Focus Mode
                if !task.sortedSubtasks.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(task.sortedSubtasks) { sub in
                                Button {
                                    sub.isCompleted.toggle()
                                    try? modelContext.save()
                                    AudioHapticEngine.shared.playSubtaskToggleFeedback()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: sub.isCompleted ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(sub.isCompleted ? activeColor : PlannerTheme.inkTertiary)
                                        Text(sub.displayTitle)
                                            .plannerText(.subheadline, weight: .medium)
                                            .foregroundStyle(sub.isCompleted ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                                            .strikethrough(sub.isCompleted)
                                        Spacer()
                                    }
                                    .padding(12)
                                    .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 24)
                    }
                    .frame(maxHeight: 150)
                }

                Spacer()

                // An inline tip in the free space above the controls: a popover had no room above
                // the digits and covered the ring instead.
                TipView(secondsTip)
                    .tipImageStyle(activeColor)
                    .tint(activeColor)
                    .padding(.horizontal, 20)

                // Transport Controls
                HStack(spacing: 14) {
                    Button {
                        AudioHapticEngine.shared.playSelectionTick()
                        let now = Date()
                        if countdown.isRunning {
                            countdown.pause(at: now)
                        } else {
                            countdown.resume(at: now)
                        }
                        FocusLiveActivityManager.shared.update(countdown: countdown, isBreakPhase: isBreakPhase)
                    } label: {
                        Label(countdown.isRunning ? "Pause" : "Resume", systemImage: countdown.isRunning ? "pause.fill" : "play.fill")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .nativeSecondaryButton()
                    .controlSize(.large)

                    Button {
                        if !task.isCompleted(on: dayKey) {
                            task.toggleCompleted(on: dayKey)
                            try? modelContext.save()
                        }
                        AudioHapticEngine.shared.playCompletionFeedback()
                        dismiss()
                    } label: {
                        Label("Complete", systemImage: "checkmark")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .nativeProminentButton(tint: activeColor)
                    .controlSize(.large)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
            }
        }
        .onAppear {
            configurePreset(.block)
            UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            FocusLiveActivityManager.shared.endAll()
        }
        .task(id: countdown) {
            guard countdown.isRunning else { return }
            // Offer the hide-seconds tip once the session has settled in.
            let elapsed = Double(totalSeconds) - countdown.remaining(at: .now)
            if elapsed < 10, !TapSecondsHideTip.hasRunFocusForAWhile {
                try? await Task.sleep(for: .seconds(10 - elapsed))
                guard !Task.isCancelled else { return }
                TapSecondsHideTip.hasRunFocusForAWhile = true
            }
            try? await Task.sleep(for: .seconds(countdown.remaining(at: .now)))
            guard !Task.isCancelled else { return }
            finishPhaseIfDue()
        }
        .onChange(of: scenePhase) { _, phase in
            // The sleep above doesn't fire while suspended; catch a phase that ended in the background.
            if phase == .active { finishPhaseIfDue() }
        }
    }

    /// The last whole second of the deadline, so ticks land exactly when the digits change.
    private var tickAnchor: Date {
        guard let end = countdown.endDate else { return .now }
        return end.addingTimeInterval(-ceil(end.timeIntervalSinceNow))
    }

    private func finishPhaseIfDue() {
        let now = Date()
        guard countdown.isRunning, countdown.isFinished(at: now) else { return }
        AudioHapticEngine.shared.playFocusBell()
        if preset != .block {
            isBreakPhase.toggle()
            totalSeconds = isBreakPhase
                ? breakOrWorkMinutes(for: preset, isBreak: true) * 60
                : workSeconds(for: preset, at: now)
            ringSeconds = totalSeconds
            countdown = FocusCountdown(seconds: totalSeconds, startingAt: now)
        } else {
            countdown.pause(at: now)
        }
        FocusLiveActivityManager.shared.update(countdown: countdown, isBreakPhase: isBreakPhase)
    }

    private func formattedCountdown(_ remainingSeconds: Int) -> String {
        if showSeconds {
            let mins = remainingSeconds / 60
            let secs = remainingSeconds % 60
            return String(format: "%02d:%02d", mins, secs)
        } else {
            let mins = max(1, Int(ceil(Double(remainingSeconds) / 60.0)))
            return "\(mins)m left"
        }
    }

    private func configurePreset(_ preset: FocusIntervalPreset) {
        isBreakPhase = false
        if preset == .block {
            let now = Date()
            totalSeconds = blockSecondsLeft(at: now)
            ringSeconds = max(1, task.durationMinutes) * 60
        } else {
            totalSeconds = workSeconds(for: preset, at: Date())
            ringSeconds = totalSeconds
        }
        countdown = FocusCountdown(seconds: totalSeconds, startingAt: .now)
        FocusLiveActivityManager.shared.start(task: task, countdown: countdown, isBreakPhase: false)
    }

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

    private func blockSecondsLeft(at now: Date) -> Int {
        Self.fullBlockSeconds(
            startMinute: task.startMinuteOfDay,
            durationMinutes: task.durationMinutes,
            isToday: dayKey == DayKeyFormatter.string(from: now),
            nowSecond: DayKeyFormatter.secondOfDay(from: now)
        )
    }

    /// A Pomodoro or Deep Work round, but never past the task's end: 9 minutes left gives 9, not 25.
    private func workSeconds(for preset: FocusIntervalPreset, at now: Date) -> Int {
        min(breakOrWorkMinutes(for: preset, isBreak: false) * 60, blockSecondsLeft(at: now))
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

    private func breakOrWorkMinutes(for preset: FocusIntervalPreset, isBreak: Bool) -> Int {
        switch preset {
        case .block: max(1, task.durationMinutes)
        case .pomodoro: isBreak ? 5 : 25
        case .deepWork: isBreak ? 10 : 50
        }
    }
}
