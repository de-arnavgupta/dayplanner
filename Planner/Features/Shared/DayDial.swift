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

extension Array where Element == DayDialPill {
    /// Puts each pill that runs at the same time as an earlier one on the outer lane.
    func laidInLanes() -> [DayDialPill] {
        var lineEnd = 0
        return sorted { $0.startMinute < $1.startMinute }.map { pill in
            var pill = pill
            if pill.startMinute < lineEnd {
                pill.lane = 1
            } else {
                pill.lane = 0
                lineEnd = pill.endMinute
            }
            return pill
        }
    }
}

/// Something on the day that is not a task and cannot be moved: a calendar event. Drawn as a
/// thin band just inside the line.
struct DayDialBand: Identifiable, Equatable {
    let id: String
    var startMinute: Int
    var endMinute: Int
    var color: Color
}

/// A task that is being glided round the dial, and where it has got to.
struct DayDialMove: Equatable {
    let id: String
    /// The start it would take if it were let go now, to the nearest five minutes.
    var startMinute: Int
}

/// How the day is laid round the circle.
///
/// On an honest clock a 15-minute task is about 6 points of line: too small to see, to carry a
/// symbol or to hold. So the scale is flexible. A task shorter than `floorMinutes` is given that
/// much room, a longer task keeps its true size, and the free time gives up the difference, all of
/// it by the same share. Midnight stays at the top and the order of the day never changes.
struct DayDialScale {
    static let minutesInDay = 1440.0

    private struct Stretch {
        let from: Double
        let to: Double
        let angleFrom: Double
        let angleTo: Double
    }

    private let stretches: [Stretch]

    /// - Parameters:
    ///   - tasks: The tasks on the line, in minutes after midnight. Where two run at the same
    ///     time, the later one counts only from where the earlier one ends.
    ///   - floorMinutes: The least room a task is given, as minutes of an honest clock.
    ///   - leastFreeShare: Free time is never drawn smaller than this share of its true size. On a
    ///     day too full for that, everything is scaled down together.
    init(tasks: [(start: Double, end: Double)], floorMinutes: Double, leastFreeShare: Double = 0.3) {
        struct Part {
            let from: Double
            let to: Double
            let isTask: Bool
        }

        let day = Self.minutesInDay
        var parts: [Part] = []
        var cursor = 0.0
        for task in tasks.sorted(by: { $0.start < $1.start }) {
            let start = max(cursor, min(day, task.start))
            let end = min(day, task.end)
            guard end > start else { continue }
            if start > cursor { parts.append(Part(from: cursor, to: start, isTask: false)) }
            parts.append(Part(from: start, to: end, isTask: true))
            cursor = end
        }
        if cursor < day { parts.append(Part(from: cursor, to: day, isTask: false)) }

        var taskRoom = 0.0
        var freeMinutes = 0.0
        for part in parts {
            if part.isTask {
                taskRoom += max(part.to - part.from, floorMinutes)
            } else {
                freeMinutes += part.to - part.from
            }
        }
        let freeShare = freeMinutes > 0 ? max(leastFreeShare, (day - taskRoom) / freeMinutes) : 0
        let total = max(1, taskRoom + freeMinutes * freeShare)

        var built: [Stretch] = []
        var angle = 0.0
        for part in parts {
            let room = part.isTask ? max(part.to - part.from, floorMinutes) : (part.to - part.from) * freeShare
            let next = angle + room / total * 360
            built.append(Stretch(from: part.from, to: part.to, angleFrom: angle, angleTo: next))
            angle = next
        }
        stretches = built
    }

    /// Degrees clockwise from the top for a minute of the day.
    func angle(at minute: Double) -> Double {
        let minute = max(0, min(Self.minutesInDay, minute))
        guard let stretch = stretches.first(where: { minute <= $0.to }) ?? stretches.last else {
            return minute / Self.minutesInDay * 360
        }
        let share = stretch.to > stretch.from ? (minute - stretch.from) / (stretch.to - stretch.from) : 0
        return stretch.angleFrom + (stretch.angleTo - stretch.angleFrom) * share
    }

