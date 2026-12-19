import SwiftUI

/// A sample day on the day dial, laid round the real time (user's choice, 19 Dec 2026): what it
/// says is under way is under way now, whenever the app is first opened. `elapsed` runs it from a
/// little before the first task (0) to now (1): the first pill takes its color as its task passes,
/// and the one under way fills part of the way. That is how the dial is read, shown once.
///
/// Wake Up and Bedtime are the sun and the moon, as on Today, and move as they are changed. A
/// calendar event joins the day once Calendar is switched on. When setup ends the sample tasks
/// leave and the sun and the moon stay where they were set, which is how the day then opens.
///
/// The sample tasks can be held and glided round the circle, so the one gesture the dial has can be
/// tried before there is anything real to move.
struct OnboardingDayPreview: View, Animatable {
    var elapsed: Double
    var wakeMinute: Int
    var sleepMinute: Int
    /// The time it is, in minutes after midnight, read once when setup opened.
    var nowMinute: Int
    /// A calendar event appears inside the line once the calendar is switched on.
    var showsCalendarEvent = false
    /// The sample tasks, until setup ends.
    var showsSamples = true
    /// What is really on today: events copied from Calendar once it is on, and the task named in
    /// the guide. Drawn as they are, beside the sample tasks and after them.
    var real: [Item] = []

