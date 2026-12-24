import SwiftUI

/// "Pick another time": the day's dial with the task on it, to hold and glide round to any time.
/// The suggested times are outlined on it and listed beneath, and the pickers under them reach a
/// day past the week, or a time without gliding.
struct PlanDialPage: View {
    let plan: TaskPlan
    let onPlan: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    private var calendar: Calendar { .current }

    var body: some View {
        let times = plan.timesOnDay

        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    week
                    dial(times)
                    if !times.isEmpty { buttons(times) }
                    Text("Hold \(plan.task.title) and drag it around the dial to set your own time.")
                        .font(.footnote)
                        .foregroundStyle(PlannerTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .accessibilityHidden(true)
                    DatePicker("Day and time", selection: exact, in: calendar.startOfDay(for: .now)...)
                        .font(.subheadline)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: PlannerTheme.cardCornerRadius))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            }
            PlanConfirmBar(plan: plan, action: onPlan)
        }
        .background(PlannerTheme.paperCanvas)
        .navigationTitle("Pick a Time")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: plan.day, initial: true) { plan.didShow(plan.timesOnDay) }
    }

    /// Any day from today, and any time.
    private var exact: Binding<Date> {
        Binding {
            calendar.date(bySettingHour: plan.minute / 60, minute: plan.minute % 60, second: 0, of: plan.day) ?? plan.day
        } set: { new in
            if calendar.isDate(new, inSameDayAs: plan.day) {
                plan.choose(minute: DayKeyFormatter.minuteOfDay(from: new))
            } else {
                plan.choose(day: new)
            }
        }
    }

    // MARK: The week

    private var week: some View {
        let days = plan.week
        let rings = TimelineLayoutEngine.ringSegments(for: days, tasks: plan.tasks, calendar: calendar)
        return HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let isChosen = calendar.isDate(day, inSameDayAs: plan.day)
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) { plan.choose(day: day) }
                } label: {
                    VStack(spacing: 5) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(calendar.isDateInToday(day) ? Color.plannerAppTint : PlannerTheme.inkSecondary)
                        Text(day.formatted(.dateTime.day()))
                            .font(.footnote.weight(isChosen ? .bold : .semibold).monospacedDigit())
                            .foregroundStyle(isChosen ? PlannerTheme.paperCanvas : PlannerTheme.inkPrimary)
                            .frame(width: 40, height: 40)
                            .background {
                                if isChosen { Circle().fill(PlannerTheme.inkPrimary).padding(6) }
                            }
                            .background { DayRing(segments: rings[DayKeyFormatter.string(from: day, calendar: calendar)] ?? []) }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                    .railTextSize()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    // MARK: The dial

    private func dial(_ times: [TaskTiming.Option]) -> some View {
        let isToday = calendar.isDateInToday(plan.day)
        let style = TaskColorStyle(token: plan.task.colorToken)
        let blocks = TimelineLayoutEngine.dayBlocks(from: plan.tasks, on: plan.day, calendar: calendar)
            .filter { $0.taskID != plan.task.id }
        let window = SpatialDragCoordinator.dayWindow(
            in: TimelineLayoutEngine.buildSlots(blocks: blocks, includeGaps: false),
            draggedTaskID: nil,
            fallbackWake: AppPreferences.shared.wakeMinuteOfDay,
            fallbackSleep: AppPreferences.shared.sleepMinuteOfDay
        )
        let id = plan.task.id.uuidString
        // The rest of the day is gray and stays where it is; this task is in its colour.
        let pills = blocks.map { block in
            DayDialPill(
                id: block.taskID.uuidString,
                startMinute: block.startMinute,
                endMinute: min(1440, block.startMinute + max(1, block.durationMinutes)),
                color: TaskColorStyle(token: block.colorToken).badgeColor,
                symbol: block.iconName,
                state: .upcoming,
                isFixed: true
            )
        } + [
            DayDialPill(
                id: id,
                startMinute: plan.minute,
                endMinute: min(1440, plan.minute + plan.answer.length),
                color: style.badgeColor,
                onColor: style.onBadgeColor(colorScheme: colorScheme),
                symbol: plan.task.iconName,
                state: .passed
            )
        ]
        let ghosts = times.filter { !plan.isChosen($0) }
            .map { DayDialArrival(startMinute: $0.time.start, length: plan.answer.length, color: style.badgeColor) }
        let note = plan.note(at: plan.minute)

        return DayDial(
            pills: pills,
            wakeMinute: window.wake,
            sleepMinute: window.sleep,
            diameter: min(320, max(200, width - 40)),
            onMove: { moved, minute in
                if moved == id { plan.choose(minute: minute) }
            },
            ghosts: ghosts,
            snapMinutes: 15,
            now: isToday ? Double(DayKeyFormatter.minuteOfDay(from: .now)) : nil
        ) { move in
            let minute = move?.startMinute ?? plan.minute
            let note = plan.note(at: minute)
            VStack(spacing: 3) {
                Text(DayKeyFormatter.formatTime(minuteOfDay: minute))
                    .font(.system(.title, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(PlannerTheme.inkPrimary)
                    .lineLimit(1)
                Text(note.text)
                    .font(.footnote)
                    .foregroundStyle(PlannerTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
            .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Start time")
        .accessibilityValue("\(plan.dayName), \(plan.time). \(note.text)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: plan.choose(minute: plan.minute + 15)
            case .decrement: plan.choose(minute: plan.minute - 15)
            @unknown default: break
            }
        }
    }

    private func buttons(_ times: [TaskTiming.Option]) -> some View {
        HStack(spacing: 8) {
            ForEach(times, id: \.time.id) { option in
                let isChosen = plan.isChosen(option)
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    PlannerMotion.run(PlannerMotion.settle, reduceMotion: reduceMotion) { plan.choose(option) }
                } label: {
                    Text(DayKeyFormatter.formatTime(minuteOfDay: option.time.start))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(isChosen ? PlannerTheme.paperCanvas : PlannerTheme.inkPrimary)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(isChosen ? PlannerTheme.inkPrimary : PlannerTheme.elevatedSurface)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }
}
