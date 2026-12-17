import Charts
import SwiftUI

/// One task on the day dial.
struct DayDialPill: Identifiable, Equatable {
    enum State: Equatable {
        /// Still ahead: plain gray.
        case upcoming
        /// Under way: its own color as far as `fraction` of its length, gray after that.
        case running(fraction: Double)
        /// Over and done: its own color.
        case done
        /// Over and not done: slim and gray.
        case missed
    }

    let id: String
    /// Minutes after midnight, 0 to 1440.
    var startMinute: Int
    var endMinute: Int
    var color: Color
    /// The color of a symbol drawn on `color`.
    var onColor: Color = .white
    var symbol: String
    var state: State
    /// 0 is the line itself. 1 is the outer lane, for a task that runs at the same time as another.
    var lane: Int = 0
}

/// Something on the day that is not a task and cannot be moved: a calendar event. Drawn as a
/// thin band just inside the line.
struct DayDialBand: Identifiable, Equatable {
    let id: String
    var startMinute: Int
    var endMinute: Int
    var color: Color
}

/// The day as one thin line in a circle: 24 hours, midnight at the top, clockwise. A task takes
/// the place of its stretch of line as a pill. Pills are gray until their task happens and take
/// its color as it does, which is also what shows where the day has got to: there is no marker
/// for now.
///
/// It is drawn by Swift Charts. Each stretch of the day is one `SectorMark`, thin for free time and
/// thick for a task, so the curves, the even gaps and the rounded ends are the chart's own. Marks
/// in one chart cannot share an angle, so the color that fills a running pill, the outer lane and
/// the calendar bands are each a chart of their own, laid exactly over the first.
struct DayDial<Center: View>: View {
    var pills: [DayDialPill]
    var bands: [DayDialBand]
    var wakeMinute: Int
    var sleepMinute: Int
    var diameter: CGFloat
    var showsHours: Bool
    private let center: Center

    init(
        pills: [DayDialPill],
        bands: [DayDialBand] = [],
        wakeMinute: Int,
        sleepMinute: Int,
        diameter: CGFloat = 260,
        showsHours: Bool = true,
        @ViewBuilder center: () -> Center
    ) {
        self.pills = pills
        self.bands = bands
        self.wakeMinute = wakeMinute
        self.sleepMinute = sleepMinute
        self.diameter = diameter
        self.showsHours = showsHours
        self.center = center()
    }

    // The drawing is laid out for a dial 260 points across and scaled from there.
    private static var designRadius: CGFloat { 130 }
    private static var lineRadius: CGFloat { 97 }
    private static var outerLaneRadius: CGFloat { 121 }
    private static var bandRadius: CGFloat { 80 }
    private static var hourRadius: CGFloat { 69 }
    private static var minutesInDay: Int { 1440 }
    /// A pill shorter than this has no room for its symbol.
    private static var symbolMinimumMinutes: Int { 45 }

    private var scale: CGFloat { diameter / (Self.designRadius * 2) }
    private var lineColor: Color { Color(.systemGray) }
    private var waitingColor: Color { Color(.systemGray3) }

