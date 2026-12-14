import SwiftUI

struct WeeklyPerspectiveView: View {
    let anchorDate: Date
    let allTasks: [PlannerTask]
    let onSelectDay: (Date) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var previewedBlock: (day: Date, block: TimelineRenderBlock)?
    private var calendar: Calendar { .current }
    private var preferences: AppPreferences { .shared }

    private let minHour = 6
    private let maxHour = 22
    private let pointsPerMinute: CGFloat = 0.56
    private let leadingRailWidth: CGFloat = 34

    var body: some View {
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: anchorDate)?.start ?? calendar.startOfDay(for: anchorDate)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        VStack(spacing: 0) {
            dayHeaderStrip(days: days, accent: accent)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 8)

            ScrollView(.vertical, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    hourRail

                    HStack(alignment: .top, spacing: 0) {
                        Spacer().frame(width: leadingRailWidth)

                        ForEach(days, id: \.self) { day in
                            daySpineColumn(for: day, accent: accent)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.top, 6)
                .padding(.bottom, 120)
            }

            if let selectedPreview = activePreview(for: days) {
                bottomPreviewCard(day: selectedPreview.day, block: selectedPreview.block)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
    }

    private func dayHeaderStrip(days: [Date], accent: Color) -> some View {
        HStack(spacing: 0) {
            Spacer().frame(width: leadingRailWidth)

            ForEach(days, id: \.self) { day in
                let isToday = calendar.isDateInToday(day)
                let isSelected = calendar.isDate(day, inSameDayAs: anchorDate)

                Button {
                    onSelectDay(day)
                } label: {
                    VStack(spacing: 4) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(isToday ? accent : StructTheme.inkSecondary)

                        Text(day.formatted(.dateTime.day()))
                            .font(.subheadline.weight(isSelected || isToday ? .bold : .semibold).monospacedDigit())
                            .foregroundStyle(
                                isSelected
                                    ? (colorScheme == .dark ? Color.black : Color.white)
                                    : (isToday ? accent : StructTheme.inkPrimary)
                            )
                            .frame(width: 28, height: 28)
                            .background {
                                if isSelected {
                                    Circle().fill(colorScheme == .dark ? Color.white : StructTheme.inkPrimary)
                                }
                            }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var hourRail: some View {
        let totalMinutes = (maxHour - minHour) * 60
        return ZStack(alignment: .topLeading) {
            ForEach(minHour...maxHour, id: \.self) { hour in
                let y = CGFloat((hour - minHour) * 60) * pointsPerMinute
                Text(String(format: "%02d⁰⁰", hour))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(StructTheme.inkTertiary)
                    .frame(width: leadingRailWidth, alignment: .trailing)
                    .offset(y: y - 5)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: CGFloat(totalMinutes) * pointsPerMinute, alignment: .top)
        .allowsHitTesting(false)
    }

    private func daySpineColumn(for day: Date, accent: Color) -> some View {
        let totalMinutes = (maxHour - minHour) * 60
        let totalHeight = CGFloat(totalMinutes) * pointsPerMinute
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar)

        return ZStack(alignment: .top) {
            Rectangle()
                .fill(StructTheme.spineLine)
                .frame(width: 1.5, height: totalHeight)

            ForEach(blocks) { block in
                let style = TaskColorStyle(token: block.colorToken)
                let clampedStart = max(minHour * 60, min(maxHour * 60, block.startMinute))
                let y = CGFloat(clampedStart - minHour * 60) * pointsPerMinute
                let isSelectedNode = previewedBlock?.block.id == block.id && calendar.isDate(previewedBlock?.day ?? .distantPast, inSameDayAs: day)

                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    previewedBlock = (day, block)
                } label: {
                    ZStack {
                        if isSelectedNode {
                            Circle()
                                .strokeBorder(StructTheme.inkPrimary, lineWidth: 2)
                                .frame(width: 30, height: 30)
                        }

                        Circle()
                            .fill(style.badgeColor)
                            .frame(width: 22, height: 22)
                            .overlay {
                                Image(systemName: block.iconName)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(colorScheme == .dark ? Color(red: 0.12, green: 0.11, blue: 0.11) : .white)
                            }
                    }
                }
                .buttonStyle(.plain)
                .offset(y: max(0, y - 11))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: totalHeight, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectDay(day)
        }
    }

    private func activePreview(for days: [Date]) -> (day: Date, block: TimelineRenderBlock)? {
        if let previewedBlock {
            return previewedBlock
        }
        let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: anchorDate, calendar: calendar)
        if let first = blocks.first {
            return (anchorDate, first)
        }
        return nil
    }

    private func bottomPreviewCard(day: Date, block: TimelineRenderBlock) -> some View {
        let style = TaskColorStyle(token: block.colorToken)
        return Button {
            onSelectDay(day)
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(style.badgeColor)
                    .frame(width: 34, height: 34)
                    .overlay {
                        Image(systemName: block.iconName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(day.formatted(.dateTime.weekday(.abbreviated))) · \(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute))")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(StructTheme.inkSecondary)

                    Text(block.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(StructTheme.inkPrimary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StructTheme.inkTertiary)
            }
            .padding(14)
            .background(StructTheme.elevatedSurface, in: .rect(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(StructTheme.spineLine.opacity(0.7), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }
}
