import SwiftUI

struct WeeklyPerspectiveView: View {
    let anchorDate: Date
    let allTasks: [PlannerTask]
    let onSelectDay: (Date) -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var calendar: Calendar { .current }

    private let pointsPerMinute: CGFloat = 0.52
    private let leadingRailWidth: CGFloat = 30

    var body: some View {
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: anchorDate)?.start ?? calendar.startOfDay(for: anchorDate)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }

        VStack(spacing: 0) {
            dayHeaderStrip(days: days)
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 8)

            Divider()
                .overlay(StructTheme.spineLine.opacity(0.6))

            ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        hourGridLines

                        HStack(alignment: .top, spacing: 4) {
                            Spacer()
                                .frame(width: leadingRailWidth)

                            ForEach(days, id: \.self) { day in
                                dayColumn(for: day)
                            }
                        }
                        .padding(.horizontal, 12)

                        // Scroll anchor at 07:00
                        Color.clear
                            .frame(height: 1)
                            .id("week-morning-anchor")
                            .offset(y: 7 * 60 * pointsPerMinute)
                    }
                    .frame(height: 24 * 60 * pointsPerMinute + 110)
                    .padding(.top, 8)
                }
                .onAppear {
                    scrollProxy.scrollTo("week-morning-anchor", anchor: .top)
                }
            }
        }
    }

    private func dayHeaderStrip(days: [Date]) -> some View {
        HStack(spacing: 4) {
            Spacer()
                .frame(width: leadingRailWidth)

            ForEach(days, id: \.self) { day in
                let isToday = calendar.isDateInToday(day)
                let isSelected = calendar.isDate(day, inSameDayAs: anchorDate)
                let blocksCount = TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
                    .filter { !$0.isBookendAnchor }
                    .count

                Button {
                    onSelectDay(day)
                } label: {
                    VStack(spacing: 3) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)))
                            .structText(.caption2, weight: .semibold)
                            .foregroundStyle(isToday ? StructTheme.liveIndicator : StructTheme.inkSecondary)

                        Text(day.formatted(.dateTime.day()))
                            .structText(.subheadline, weight: .bold, monospacedDigits: true)
                            .foregroundStyle(isToday ? .white : (isSelected ? StructTheme.inkPrimary : StructTheme.inkSecondary))
                            .frame(width: 28, height: 28)
                            .background {
                                if isToday {
                                    Circle().fill(StructTheme.liveIndicator)
                                } else if isSelected {
                                    Circle().fill(StructTheme.secondarySurface)
                                }
                            }

                        Text(blocksCount > 0 ? "\(blocksCount)" : "·")
                            .structText(.caption2, weight: .medium, monospacedDigits: true)
                            .foregroundStyle(blocksCount > 0 ? StructTheme.inkTertiary : StructTheme.inkTertiary.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide).month().day())), \(blocksCount) tasks")
                .accessibilityHint("Tap to open daily timeline")
            }
        }
    }

    private var hourGridLines: some View {
        let totalHeight = 24 * 60 * pointsPerMinute
        return ZStack(alignment: .topLeading) {
            ForEach(Array(stride(from: 0, through: 23, by: 3)), id: \.self) { hour in
                let y = CGFloat(hour) * 60 * pointsPerMinute
                HStack(spacing: 6) {
                    Text(shortHourLabel(hour))
                        .structText(.caption2, weight: .medium, monospacedDigits: true)
                        .foregroundStyle(StructTheme.inkTertiary)
                        .frame(width: leadingRailWidth, alignment: .trailing)

                    Rectangle()
                        .fill(StructTheme.spineLine.opacity(0.45))
                        .frame(height: 0.75)
                }
                .offset(y: y)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: totalHeight, alignment: .top)
        .allowsHitTesting(false)
    }

    private func dayColumn(for day: Date) -> some View {
        let isToday = calendar.isDateInToday(day)
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)
            .filter { !$0.isBookendAnchor }
        let totalHeight = 24 * 60 * pointsPerMinute

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isToday ? StructTheme.liveIndicator.opacity(0.05) : StructTheme.elevatedSurface.opacity(0.55))

            ForEach(blocks) { block in
                let style = TaskColorStyle(token: block.colorToken)
                let y = CGFloat(block.startMinute) * pointsPerMinute
                let height = max(22, CGFloat(block.durationMinutes) * pointsPerMinute)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Image(systemName: block.iconName)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(style.badgeColor)
                        if height >= 26 {
                            Text(block.title)
                                .font(.system(size: 9, weight: .semibold, design: .rounded))
                                .foregroundStyle(StructTheme.inkPrimary)
                                .lineLimit(height >= 44 ? 2 : 1)
                                .strikethrough(block.isCompleted, color: StructTheme.inkSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
                .background(
                    style.cardBackground(colorScheme: colorScheme, isCompleted: block.isCompleted),
                    in: .rect(cornerRadius: 7, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(style.badgeColor.opacity(0.35), lineWidth: 0.75)
                )
                .opacity(block.isCompleted ? 0.6 : 1.0)
                .offset(y: y)
            }

            if isToday {
                let nowMinute = DayKeyFormatter.minuteOfDay(from: Date(), calendar: calendar)
                HStack(spacing: 0) {
                    Circle()
                        .fill(StructTheme.liveIndicator)
                        .frame(width: 5, height: 5)
                    Rectangle()
                        .fill(StructTheme.liveIndicator.opacity(0.85))
                        .frame(height: 1.5)
                }
                .offset(y: CGFloat(nowMinute) * pointsPerMinute - 2.5)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: totalHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectDay(day)
        }
    }

    private func shortHourLabel(_ hour: Int) -> String {
        if hour == 0 { return "12a" }
        if hour < 12 { return "\(hour)a" }
        if hour == 12 { return "12p" }
        return "\(hour - 12)p"
    }
}