    /// The minute of the day at an angle in degrees clockwise from the top.
    func minute(at angle: Double) -> Double {
        let angle = max(0, min(360, angle))
        guard let stretch = stretches.first(where: { angle <= $0.angleTo }) ?? stretches.last else {
            return angle / 360 * Self.minutesInDay
        }
        let share = stretch.angleTo > stretch.angleFrom ? (angle - stretch.angleFrom) / (stretch.angleTo - stretch.angleFrom) : 0
        return stretch.from + (stretch.to - stretch.from) * share
    }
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
///
/// The scale is flexible (see `DayDialScale`) and is worked out afresh on every frame. So while a
/// pill is held and glided round the circle, the free time on either side of it stretches and
/// shrinks to keep it the same readable size all the way.
struct DayDial<Center: View>: View {
    var pills: [DayDialPill]
    var bands: [DayDialBand]
    var wakeMinute: Int
    var sleepMinute: Int
    var diameter: CGFloat
    var showsHours: Bool
    /// Called when a pill has been held, glided to a new time and let go. Without it, pills
    /// cannot be moved.
    var onMove: ((_ id: String, _ startMinute: Int) -> Void)?
    private let center: (DayDialMove?) -> Center

    /// - Parameter center: What stands in the middle. It is given the pill being glided, if any,
    ///   so that it can say where the pill has got to.
    init(
        pills: [DayDialPill],
        bands: [DayDialBand] = [],
        wakeMinute: Int,
        sleepMinute: Int,
        diameter: CGFloat = 260,
        showsHours: Bool = true,
        onMove: ((_ id: String, _ startMinute: Int) -> Void)? = nil,
        @ViewBuilder center: @escaping (DayDialMove?) -> Center
    ) {
        self.pills = pills
        self.bands = bands
        self.wakeMinute = wakeMinute
        self.sleepMinute = sleepMinute
        self.diameter = diameter
        self.showsHours = showsHours
        self.onMove = onMove
        self.center = center
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glide: Glide?
    /// A press that began where there is no pill: nothing moves until it ends.
    @State private var pressMissed = false
    @State private var frame = CGRect.zero

    // The drawing is laid out for a dial 260 points across and scaled from there.
    private static var designRadius: CGFloat { 130 }
    private static var lineRadius: CGFloat { 97 }
    private static var outerLaneRadius: CGFloat { 121 }
    private static var bandRadius: CGFloat { 80 }
    private static var hourRadius: CGFloat { 69 }
    private static var minutesInDay: Double { DayDialScale.minutesInDay }
    /// The room a brief task is given on the line: enough for a pill as long as it is thick.
    private static var floorMinutes: Double { 64 }
    /// The same for the outer lane, in degrees.
    private static var outerFloorDegrees: Double { 10.5 }
    /// Color meets gray in a running pill over a soft band, as it did on the old timeline: at
    /// most this many degrees to each side of now, and at most 18% of the pill.
    private static var featherDegrees: Double { 13 }
    /// A pill settles on the nearest five minutes when it is let go.
    private static var snapMinutes: Double { 5 }

    private var scale: CGFloat { diameter / (Self.designRadius * 2) }
    private var lineColor: Color { Color(.systemGray) }
    private var waitingColor: Color { Color(.systemGray3) }

    var body: some View {
        let all = placed(moving: glide?.id, at: glide?.start)
        let dayScale = dayScale(for: all)
        let lane0 = all.filter { $0.lane == 0 }
        let lane1 = all.filter { $0.lane != 0 }

        ZStack {
            if !bands.isEmpty {
                ring(bandSlices(on: dayScale))
            }

            ring(lineSlices(lane0, on: dayScale))
            if lane0.contains(where: \.pill.isRunning) {
                ring(fillSlices(lane0, on: dayScale))
                    .mask { elapsedMask(lane0, on: dayScale) }
            }

            if !lane1.isEmpty {
                ring(laneSlices(lane1, on: dayScale))
                if lane1.contains(where: \.pill.isRunning) {
                    ring(fillSlices(lane1, on: dayScale))
                        .mask { elapsedMask(lane1, on: dayScale) }
                }
            }

            ForEach(all) { item in
                if item.pill.state != .missed {
                    let span = span(of: item, on: dayScale)
                    Image(systemName: item.pill.symbol)
                        .font(.system(size: (item.lane == 0 ? 13 : 11) * scale, weight: .semibold))
                        .foregroundStyle(symbolColor(for: item.pill))
                        .position(point(
                            degrees: (span.from + span.to) / 2,
                            radius: item.lane == 0 ? Self.lineRadius : Self.outerLaneRadius
                        ))
                }
            }
            .allowsHitTesting(false)

            if showsHours {
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(Self.hourLabel(hour))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(PlannerTheme.inkSecondary)
                        .position(point(degrees: dayScale.angle(at: Double(hour * 60)), radius: Self.hourRadius))
                }
            }

            center(glide.map { DayDialMove(id: $0.id, startMinute: snapped($0)) })
                .frame(width: 104 * scale)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .modifier(GlideGesture(isOn: onMove != nil, changed: glideChanged, ended: glideEnded))
    }

    // MARK: Where each pill is

    private struct Placed: Identifiable {
        let pill: DayDialPill
        var start: Double
        var end: Double
        var lane: Int
        var isMoving = false
        var id: String { pill.id }
    }

    /// The pills as they stand, with the one being glided at `start`. While it shares a time with
    /// another pill on the line, it rides on the outer lane.
    private func placed(moving id: String?, at start: Double?) -> [Placed] {
        var all = pills.map {
            Placed(pill: $0, start: Double($0.startMinute), end: Double($0.endMinute), lane: $0.lane == 0 ? 0 : 1)
        }
        guard let id, let start, let index = all.firstIndex(where: { $0.id == id }) else { return all }
        let end = start + all[index].end - all[index].start
        all[index].start = start
        all[index].end = end
        all[index].isMoving = true
        let sharesATime = all.contains { $0.id != id && $0.lane == 0 && $0.start < end && $0.end > start }
        all[index].lane = sharesATime ? 1 : 0
        return all
    }

    private func dayScale(for all: [Placed]) -> DayDialScale {
        DayDialScale(
            tasks: all.filter { $0.lane == 0 }.map { (start: $0.start, end: $0.end) },
            floorMinutes: Self.floorMinutes
        )
    }

    /// The stretch of the circle a pill covers, in degrees from the top.
    private func span(of item: Placed, on dayScale: DayDialScale) -> (from: Double, to: Double) {
        let from = dayScale.angle(at: item.start)
        let to = dayScale.angle(at: item.end)
        guard item.lane != 0, to - from < Self.outerFloorDegrees else { return (from, to) }
        let start = min(max(0, (from + to - Self.outerFloorDegrees) / 2), 360 - Self.outerFloorDegrees)
        return (start, start + Self.outerFloorDegrees)
    }

    // MARK: Drawing

    private struct Slice: Identifiable {
        let id: String
        let degrees: Double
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
                angle: .value("Degrees", slice.degrees),
                innerRadius: .ratio(slice.inner),
                outerRadius: .ratio(slice.outer),
                angularInset: slice.inset
            )
            .cornerRadius(slice.corner)
            .foregroundStyle(slice.style)
        }
        .chartLegend(.hidden)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// A pill keeps a gap on each side. The line does not: its stretches join into one stroke.
    private func slice(_ id: String, from: Double, to: Double, radius: CGFloat, half: CGFloat, isLine: Bool = false, style: AnyShapeStyle) -> Slice {
        Slice(
            id: id,
            degrees: to - from,
            inner: (radius - half) / (radius + half),
            outer: (radius + half) / Self.designRadius,
            corner: isLine ? 0 : half * scale,
            inset: isLine ? 0 : 2,
            style: style
        )
    }

