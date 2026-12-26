import SwiftUI

struct WeekHeaderStripView: View {
    @Binding var selectedDate: Date
    let allTasks: [PlannerTask]
    let dragCoordinator: SpatialDragCoordinator
    @Binding var copiedDaySourceKey: String?
    /// The strip was swiped to a week without the day on screen.
    @Binding var isAway: Bool
    /// Counts up to ask the strip back to the day on screen.
    let returnToDay: Int
    let onOpenCatchUp: () -> Void
    let onPasteDay: (Date, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var weekNamespace

    /// Weeks from this week of the page on screen (nil only mid-scroll between pages).
    @State private var weekOffset: Int? = 0
    private var preferences: AppPreferences { .shared }
    private var calendar: Calendar { .current }

    var body: some View {
        // A lazy pager: only the weeks on and beside the screen are built. A paging TabView built
        // all 105 weeks, each filtering every task for its days, on every change of the day.
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(-52...52, id: \.self) { offset in
                    weekRow(forOffset: offset)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $weekOffset)
        .scrollIndicators(.hidden)
        .frame(height: 70)
        .padding(.bottom, 4)
        .background(PlannerTheme.paperCanvas)
        // The strip is rebuilt when coming back from the week or month view; start it on the
        // selected day's week, not this week.
        .onAppear {
            syncWeekOffset(to: selectedDate)
            dragCoordinator.isDayStripShowing = true
        }
        .onDisappear {
            dragCoordinator.isDayStripShowing = false
            isAway = false
        }
        .onChange(of: selectedDate) { _, newDate in syncWeekOffset(to: newDate) }
        .onChange(of: returnToDay) { syncWeekOffset(to: selectedDate) }
        .onChange(of: weekOffset) { _, offset in
            guard let offset else { return }
            isAway = offset != weekOffset(for: selectedDate)
        }
    }

    /// The strip follows the day. Into the next or the previous week it slides, as the day page
    /// does; further, it is there at once.
    private func syncWeekOffset(to date: Date) {
        let offset = weekOffset(for: date)
        guard offset != weekOffset else { return }
        if let current = weekOffset, abs(current - offset) == 1 {
            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) { weekOffset = offset }
        } else {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { weekOffset = offset }
        }
    }

    /// How many weeks the week holding `date` is from this week.
    func weekOffset(for date: Date) -> Int {
        let todayWeek = weekStart(for: Date())
        let targetWeek = weekStart(for: date)
        return calendar.dateComponents([.weekOfYear], from: todayWeek, to: targetWeek).weekOfYear ?? 0
    }

    private func weekRow(forOffset offset: Int) -> some View {
        let baseWeekStart = calendar.date(byAdding: .weekOfYear, value: offset, to: weekStart(for: Date())) ?? Date()
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: baseWeekStart) }
        let rings = TimelineLayoutEngine.ringSegments(for: days, tasks: allTasks, calendar: calendar)
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        return HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let dayKey = DayKeyFormatter.string(from: day, calendar: calendar)
                let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
                let isToday = calendar.isDateInToday(day)
                let isHoveredForDrop = dragCoordinator.hoveredDayKey == dayKey
                let ring = rings[dayKey] ?? []

                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
                        selectedDate = day
                    }
                } label: {
                    VStack(spacing: 5) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption2.weight(.medium))
                            // The weekend's names in its colour, as in the week view.
                            .foregroundStyle(isToday ? accent.readable() : Calendar.current.isDateInWeekend(day) ? PlannerTheme.weekendTint : PlannerTheme.inkSecondary)

                        // The date inside a small dial of its day. The day on screen has a
                        // filled disc; today's number is bold and in the app's color.
                        Text(day.formatted(.dateTime.day()))
                            .font(.footnote.weight(isSelected || isToday ? .bold : .semibold).monospacedDigit())
                            .foregroundStyle(
                                isSelected
                                    ? PlannerTheme.paperCanvas
                                    : (isToday ? accent.readable() : PlannerTheme.inkPrimary)
                            )
                            .frame(width: 40, height: 40)
                            .background {
                                if isSelected {
                                    Circle()
                                        .fill(PlannerTheme.inkPrimary)
                                        .padding(6)
                                        .matchedGeometryEffect(id: "selectedDayCircle", in: weekNamespace)
                                } else if isHoveredForDrop {
                                    Circle()
                                        .fill(accent.opacity(0.25))
                                        .padding(6)
                                }
                            }
                            .background { DayRing(segments: ring) }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    // Seven days share the width, so the strip's text stops growing; a long press
                    // at accessibility sizes shows the day enlarged.
                    .railTextSize()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .accessibilityValue(ring.isEmpty ? "Nothing planned" : (ring.count == 1 ? "1 task" : "\(ring.count) tasks"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityShowsLargeContentViewer {
                    Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                }
                .background {
                    Color.clear.onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { newFrame in
                        dragCoordinator.dayChipFrames[dayKey] = newFrame
                    }
                }
                .contextMenu {
                    Button {
                        onOpenCatchUp()
                    } label: {
                        Label("Catch Up on Past Tasks", systemImage: "arrow.uturn.forward.circle")
                    }

                    Button {
                        copiedDaySourceKey = dayKey
                        AudioHapticEngine.shared.playSelectionTick()
                    } label: {
                        Label("Copy Tasks From Day", systemImage: "doc.on.doc")
                    }

                    if copiedDaySourceKey != nil {
                        Button {
                            onPasteDay(day, false)
                        } label: {
                            Label("Paste Regular Tasks Here", systemImage: "doc.on.clipboard")
                        }
                        Button {
                            onPasteDay(day, true)
                        } label: {
                            Label("Paste All (Include Recurring)", systemImage: "doc.on.clipboard.fill")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private func weekStart(for date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

}
