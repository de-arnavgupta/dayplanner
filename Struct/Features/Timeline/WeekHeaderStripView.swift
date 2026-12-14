import SwiftUI

struct WeekHeaderStripView: View {
    @Binding var selectedDate: Date
    let allTasks: [PlannerTask]
    let dragCoordinator: SpatialDragCoordinator
    @Binding var copiedDaySourceKey: String?
    let onOpenReplan: () -> Void
    let onPasteDay: (Date, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var weekNamespace

    @State private var weekOffset: Int = 0
    private var preferences: AppPreferences { .shared }
    private var calendar: Calendar { .current }

    var body: some View {
        TabView(selection: $weekOffset) {
            ForEach(-52...52, id: \.self) { offset in
                weekRow(forOffset: offset)
                    .tag(offset)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: 64)
        .padding(.vertical, 4)
        .background(StructTheme.paperCanvas)
        .onChange(of: selectedDate) { _, newDate in
            let todayWeek = weekStart(for: Date())
            let targetWeek = weekStart(for: newDate)
            let diff = calendar.dateComponents([.weekOfYear], from: todayWeek, to: targetWeek).weekOfYear ?? 0
            if diff != weekOffset {
                weekOffset = diff
            }
        }
    }

    private func weekRow(forOffset offset: Int) -> some View {
        let baseWeekStart = calendar.date(byAdding: .weekOfYear, value: offset, to: weekStart(for: Date())) ?? Date()
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: baseWeekStart) }
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        return HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let dayKey = DayKeyFormatter.string(from: day, calendar: calendar)
                let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
                let isToday = calendar.isDateInToday(day)
                let isHoveredForDrop = dragCoordinator.hoveredDayKey == dayKey
                let dotColors = dayDotColors(for: day)

                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    StructMotion.run(StructMotion.snappy, reduceMotion: reduceMotion) {
                        selectedDate = day
                    }
                } label: {
                    VStack(spacing: 4) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isSelected ? .white.opacity(0.92) : (isToday ? accent : .secondary))

                        Text(day.formatted(.dateTime.day()))
                            .font(.subheadline.weight(isSelected || isToday ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(isSelected ? .white : (isToday ? accent : .primary))

                        HStack(spacing: 2.5) {
                            if dotColors.isEmpty {
                                Circle().fill(Color.clear).frame(width: 4, height: 4)
                            } else {
                                ForEach(Array(dotColors.prefix(3).enumerated()), id: \.offset) { _, color in
                                    Circle()
                                        .fill(isSelected ? Color.white.opacity(0.85) : color)
                                        .frame(width: 4, height: 4)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(accent)
                                .matchedGeometryEffect(id: "selectedDayPill", in: weekNamespace)
                        } else if isHoveredForDrop {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(accent.opacity(0.22))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(accent, lineWidth: 1.5)
                                )
                        }
                    }
                }
                .buttonStyle(.plain)
                .background {
                    Color.clear.onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named("plannerRoot"))
                    } action: { newFrame in
                        dragCoordinator.dayChipFrames[dayKey] = newFrame
                    }
                }
                .contextMenu {
                    Button {
                        onOpenReplan()
                    } label: {
                        Label("Replan Past Tasks", systemImage: "arrow.uturn.forward.circle")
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

    private func dayDotColors(for date: Date) -> [Color] {
        let matches = allTasks.filter { !$0.isBookendAnchor && $0.occurs(on: date, calendar: calendar) }
        var seen: [String] = []
        for task in matches where !seen.contains(task.colorToken) {
            seen.append(task.colorToken)
        }
        return seen.map { TaskColorStyle(token: $0).badgeColor }
    }
}