    var body: some View {
        let lane0 = pills.filter { $0.lane == 0 }
        let lane1 = pills.filter { $0.lane != 0 }

        ZStack {
            if !bands.isEmpty {
                ring(bandSlices)
            }

            ring(lineSlices(lane0))
            if lane0.contains(where: \.isRunning) {
                ring(fillSlices(lane0, radius: Self.lineRadius, half: 12))
                    .mask { elapsedMask(lane0) }
            }

            if !lane1.isEmpty {
                ring(laneSlices(lane1))
                if lane1.contains(where: \.isRunning) {
                    ring(fillSlices(lane1, radius: Self.outerLaneRadius, half: 9))
                        .mask { elapsedMask(lane1) }
                }
            }

            ForEach(pills) { pill in
                if pill.endMinute - pill.startMinute >= Self.symbolMinimumMinutes, pill.state != .missed {
                    Image(systemName: pill.symbol)
                        .font(.system(size: (pill.lane == 0 ? 13 : 11) * scale, weight: .semibold))
                        .foregroundStyle(symbolColor(for: pill))
                        .position(point(
                            minute: Double(pill.startMinute + pill.endMinute) / 2,
                            radius: pill.lane == 0 ? Self.lineRadius : Self.outerLaneRadius
                        ))
                }
            }

            if showsHours {
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(Self.hourLabel(hour))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(PlannerTheme.inkSecondary)
                        .position(point(minute: Double(hour * 60), radius: Self.hourRadius))
                }
            }

            center
                .frame(width: 104 * scale)
        }
        .frame(width: diameter, height: diameter)
    }

    // MARK: Drawing

    private struct Slice: Identifiable {
        let id: String
        let minutes: Double
        /// The chart measures a mark's outer radius as a share of the dial's radius, and its inner
        /// radius as a share of its own outer radius.
        let inner: CGFloat
        let outer: CGFloat
        let corner: CGFloat
        let inset: CGFloat
        let style: AnyShapeStyle
    }

    private func ring(_ slices: [Slice]) -> some View {
        Chart(slices) { slice in
            SectorMark(
                angle: .value("Minutes", slice.minutes),
                innerRadius: .ratio(slice.inner),
                outerRadius: .ratio(slice.outer),
                angularInset: slice.inset
            )
            .cornerRadius(slice.corner)
            .foregroundStyle(slice.style)
        }
        .chartLegend(.hidden)
        .accessibilityHidden(true)
    }

    /// A pill keeps a gap on each side. The line does not: its stretches join into one stroke.
    private func slice(_ id: String, from: Double, to: Double, radius: CGFloat, half: CGFloat, isLine: Bool = false, style: AnyShapeStyle) -> Slice {
        Slice(
            id: id,
            minutes: to - from,
            inner: (radius - half) / (radius + half),
            outer: (radius + half) / Self.designRadius,
            corner: isLine ? 0 : half * scale,
            inset: isLine ? 0 : 2,
            style: style
        )
    }

    private func space(_ id: String, from: Double, to: Double) -> Slice {
        Slice(id: id, minutes: to - from, inner: 0.5, outer: 0.6, corner: 0, inset: 0, style: AnyShapeStyle(Color.clear))
    }

    /// The line and the pills on it: the whole day, in order from midnight.
    private func lineSlices(_ lane: [DayDialPill]) -> [Slice] {
        var slices: [Slice] = []
        var cursor = 0
        let cuts = [wakeMinute % Self.minutesInDay, sleepMinute % Self.minutesInDay]

        func line(to end: Int) {
            guard end > cursor else { return }
            let points = [cursor] + cuts.filter { $0 > cursor && $0 < end }.sorted() + [end]
            for (from, to) in zip(points, points.dropFirst()) {
                slices.append(slice(
                    "line-\(from)", from: Double(from), to: Double(to), radius: Self.lineRadius, half: 1.5, isLine: true,
                    style: AnyShapeStyle(lineColor.opacity(isNight(from) ? 0.35 : 1))
                ))
            }
        }

        for pill in lane.sorted(by: { $0.startMinute < $1.startMinute }) {
            let start = max(cursor, min(Self.minutesInDay, pill.startMinute))
            let end = min(Self.minutesInDay, pill.endMinute)
            guard end > start else { continue }
            line(to: start)
            slices.append(slice(
                pill.id, from: Double(start), to: Double(end), radius: Self.lineRadius,
                half: pill.state == .missed ? 6 : 12,
                style: pill.state == .done ? AnyShapeStyle(pill.color.gradient) : AnyShapeStyle(waitingColor)
            ))
            cursor = end
        }
        line(to: Self.minutesInDay)
        return slices
    }

    /// The outer lane: only the pills that run at the same time as another, and nothing between.
    private func laneSlices(_ lane: [DayDialPill]) -> [Slice] {
        spaced(lane.map { pill in
            (pill.id, Double(pill.startMinute), Double(pill.endMinute),
             pill.state == .done ? AnyShapeStyle(pill.color.gradient) : AnyShapeStyle(waitingColor))
        }, radius: Self.outerLaneRadius, half: 9)
    }

    /// Each running pill again, whole and in its own color. `elapsedMask` shows only the part of
    /// it that is behind now, so the color keeps the pill's shape as it moves along it.
    private func fillSlices(_ lane: [DayDialPill], radius: CGFloat, half: CGFloat) -> [Slice] {
        spaced(lane.compactMap { pill in
            guard pill.isRunning else { return nil }
            return ("fill-\(pill.id)", Double(pill.startMinute), Double(pill.endMinute), AnyShapeStyle(pill.color.gradient))
        }, radius: radius, half: half)
    }

    /// A wedge of the dial for each running pill, from its start as far as now.
    private func elapsedMask(_ lane: [DayDialPill]) -> some View {
        ZStack {
            ForEach(lane) { pill in
                if case .running(let fraction) = pill.state {
                    let day = Double(Self.minutesInDay)
                    let start = Double(pill.startMinute)
                    let now = start + Double(pill.endMinute - pill.startMinute) * max(0, min(1, fraction))
                    Circle()
                        .inset(by: diameter / 4)
                        .trim(from: start / day, to: now / day)
                        .stroke(.black, lineWidth: diameter / 2)
                        .rotationEffect(.degrees(-90))
                }
            }
        }
    }

    private var bandSlices: [Slice] {
        spaced(bands.map { band in
            (band.id, Double(band.startMinute), Double(band.endMinute), AnyShapeStyle(band.color))
        }, radius: Self.bandRadius, half: 2)
    }

    /// Marks at their times of day, with clear marks between so that each keeps its place.
    private func spaced(_ marks: [(id: String, from: Double, to: Double, style: AnyShapeStyle)], radius: CGFloat, half: CGFloat) -> [Slice] {
        var slices: [Slice] = []
        var cursor = 0.0
        let day = Double(Self.minutesInDay)
        for mark in marks.sorted(by: { $0.from < $1.from }) {
            let start = max(cursor, min(day, mark.from))
            let end = min(day, mark.to)
            guard end > start else { continue }
            if start > cursor { slices.append(space("space-\(mark.id)", from: cursor, to: start)) }
            slices.append(slice(mark.id, from: start, to: end, radius: radius, half: half, style: mark.style))
            cursor = end
        }
        if cursor < day { slices.append(space("space-end", from: cursor, to: day)) }
        return slices
    }

    private func isNight(_ minute: Int) -> Bool {
        let wake = wakeMinute % Self.minutesInDay
        let sleep = sleepMinute % Self.minutesInDay
        if wake == sleep { return false }
        if wake < sleep { return minute < wake || minute >= sleep }
        return minute >= sleep && minute < wake
    }

    private func symbolColor(for pill: DayDialPill) -> Color {
        switch pill.state {
        case .done: pill.onColor
        case .running(let fraction): fraction > 0.5 ? pill.onColor : PlannerTheme.inkSecondary
        case .upcoming, .missed: PlannerTheme.inkSecondary
        }
    }

    /// Midnight is at the top and the day runs clockwise.
    private func point(minute: Double, radius: CGFloat) -> CGPoint {
        let angle = minute / Double(Self.minutesInDay) * 2 * .pi
        let middle = diameter / 2
        return CGPoint(
            x: middle + radius * scale * sin(angle),
            y: middle - radius * scale * cos(angle)
        )
    }

    private static func hourLabel(_ hour: Int) -> String {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour
        let date = Calendar.current.date(from: components) ?? Date()
        let label = date.formatted(.dateTime.hour())
        // A 24-hour phone gets plain numbers: 0, 6, 12, 18.
        return Int(label).map(String.init) ?? label
    }
}

private extension DayDialPill {
    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }
}
