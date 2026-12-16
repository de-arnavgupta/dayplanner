import SwiftUI

struct WeeklyPerspectiveView: View {
    let anchorDate: Date
    let allTasks: [PlannerTask]
    let onSelectDay: (Date) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.floatingChromeClearance) private var floatingChromeClearance
    @State private var previewedBlock: (day: Date, block: TimelineRenderBlock)?
    private var calendar: Calendar { .current }
    private var preferences: AppPreferences { .shared }

    /// Hour range shown; recomputed per week so early/late tasks (e.g. a 23:00 bedtime) are never clamped.
    @State private var minHour = 6
    @State private var maxHour = 23
    private let pointsPerMinute: CGFloat = 0.8
    private let leadingRailWidth: CGFloat = 40
    private let nodeSize: CGFloat = 26
    /// Minimum vertical distance between two task nodes in one column so their icons never overlap.
    private let minNodeSpacing: CGFloat = 30

    var body: some View {
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: anchorDate)?.start ?? calendar.startOfDay(for: anchorDate)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let range = hourRange(for: days)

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
                    .padding(.top, 8)
                    .padding(.bottom, 8 + floatingChromeClearance)
            }
        }
        .onAppear { (minHour, maxHour) = range }
        .onChange(of: range.0) { _, _ in (minHour, maxHour) = range }
        .onChange(of: range.1) { _, _ in (minHour, maxHour) = range }
    }

    private func hourRange(for days: [Date]) -> (Int, Int) {
        var lowest = min(6, preferences.wakeMinuteOfDay / 60)
        var highest = max(22, Int(ceil(Double(preferences.sleepMinuteOfDay + 30) / 60.0)))
        for day in days {
            for block in TimelineLayoutEngine.dayBlocks(from: allTasks, on: day, calendar: calendar) {
                lowest = min(lowest, block.startMinute / 60)
                highest = max(highest, Int(ceil(Double(block.startMinute + 1) / 60.0)))
            }
        }
        return (max(0, lowest), min(24, max(highest, lowest + 1)))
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
                                    ? StructTheme.paperCanvas
                                    : (isToday ? accent : StructTheme.inkPrimary)
                            )
                            .frame(width: 28, height: 28)
                            .background {
                                if isSelected {
                                    Circle().fill(StructTheme.inkPrimary)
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
                Text(DayKeyFormatter.formatTime(minuteOfDay: hour % 24 * 60))
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(StructTheme.inkTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: leadingRailWidth - 4, alignment: .trailing)
                    .offset(y: y - 7)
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

            let positions = nodePositions(for: blocks, totalHeight: totalHeight)
            ForEach(blocks) { block in
                let style = TaskColorStyle(token: block.colorToken)
                let y = positions[block.id] ?? 0
                let isSelectedNode = previewedBlock?.block.id == block.id && calendar.isDate(previewedBlock?.day ?? .distantPast, inSameDayAs: day)

                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    previewedBlock = (day, block)
                } label: {
                    ZStack {
                        if isSelectedNode {
                            Circle()
                                .strokeBorder(StructTheme.inkPrimary, lineWidth: 2)
                                .frame(width: nodeSize + 6, height: nodeSize + 6)
                        }

                        Circle()
                            .fill(style.badgeColor.opacity(block.isCompleted ? 0.55 : 1))
                            .frame(width: nodeSize, height: nodeSize)
                            .overlay {
                                Image(systemName: block.iconName)
                                    .font(.caption2.weight(.bold))
                                    .imageScale(.small)
                                    .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                            }
                            // Separates adjacent nodes from the spine and from each other.
                            .overlay(Circle().strokeBorder(StructTheme.paperCanvas, lineWidth: 2))
                    }
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(block.title), \(DayKeyFormatter.formatTime(minuteOfDay: block.startMinute))")
                .offset(y: y - 17)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: totalHeight, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectDay(day)
        }
    }

    /// Places each node at its true time, then nudges later nodes down just enough that no two icons
    /// in the same column overlap (tasks 15–30 minutes apart used to stack on top of each other).
    private func nodePositions(for blocks: [TimelineRenderBlock], totalHeight: CGFloat) -> [UUID: CGFloat] {
        var result: [UUID: CGFloat] = [:]
        var lastY: CGFloat = -.infinity
        for block in blocks.sorted(by: { $0.startMinute < $1.startMinute }) {
            let clampedStart = max(minHour * 60, min(maxHour * 60, block.startMinute))
            let trueY = CGFloat(clampedStart - minHour * 60) * pointsPerMinute
            let y = max(trueY, lastY + minNodeSpacing, nodeSize / 2)
            result[block.id] = y
            lastY = y
        }
        return result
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