    private func space(_ id: String, from: Double, to: Double) -> Slice {
        Slice(id: id, degrees: to - from, inner: 0.5, outer: 0.6, corner: 0, inset: 0, style: AnyShapeStyle(Color.clear))
    }

    private func pillStyle(_ pill: DayDialPill) -> AnyShapeStyle {
        pill.state == .done ? AnyShapeStyle(pill.color.gradient) : AnyShapeStyle(waitingColor)
    }

    /// The line and the pills on it: the whole day, in order from midnight.
    private func lineSlices(_ lane: [Placed], on dayScale: DayDialScale) -> [Slice] {
        var slices: [Slice] = []
        var cursor = 0.0
        var lineCount = 0
        let day = Self.minutesInDay
        let cuts = [Double(wakeMinute % 1440), Double(sleepMinute % 1440)].sorted()

        func line(to end: Double) {
            guard end > cursor else { return }
            let points = [cursor] + cuts.filter { $0 > cursor && $0 < end } + [end]
            for (from, to) in zip(points, points.dropFirst()) {
                lineCount += 1
                slices.append(slice(
                    "line-\(lineCount)", from: dayScale.angle(at: from), to: dayScale.angle(at: to),
                    radius: Self.lineRadius, half: 1.5, isLine: true,
                    style: AnyShapeStyle(lineColor.opacity(isNight((from + to) / 2) ? 0.35 : 1))
                ))
            }
        }

        for item in lane.sorted(by: { $0.start < $1.start }) {
            let start = max(cursor, min(day, item.start))
            let end = min(day, item.end)
            guard end > start else { continue }
            line(to: start)
            slices.append(slice(
                item.id, from: dayScale.angle(at: start), to: dayScale.angle(at: end), radius: Self.lineRadius,
                half: item.pill.state == .missed ? 6 : item.isMoving ? 14 : 12,
                style: pillStyle(item.pill)
            ))
            cursor = end
        }
        line(to: day)
        return slices
    }

