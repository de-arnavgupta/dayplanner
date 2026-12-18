import SwiftUI

/// A sample day on the day dial. `elapsed` runs it from the morning (0) to where it rests (1): the
/// first pill takes its color as its task passes, and the second fills part of the way. That is
/// how the dial is read, shown once. The faint stretch of the line follows the wake-up and bedtime,
/// and a calendar event joins the day once the calendar is switched on.
///
/// The sample tasks can be held and glided round the circle, so the one gesture the dial has can be
/// tried before there is anything real to move.
struct OnboardingDayPreview: View, Animatable {
    var elapsed: Double
    var wakeMinute: Int
    var sleepMinute: Int
    /// A calendar event appears inside the line once the calendar is switched on.
    var showsCalendarEvent = false
    /// A bell sits beside the running task's end time once alerts are switched on.
    var showsAlerts = false

    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where each sample task was glided to, as minutes after midnight.
    @State private var movedStarts: [String: Int] = [:]

    private struct Sample {
        let id: String
        let title: String
        let symbol: String
        let color: TaskPaletteColor
        /// Minutes after wake-up.
        let offset: Int
        let length: Int
    }

    private static let samples = [
        Sample(id: "walk", title: "Morning walk", symbol: "figure.walk", color: .sage, offset: 30, length: 45),
        Sample(id: "work", title: "Deep work", symbol: "laptopcomputer", color: .sky, offset: 120, length: 120),
        Sample(id: "lunch", title: "Lunch", symbol: "fork.knife", color: .peach, offset: 300, length: 60),
        Sample(id: "call", title: "Call home", symbol: "phone.fill", color: .lavender, offset: 450, length: 15),
        Sample(id: "gym", title: "Gym", symbol: "dumbbell.fill", color: .coral, offset: 630, length: 60)
    ]

    /// The day comes to rest part of the way through the second task.
    private var nowMinute: Double {
        let rest = Double(Self.samples[1].offset) + Double(Self.samples[1].length) * 0.45
        return Double(wakeMinute) + rest * max(0, min(1, elapsed))
    }

    private func start(of sample: Sample) -> Int {
        movedStarts[sample.id] ?? wakeMinute + sample.offset
    }

    private var pills: [DayDialPill] {
        Self.samples.map { sample in
            let start = start(of: sample)
            let end = start + sample.length
            let style = TaskColorStyle(token: sample.color.rawValue)
            let state: DayDialPill.State =
                nowMinute >= Double(end) ? .done
                : nowMinute > Double(start) ? .running(fraction: (nowMinute - Double(start)) / Double(sample.length))
                : .upcoming
            return DayDialPill(
                id: sample.id,
                startMinute: start,
                endMinute: end,
                color: style.badgeColor,
                onColor: style.onBadgeColor(colorScheme: colorScheme),
                symbol: sample.symbol,
                state: state
            )
        }
    }

    /// A calendar event, once the calendar is connected: a fixed pill like the real ones.
    private var event: [DayDialPill] {
        guard showsCalendarEvent else { return [] }
        let start = wakeMinute + 510
        return [DayDialPill(
            id: "event", startMinute: start, endMinute: start + 90,
            color: Color(.systemRed), symbol: "calendar",
            state: nowMinute >= Double(start + 90) ? .done
                : nowMinute > Double(start) ? .running(fraction: (nowMinute - Double(start)) / 90)
                : .upcoming,
            isFixed: true
        )]
    }

    var body: some View {
        let byStart = Self.samples.sorted { start(of: $0) < start(of: $1) }
        let running = byStart.first { sample in
            nowMinute > Double(start(of: sample)) && nowMinute < Double(start(of: sample) + sample.length)
        }
        let next = byStart.first { Double(start(of: $0)) >= nowMinute }

        DayDial(
            pills: pills + event,
            wakeMinute: wakeMinute,
            sleepMinute: sleepMinute,
            diameter: 320,
            onMove: { id, startMinute in movedStarts[id] = startMinute }
        ) { move in
            let moving = move.flatMap { move in Self.samples.first { $0.id == move.id } }

            VStack(spacing: 2) {
                Text(moving != nil ? "Move to" : running == nil ? "Next" : "Now")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PlannerTheme.inkSecondary)

                Text((moving ?? running ?? next)?.title ?? "")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center)

                HStack(spacing: 4) {
                    if showsAlerts, moving == nil {
                        Image(systemName: "bell.fill")
                            .font(.caption2)
                            .transition(.scale.combined(with: .opacity))
                    }
                    if let move, let moving {
                        Text(DayKeyFormatter.formatTimeRange(startMinute: move.startMinute, durationMinutes: moving.length))
                    } else if let running {
                        Text("until \(DayKeyFormatter.formatTime(minuteOfDay: (start(of: running) + running.length) % 1440))")
                    } else if let next {
                        Text("at \(DayKeyFormatter.formatTime(minuteOfDay: start(of: next) % 1440))")
                    }
                }
                .font(.subheadline)
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(PlannerTheme.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .smooth, value: showsCalendarEvent)
        .animation(reduceMotion ? nil : .smooth, value: showsAlerts)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "A sample day on a 24-hour circle. Awake from \(DayKeyFormatter.formatTime(minuteOfDay: wakeMinute)) to \(DayKeyFormatter.formatTime(minuteOfDay: sleepMinute % 1440)). A morning walk is done, deep work is under way, and lunch, a call and the gym are still ahead\(showsCalendarEvent ? ", with a calendar event in the afternoon" : "")."
        )
    }
}
