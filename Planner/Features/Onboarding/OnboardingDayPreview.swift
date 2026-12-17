import SwiftUI

/// A sample day, drawn the way the day's timeline draws it: Wake Up, two tasks, free time and
/// Bedtime on one spine. `elapsed` runs the day from the morning (0) to where it rests (1). As it
/// runs, the spine takes the app color behind the present, a pill fills from the top while its task
/// is under way, and a task that is over gets its tick: the three states the timeline uses, in one
/// picture. Its height never changes, so nothing below it moves when it answers a choice.
struct OnboardingDayPreview: View, Animatable {
    var elapsed: Double
    var wakeMinute: Int
    var sleepMinute: Int
    var accent: Color
    /// A calendar event takes the day's free time once the calendar is switched on.
    var showsCalendarEvent = false
    /// A bell sits beside each task still to come once alerts are switched on.
    var showsAlerts = false

    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rowSpacing: CGFloat = 10
    private static let railWidth: CGFloat = 46
    private static let railGap: CGFloat = 8
    private static let spineColumn: CGFloat = 44

    private struct Row: Identifiable {
        enum Kind { case marker, task, free }
        let id: String
        let kind: Kind
        let title: String
        let icon: String
        let token: String
        let startMinute: Int
        let durationMinutes: Int
        let height: CGFloat
        var top: CGFloat = 0

        var bottom: CGFloat { top + height }
        var center: CGFloat { top + height / 2 }
    }

    /// The day's rows, top to bottom, with where each one starts.
    private var rows: [Row] {
        var list = [
            Row(id: "wake", kind: .marker, title: "Wake Up", icon: "sun.max.fill",
                token: TaskPaletteColor.butter.rawValue, startMinute: wakeMinute, durationMinutes: 0, height: 34),
            Row(id: "walk", kind: .task, title: "Morning walk", icon: "figure.walk",
                token: TaskPaletteColor.sage.rawValue, startMinute: wakeMinute + 30, durationMinutes: 45, height: 58),
            Row(id: "work", kind: .task, title: "Deep work", icon: "laptopcomputer",
                token: TaskPaletteColor.sky.rawValue, startMinute: wakeMinute + 120, durationMinutes: 120, height: 80)
        ]
        // One slot, the same height either way: free time, or the calendar event that takes it.
        if showsCalendarEvent {
            list.append(
                Row(id: "event", kind: .task, title: "Team lunch", icon: "calendar",
                    token: TaskPaletteColor.peach.rawValue, startMinute: wakeMinute + 300, durationMinutes: 45, height: 46)
            )
        } else {
            list.append(
                Row(id: "free", kind: .free, title: "", icon: "", token: "",
                    startMinute: wakeMinute + 240, durationMinutes: max(0, sleepMinute - (wakeMinute + 240)), height: 46)
            )
        }
        list.append(
            Row(id: "bed", kind: .marker, title: "Bedtime", icon: "moon.stars.fill",
                token: TaskPaletteColor.lavender.rawValue, startMinute: sleepMinute, durationMinutes: 0, height: 34)
        )
        var y: CGFloat = 0
        for index in list.indices {
            list[index].top = y
            y += list[index].height + Self.rowSpacing
        }
        return list
    }

    var body: some View {
        let rows = rows
        let startY = rows[0].center
        let endY = rows[rows.count - 1].center
        // The day comes to rest part of the way through the second task.
        let restY = rows[2].top + rows[2].height * 0.45
        let nowY = startY + (restY - startY) * max(0, min(1, elapsed))

        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            ForEach(rows) { row in
                switch row.kind {
                case .marker:
                    markerRow(row)
                case .task:
                    taskRow(
                        row,
                        fill: max(0, min(1, (nowY - row.top) / row.height)),
                        isDone: nowY >= row.bottom + Self.rowSpacing / 2
                    )
                    .transition(.scale(scale: 0.9, anchor: .leading).combined(with: .opacity))
                case .free:
                    freeRow(row)
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topLeading) {
            spine(from: startY, to: endY, now: nowY)
        }
        .animation(reduceMotion ? nil : PlannerMotion.snappy, value: showsCalendarEvent)
        .animation(reduceMotion ? nil : PlannerMotion.snappy, value: showsAlerts)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "A sample day. Wake Up at \(DayKeyFormatter.formatTime(minuteOfDay: wakeMinute)), a morning walk, deep work, \(showsCalendarEvent ? "a calendar event" : "free time"), and Bedtime at \(DayKeyFormatter.formatTime(minuteOfDay: sleepMinute % 1440))."
        )
    }