    /// The outer lane: only the pills that run at the same time as another, and nothing between.
    private func laneSlices(_ lane: [Placed], on dayScale: DayDialScale) -> [Slice] {
        spaced(lane.map { item in
            let span = span(of: item, on: dayScale)
            return (item.id, span.from, span.to, item.isMoving ? 11 : 9, pillStyle(item.pill))
        }, radius: Self.outerLaneRadius)
    }

    /// Each running pill again, whole and in its own color. `elapsedMask` shows only the part of
    /// it that is behind now, so the color keeps the pill's shape as it moves along it.
    private func fillSlices(_ lane: [Placed], on dayScale: DayDialScale) -> [Slice] {
        spaced(lane.filter(\.pill.isRunning).map { item in
            let span = span(of: item, on: dayScale)
            let half: CGFloat = item.lane == 0 ? (item.isMoving ? 14 : 12) : (item.isMoving ? 11 : 9)
            return ("fill-\(item.id)", span.from, span.to, half, AnyShapeStyle(item.pill.color.gradient))
        }, radius: lane.first?.lane == 0 ? Self.lineRadius : Self.outerLaneRadius)
    }

    /// Shows each running pill's color from its start as far as now, fading out over a soft band
    /// round now instead of stopping at an edge.
    private func elapsedMask(_ lane: [Placed], on dayScale: DayDialScale) -> some View {
        ZStack {
            ForEach(lane) { item in
                if case .running(let fraction) = item.pill.state {
                    let span = span(of: item, on: dayScale)
                    let length = span.to - span.from
                    let now = span.from + length * max(0, min(1, fraction))
                    let feather = min(Self.featherDegrees, length * 0.18)
                    AngularGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .clear, location: span.from / 360),
                            .init(color: .black, location: span.from / 360),
                            .init(color: .black, location: max(span.from, now - feather) / 360),
                            .init(color: .clear, location: min(span.to, now + feather) / 360),
                            .init(color: .clear, location: 1)
                        ],
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(270)
                    )
                }
            }
        }
    }

    private func bandSlices(on dayScale: DayDialScale) -> [Slice] {
        spaced(bands.map { band in
            (band.id, dayScale.angle(at: Double(band.startMinute)), dayScale.angle(at: Double(band.endMinute)), 2, AnyShapeStyle(band.color))
        }, radius: Self.bandRadius)
    }

    /// Marks at their places round the circle, with clear marks between so that each keeps its place.
    private func spaced(_ marks: [(id: String, from: Double, to: Double, half: CGFloat, style: AnyShapeStyle)], radius: CGFloat) -> [Slice] {
        var slices: [Slice] = []
        var cursor = 0.0
        for mark in marks.sorted(by: { $0.from < $1.from }) {
            let start = max(cursor, min(360, mark.from))
            let end = min(360, mark.to)
            guard end > start else { continue }
            if start > cursor { slices.append(space("space-\(mark.id)", from: cursor, to: start)) }
            slices.append(slice(mark.id, from: start, to: end, radius: radius, half: mark.half, style: mark.style))
            cursor = end
        }
        if cursor < 360 { slices.append(space("space-end", from: cursor, to: 360)) }
        return slices
    }

    private func isNight(_ minute: Double) -> Bool {
        let wake = Double(wakeMinute % 1440)
        let sleep = Double(sleepMinute % 1440)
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

    /// The top of the dial is 0 degrees and the day runs clockwise.
    private func point(degrees: Double, radius: CGFloat) -> CGPoint {
        let angle = degrees / 180 * .pi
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

    // MARK: Hold and glide

    private struct Glide {
        let id: String
        let length: Double
        /// Where the pill starts now, in minutes, not yet settled on five minutes.
        var start: Double
        /// Where the middle of the pill should be, in degrees from the top.
        var center: Double
        /// Where the finger last was, in degrees from the top.
        var finger: Double
    }

    private func snapped(_ glide: Glide) -> Int {
        let latest = max(0, Self.minutesInDay - glide.length)
        let start = (glide.start / Self.snapMinutes).rounded() * Self.snapMinutes
        return Int(max(0, min(latest, start)))
    }

    /// The finger's place on the dial: degrees clockwise from the top, and distance from the
    /// middle in the dial's own design points.
    private func polar(_ globalPoint: CGPoint) -> (degrees: Double, radius: CGFloat) {
        let dx = globalPoint.x - frame.midX
        let dy = globalPoint.y - frame.midY
        var degrees = atan2(dx, -dy) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        return (degrees, hypot(dx, dy) / max(scale, 0.01))
    }

    private func pill(at degrees: Double, radius: CGFloat) -> Placed? {
        let all = placed(moving: nil, at: nil)
        let dayScale = dayScale(for: all)
        return all
            .filter { item in
                let span = span(of: item, on: dayScale)
                return degrees >= span.from - 4 && degrees <= span.to + 4 && abs(radius - laneRadius(of: item)) <= 22
            }
            .min { abs(radius - laneRadius(of: $0)) < abs(radius - laneRadius(of: $1)) }
    }

    private func laneRadius(of item: Placed) -> CGFloat {
        item.lane == 0 ? Self.lineRadius : Self.outerLaneRadius
    }

    /// Where the middle of a pill would be drawn if it started at `start`.
    private func centerDegrees(of id: String, startingAt start: Double) -> Double {
        let all = placed(moving: id, at: start)
        guard let item = all.first(where: { $0.id == id }) else { return 0 }
        let span = span(of: item, on: dayScale(for: all))
        return (span.from + span.to) / 2
    }

    /// The start that puts the middle of the pill at `degrees`. Moving the pill changes the scale
    /// it is drawn on, so the start is searched for, not worked out directly.
    private func start(of id: String, length: Double, centeredAt degrees: Double) -> Double {
        var low = 0.0
        var high = max(0, Self.minutesInDay - length)
        for _ in 0..<18 {
            let middle = (low + high) / 2
            if centerDegrees(of: id, startingAt: middle) < degrees {
                low = middle
            } else {
                high = middle
            }
        }
        return (low + high) / 2
    }

    private func glideChanged(_ globalPoint: CGPoint) {
        guard !pressMissed else { return }
        let finger = polar(globalPoint)

        guard var current = glide else {
            guard let item = pill(at: finger.degrees, radius: finger.radius) else {
                pressMissed = true
                return
            }
            AudioHapticEngine.shared.playPickupFeedback()
            let lift = Glide(
                id: item.id,
                length: item.end - item.start,
                start: item.start,
                center: centerDegrees(of: item.id, startingAt: item.start),
                finger: finger.degrees
            )
            PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) { glide = lift }
            return
        }

        // The finger's travel since the last reading, the short way round. The pill does not
        // pass midnight: it stops at the top on either side.
        var travel = finger.degrees - current.finger
        if travel > 180 { travel -= 360 }
        if travel < -180 { travel += 360 }
        let before = snapped(current)
        current.finger = finger.degrees
        current.center = max(0, min(360, current.center + travel))
        current.start = start(of: current.id, length: current.length, centeredAt: current.center)
        glide = current
        if snapped(current) / 15 != before / 15 {
            AudioHapticEngine.shared.playSelectionTick()
        }
    }

    private func glideEnded() {
        pressMissed = false
        guard let current = glide else { return }
        let start = snapped(current)
        AudioHapticEngine.shared.playSelectionTick()
        PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
            glide = nil
            onMove?(current.id, start)
        }
    }
}

/// Hold, then glide. The system's own long press, so a scroll that starts on the dial still scrolls.
private struct GlideGesture: ViewModifier {
    let isOn: Bool
    let changed: (CGPoint) -> Void
    let ended: () -> Void

    func body(content: Content) -> some View {
        if isOn {
            content.gesture(LongPressDragRecognizer(onDragChanged: changed, onDragEnded: ended))
        } else {
            content
        }
    }
}

private extension DayDialPill {
    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }
}
