import SwiftUI

struct WeekHeaderStripView: View {
    @Binding var selectedDate: Date
    let allTasks: [PlannerTask]
    let dragCoordinator: SpatialDragCoordinator
    @Binding var copiedDaySourceKey: String?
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
        .frame(height: 68)
        .padding(.bottom, 4)
        .background(SlotwiseTheme.paperCanvas)
        // The strip is rebuilt when coming back from the week or month view; start it on the
        // selected day's week, not this week.
        .onAppear { syncWeekOffset(to: selectedDate) }
        .onChange(of: selectedDate) { _, newDate in syncWeekOffset(to: newDate) }
    }

    private func syncWeekOffset(to date: Date) {
        let offset = weekOffset(for: date)
        if offset != weekOffset { weekOffset = offset }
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
        let dotTokens = TimelineLayoutEngine.dotColorTokens(for: days, tasks: allTasks, calendar: calendar)
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        return HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let dayKey = DayKeyFormatter.string(from: day, calendar: calendar)
                let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
                let isToday = calendar.isDateInToday(day)
                let isHoveredForDrop = dragCoordinator.hoveredDayKey == dayKey
                let dotColors = (dotTokens[dayKey] ?? []).map { TaskColorStyle(token: $0).badgeColor }

                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    SlotwiseMotion.run(SlotwiseMotion.snappy, reduceMotion: reduceMotion) {
                        selectedDate = day
                    }
                } label: {
                    VStack(spacing: 4) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(isToday ? accent.readable() : SlotwiseTheme.inkSecondary)

                        Text(day.formatted(.dateTime.day()))
                            .font(.subheadline.weight(isSelected || isToday ? .bold : .semibold).monospacedDigit())
                            .foregroundStyle(
                                isSelected
                                    ? SlotwiseTheme.paperCanvas
                                    : (isToday ? accent.readable() : SlotwiseTheme.inkPrimary)
                            )
                            .frame(width: 28, height: 28)
                            .background {
                                if isSelected {
                                    Circle()
                                        .fill(SlotwiseTheme.inkPrimary)
                                        .matchedGeometryEffect(id: "selectedDayCircle", in: weekNamespace)
                                } else if isHoveredForDrop {
                                    Circle()
                                        .fill(accent.opacity(0.25))
                                        .overlay(Circle().strokeBorder(accent, lineWidth: 1.5))
                                }
                            }

                        HStack(spacing: -2) {
                            if dotColors.isEmpty {
                                Circle().fill(Color.clear).frame(width: 8, height: 8)
                            } else {
                                ForEach(Array(dotColors.prefix(3).enumerated()), id: \.offset) { _, color in
                                    Circle()
                                        .fill(color.opacity(0.85))
                                        .frame(width: 8, height: 8)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(SlotwiseTheme.paperCanvas, lineWidth: 1)
                                        )
                                }
                            }
                        }
                        .frame(height: 9)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    // Seven days share the width, so the strip's text stops growing; a long press
                    // at accessibility sizes shows the day enlarged.
                    .railTextSize()
                }
                .buttonStyle(.plain)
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
                // A week paged away is no drop target; don't leave its frames for the drag to search.
                .onDisappear { dragCoordinator.dayChipFrames[dayKey] = nil }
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