    /// Gray for the day still ahead, the app color for the part behind us, a dot where we are.
    private func spine(from startY: CGFloat, to endY: CGFloat, now nowY: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Capsule()
                .fill(PlannerTheme.spineLine)
                .frame(width: 2, height: max(0, endY - startY))
            Capsule()
                .fill(accent)
                .frame(width: 2, height: max(0, min(endY, nowY) - startY))
            Circle()
                .fill(accent)
                .frame(width: 9, height: 9)
                .offset(y: nowY - startY - 4.5)
        }
        .frame(width: Self.spineColumn)
        .offset(x: Self.railWidth + Self.railGap, y: startY)
    }

    private func timeLabel(_ minute: Int) -> some View {
        Text(DayKeyFormatter.formatTime(minuteOfDay: minute % 1440))
            .plannerText(.caption2, weight: .medium, monospacedDigits: true)
            .foregroundStyle(PlannerTheme.inkTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : PlannerMotion.snappy, value: minute)
            .frame(width: Self.railWidth, alignment: .trailing)
            .padding(.trailing, Self.railGap)
    }

    /// Wake Up or Bedtime, as the timeline draws them: a small ringed glyph and one quiet line.
    private func markerRow(_ row: Row) -> some View {
        let style = TaskColorStyle(token: row.token)
        return HStack(spacing: 0) {
            timeLabel(row.startMinute)

            Image(systemName: row.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(style.badgeColor.readable())
                // The glyph answers when its time is changed.
                .symbolEffect(.bounce, options: .nonRepeating, value: row.startMinute)
                .frame(width: 28, height: 28)
                .background(style.badgeColor.opacity(0.18), in: .circle)
                .background(PlannerTheme.paperCanvas, in: .circle)
                .overlay(Circle().strokeBorder(style.badgeColor.opacity(0.4), lineWidth: 1))
                .frame(width: Self.spineColumn)

            Text(row.title)
                .plannerText(.subheadline, weight: .semibold)
                .foregroundStyle(PlannerTheme.inkSecondary)
                .lineLimit(1)
                .padding(.leading, 16)

            Spacer(minLength: 0)
        }
        .frame(height: row.height)
    }

    /// The open part of the day: just the spine, and how long it is.
    private func freeRow(_ row: Row) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: Self.railWidth + Self.railGap + Self.spineColumn)

            Text("\(DayKeyFormatter.formatDuration(minutes: row.durationMinutes)) free")
                .plannerText(.caption, weight: .medium, monospacedDigits: true)
                .foregroundStyle(PlannerTheme.inkTertiary)
                .lineLimit(1)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : PlannerMotion.snappy, value: row.durationMinutes)
                .padding(.leading, 16)

            Spacer(minLength: 0)
        }
        .frame(height: row.height)
    }

    private func taskRow(_ row: Row, fill: Double, isDone: Bool) -> some View {
        let style = TaskColorStyle(token: row.token)
        return HStack(alignment: .top, spacing: 0) {
            timeLabel(row.startMinute)
                .padding(.top, row.height < 56 ? (row.height - 14) / 2 : 8)

            pill(row, style: style, fill: fill, isDone: isDone)
                .frame(width: Self.spineColumn)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(DayKeyFormatter.formatTimeRange(startMinute: row.startMinute, durationMinutes: row.durationMinutes))
                        .plannerText(.caption, weight: .medium, monospacedDigits: true)
                        .foregroundStyle(PlannerTheme.inkSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    if showsAlerts && !isDone {
                        Image(systemName: "bell.fill")
                            .font(.caption2)
                            .foregroundStyle(accent.readable())
                            .transition(.scale.combined(with: .opacity))
                    }
                }

                Text(row.title)
                    .plannerText(.subheadline, weight: .semibold)
                    .foregroundStyle(isDone ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                    .strikethrough(isDone, color: PlannerTheme.inkSecondary)
                    .lineLimit(1)
            }
            .padding(.leading, 16)
            .frame(height: row.height)

            Spacer(minLength: 8)

            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 24))
                .foregroundStyle(style.badgeColor.opacity(isDone ? 1 : 0.75))
                .contentTransition(.symbolEffect(.replace))
                .frame(height: row.height)
                .padding(.trailing, 4)
        }
        .frame(height: row.height)
    }

    /// The timeline's pill: gray while the task waits, its color pouring in from the top as it
    /// runs, the full color once it is over.
    private func pill(_ row: Row, style: TaskColorStyle, fill: Double, isDone: Bool) -> some View {
        let filled = style.badgeColor.opacity(isDone ? 0.55 : 0.92)
        let waiting = PlannerTheme.pillWaiting
        let feather = min(0.18, 14 / row.height)
        let color: AnyShapeStyle = fill <= 0.001
            ? AnyShapeStyle(waiting)
            : fill >= 0.999
                ? AnyShapeStyle(filled)
                : AnyShapeStyle(
                    LinearGradient(
                        stops: [
                            .init(color: filled, location: 0),
                            .init(color: filled, location: max(0, fill - feather)),
                            .init(color: waiting, location: min(1, fill + feather)),
                            .init(color: waiting, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

        return Capsule()
            .fill(color)
            .background(PlannerTheme.paperCanvas, in: .capsule)
            .overlay {
                Image(systemName: row.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(fill < 0.5 ? PlannerTheme.inkPrimary : style.onBadgeColor(colorScheme: colorScheme))
            }
            .frame(width: 40, height: row.height)
    }
}