    struct Item: Equatable {
        let id: String
        let title: String
        let symbol: String
        let colorToken: String
        let start: Int
        let length: Int
        let isEvent: Bool
    }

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
        let category: TaskCategory
        let start: Int
        let length: Int
    }

    /// Placed round now: a walk that is over, work under way, then a meal, a call and the gym.
    /// Anything that would fall off either end of the day is left out.
    private var samples: [Sample] {
        let now = nowMinute / 5 * 5
        let meal = now + 100
        let mealHour = (meal % 1440) / 60
        let mealTitle = mealHour < 11 ? "Breakfast" : mealHour < 16 ? "Lunch" : "Dinner"
        return [
            Sample(id: "walk", title: "Walk", symbol: "figure.walk", category: .health, start: now - 170, length: 45),
            Sample(id: "work", title: "Deep work", symbol: "laptopcomputer", category: .productivity, start: now - 50, length: 120),
            Sample(id: "meal", title: mealTitle, symbol: "fork.knife", category: .social, start: meal, length: 60),
            Sample(id: "call", title: "Call home", symbol: "phone.fill", category: .social, start: now + 220, length: 15),
            Sample(id: "gym", title: "Gym", symbol: "dumbbell.fill", category: .health, start: now + 300, length: 60)
        ]
        .filter { $0.start >= 0 && $0.start + $0.length <= 1440 }
        // A sample steps aside where something real is on the day, so the two never stack.
        .filter { sample in
            !real.contains { $0.start < sample.start + sample.length && sample.start < $0.start + $0.length }
        }
    }

    /// Where the day has got to: from just before the first sample task to now.
    private var shownMinute: Double {
        let from = Double(max(0, (samples.map(\.start).min() ?? nowMinute) - 10))
        return from + (Double(nowMinute) - from) * max(0, min(1, elapsed))
    }

    private func start(of sample: Sample) -> Int {
        movedStarts[sample.id] ?? sample.start
    }

    private func state(start: Int, length: Int) -> DayDialPill.State {
        shownMinute >= Double(start + length) ? .done
            : shownMinute > Double(start) ? .running(fraction: (shownMinute - Double(start)) / Double(length))
            : .upcoming
    }

    private var taskPills: [DayDialPill] {
        guard showsSamples else { return [] }
        return samples.map { sample in
            let start = start(of: sample)
            let style = TaskColorStyle(token: sample.category.colorToken)
            return DayDialPill(
                id: sample.id,
                startMinute: start,
                endMinute: start + sample.length,
                color: style.badgeColor,
                onColor: style.onBadgeColor(colorScheme: colorScheme),
                symbol: sample.symbol,
                state: state(start: start, length: sample.length)
            )
        }
    }

    /// Wake Up and Bedtime, drawn as Today draws them: in the Routines color, there once their
    /// time has come, never ticked. They follow the times being chosen and can't be glided here.
    private var bookendPills: [DayDialPill] {
        let style = TaskColorStyle(token: TaskCategory.routines.colorToken)
        let bed = DayWindow.windDownStartMinute(wake: wakeMinute, sleep: sleepMinute)
        return [("wake", wakeMinute, "sun.max.fill"), ("bed", bed, "moon.stars.fill")].map { id, start, symbol in
            DayDialPill(
                id: id,
                startMinute: start,
                endMinute: min(1440, start + 30),
                color: style.badgeColor,
                onColor: style.onBadgeColor(colorScheme: colorScheme),
                symbol: symbol,
                state: shownMinute >= Double(start) ? .passed : .upcoming,
                isFixed: true
            )
        }
    }

    /// A calendar event, once the calendar is connected: a fixed pill like the real ones, in the
    /// afternoon or evening after the sample call.
    private var realPills: [DayDialPill] {
        real.map { item in
            let style = TaskColorStyle(token: item.colorToken)
            return DayDialPill(
                id: "real-\(item.id)",
                startMinute: item.start,
                endMinute: min(1440, item.start + max(1, item.length)),
                color: style.badgeColor,
                onColor: style.onBadgeColor(colorScheme: colorScheme),
                symbol: item.symbol,
                state: state(start: item.start, length: max(1, item.length)),
                isFixed: true
            )
        }
    }

    /// A sample event, while Calendar is on but has nothing for today.
    private var event: [DayDialPill] {
        guard showsCalendarEvent, showsSamples, !real.contains(where: \.isEvent) else { return [] }
        let start = min(1440 - 90, nowMinute / 5 * 5 + 140)
        let style = TaskColorStyle(token: TaskCategory.productivity.colorToken)
        return [DayDialPill(
            id: "event", startMinute: start, endMinute: start + 90,
            color: style.badgeColor, onColor: style.onBadgeColor(colorScheme: colorScheme),
            symbol: "calendar",
            state: state(start: start, length: 90),
            isFixed: true
        )]
    }

    var body: some View {
        let shown = showsSamples ? samples : []
        let byStart = shown.sorted { start(of: $0) < start(of: $1) }
        let running = byStart.first { sample in
            shownMinute > Double(start(of: sample)) && shownMinute < Double(start(of: sample) + sample.length)
        }
        let next = byStart.first { Double(start(of: $0)) >= shownMinute }
        // Once the samples have gone, the middle speaks of what is really on today.
        let realByStart = showsSamples ? [] : real.sorted { $0.start < $1.start }
        let realRunning = realByStart.first { Double($0.start) < shownMinute && shownMinute < Double($0.start + $0.length) }
        let realNext = realByStart.first { Double($0.start) >= shownMinute }

        DayDial(
            pills: bookendPills + taskPills + realPills + event,
            wakeMinute: wakeMinute,
            sleepMinute: sleepMinute,
            diameter: 320,
            onMove: { id, startMinute in movedStarts[id] = startMinute }
        ) { move in
            let moving = move.flatMap { move in shown.first { $0.id == move.id } }

            VStack(spacing: 2) {
                Text(moving != nil ? "Move to"
                     : running != nil || realRunning != nil ? "Now"
                     : next != nil || realNext != nil ? "Next"
                     : "Nothing planned")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .contentTransition(.opacity)

                if let title = (moving ?? running ?? next)?.title ?? (realRunning ?? realNext)?.title {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                }

                Group {
                    if let move, let moving {
                        Text(DayKeyFormatter.formatTimeRange(startMinute: move.startMinute, durationMinutes: moving.length))
                    } else if let running {
                        Text("until \(DayKeyFormatter.formatTime(minuteOfDay: (start(of: running) + running.length) % 1440))")
                    } else if let next {
                        Text("at \(DayKeyFormatter.formatTime(minuteOfDay: start(of: next) % 1440))")
                    } else if let realRunning {
                        Text("until \(DayKeyFormatter.formatTime(minuteOfDay: (realRunning.start + realRunning.length) % 1440))")
                    } else if let realNext {
                        Text("at \(DayKeyFormatter.formatTime(minuteOfDay: realNext.start))")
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
        .animation(reduceMotion ? nil : .smooth, value: real)
        .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: showsSamples)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityWords(running: running, next: next))
    }

    private func accessibilityWords(running: Sample?, next: Sample?) -> String {
        let awake = "Awake from \(DayKeyFormatter.formatTime(minuteOfDay: wakeMinute)) to \(DayKeyFormatter.formatTime(minuteOfDay: sleepMinute % 1440))."
        guard showsSamples else {
            let titles = real.sorted { $0.start < $1.start }.map(\.title)
            return "Your day on a 24-hour circle. \(awake) " + (titles.isEmpty ? "Nothing planned yet." : "On it: \(titles.joined(separator: ", ")).")
        }
        var words = "A sample day on a 24-hour circle. \(awake)"
        if let running { words += " \(running.title) is under way now." }
        if let next { words += " \(next.title) is next." }
        if showsCalendarEvent { words += " A calendar event is later on." }
        return words
    }
}
