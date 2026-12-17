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
        /// Over and not ticked: its own color, muted.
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

/// How the day is laid round the circle. Midnight is always at the top and the order of the day
/// never changes, but the circle is not an honest clock: on one, a 15-minute task is about 6 points
/// of line, too small to see, to carry a symbol or to hold. There are two layouts.
///
/// - `resting`: how the day is shown. Every task is drawn larger than true, and the briefest is
///   never shorter than it is thick: a circle with its symbol in it. Long empty stretches such as
///   the night are squeezed to pay for it.
/// - `moving`: how it is shown while one task is held. Every other task shrinks to a small circle
///   and the empty time takes all the room that frees, so that a small move in time is a
///   comfortable move of the finger. It can be pinned so that the held task stays where it was.
struct DayDialScale {
    static let minutesInDay = 1440.0

    private struct Stretch {
        let from: Double
        let to: Double
        let angleFrom: Double
        let angleTo: Double
    }

    private struct Part {
        let from: Double
        let to: Double
        let isTask: Bool
        var length: Double { to - from }
    }

    private let stretches: [Stretch]

    private init(stretches: [Stretch]) {
        self.stretches = stretches
    }

    /// The layout the day is shown in.
    /// - Parameters:
    ///   - tasks: The tasks on the line, in minutes after midnight. Where two run at the same
    ///     time, the later one counts only from where the earlier one ends.
    ///   - leastTaskDegrees: The least stretch of the circle a task is given: enough for a pill as
    ///     long as it is thick. It is given in degrees because everything on the dial grows and
    ///     shrinks together, so the same angle is a circle on a dial of any size.
    ///   - taskBoost: How much larger than true a task is drawn, before the circle is closed.
    ///   - fullFreeMinutes: An empty stretch is drawn at its true size up to this length.
    ///   - squeezedShare: The share of its true size the rest of a longer empty stretch is drawn at.
    static func resting(
        tasks: [(start: Double, end: Double)],
        leastTaskDegrees: Double = 16,
        taskBoost: Double = 1.25,
        fullFreeMinutes: Double = 120,
        squeezedShare: Double = 0.4
    ) -> DayDialScale {
        let parts = parts(tasks)
        let rooms = parts.map { part in
            part.isTask
                ? part.length * taskBoost
                : squeezed(part.length, fullFreeMinutes: fullFreeMinutes, squeezedShare: squeezedShare)
        }
        // On a day too full for it, the least gives way: tasks at their least never take more
        // than seven tenths of the circle, so there is always line between them.
        let taskCount = parts.filter(\.isTask).count
        let least = taskCount > 0 ? min(leastTaskDegrees, 252 / Double(taskCount)) : 0

        // Tasks that would come out shorter than the least are held at it, and everything else
        // shares what is left. Holding some can leave others short, so it is done until none is.
        var held: Set<Int> = []
        var unit = 0.0
        while true {
            let room = rooms.indices.filter { !held.contains($0) }.reduce(0) { $0 + rooms[$1] }
            guard room > 0 else {
                unit = 0
                break
            }
            unit = (360 - Double(held.count) * least) / room
            let short = rooms.indices.filter { parts[$0].isTask && !held.contains($0) && rooms[$0] * unit < least }
            if short.isEmpty { break }
            held.formUnion(short)
        }

        let widths = rooms.indices.map { held.contains($0) ? least : rooms[$0] * unit }
        let total = widths.reduce(0, +)
        guard total > 0 else { return DayDialScale(stretches: []) }
        var angle = 0.0
        return DayDialScale(stretches: zip(parts, widths).map { part, width in
            let next = angle + width / total * 360
            defer { angle = next }
            return Stretch(from: part.from, to: part.to, angleFrom: angle, angleTo: next)
        })
    }

    /// The room an empty stretch asks for: its true length up to `fullFreeMinutes`, and a share
    /// of the rest. This is what makes the night small.
    private static func squeezed(_ length: Double, fullFreeMinutes: Double, squeezedShare: Double) -> Double {
        min(length, fullFreeMinutes) + max(0, length - fullFreeMinutes) * squeezedShare
    }

    /// The layout while one task is held: `tasks` are all the others.
    /// - Parameters:
    ///   - compactMinutes: The room each task is given, whatever its length.
    ///   - pin: A minute of the day and the angle it must stay at. The empty time before it and
    ///     after it is then stretched separately, each side by its own share.
    ///
    /// Long empty stretches stay squeezed as they are at rest, so the room the tasks give up goes
    /// to the gaps between tasks more than to the night.
    static func moving(
        tasks: [(start: Double, end: Double)],
        compactMinutes: Double = 44,
        fullFreeMinutes: Double = 120,
        squeezedShare: Double = 0.4,
        pin: (minute: Double, degrees: Double)? = nil
    ) -> DayDialScale {
        let parts = parts(tasks)

        func side(_ parts: [Part], from angle: Double, over degrees: Double) -> [Stretch] {
            func free(_ part: Part) -> Double {
                squeezed(part.length, fullFreeMinutes: fullFreeMinutes, squeezedShare: squeezedShare)
            }
            var taskRoom = 0.0
            var freeRoom = 0.0
            for part in parts {
                if part.isTask { taskRoom += compactMinutes } else { freeRoom += free(part) }
            }
            // The room this side has, as minutes of an honest clock. The tasks take theirs and
            // the empty time shares out the rest.
            let room = degrees / 360 * minutesInDay
            let share = freeRoom > 0 ? max(0.15, (room - taskRoom) / freeRoom) : 0
            return laid(parts, from: angle, over: degrees) { $0.isTask ? compactMinutes : free($0) * share }
        }

        guard let pin else {
            return DayDialScale(stretches: side(parts, from: 0, over: 360))
        }

        var minute = max(0, min(minutesInDay, pin.minute))
        var degrees = pin.degrees
        // A pin inside another task moves to that task's start.
        if let task = parts.first(where: { $0.isTask && $0.from < minute && minute < $0.to }) {
            degrees -= (minute - task.from) / task.length * compactMinutes / minutesInDay * 360
            minute = task.from
        }
        var before: [Part] = []
        var after: [Part] = []
        for part in parts {
            if part.to <= minute {
                before.append(part)
            } else if part.from >= minute {
                after.append(part)
            } else {
                before.append(Part(from: part.from, to: minute, isTask: false))
                after.append(Part(from: minute, to: part.to, isTask: false))
            }
        }
        degrees = before.isEmpty ? 0 : after.isEmpty ? 360 : max(2, min(358, degrees))
        return DayDialScale(stretches: side(before, from: 0, over: degrees) + side(after, from: degrees, over: 360 - degrees))
    }

    /// The day cut into tasks and the empty time between them, in order from midnight.
    private static func parts(_ tasks: [(start: Double, end: Double)]) -> [Part] {
        var parts: [Part] = []
        var cursor = 0.0
        for task in tasks.sorted(by: { $0.start < $1.start }) {
            let start = max(cursor, min(minutesInDay, task.start))
            let end = min(minutesInDay, task.end)
            guard end > start else { continue }
            if start > cursor { parts.append(Part(from: cursor, to: start, isTask: false)) }
            parts.append(Part(from: start, to: end, isTask: true))
            cursor = end
        }
        if cursor < minutesInDay { parts.append(Part(from: cursor, to: minutesInDay, isTask: false)) }
        return parts
    }

    /// Shares `degrees` among the parts in proportion to the room each asks for.
    private static func laid(_ parts: [Part], from angle: Double, over degrees: Double, room: (Part) -> Double) -> [Stretch] {
        let total = parts.reduce(0) { $0 + room($1) }
        guard total > 0 else { return [] }
        var angle = angle
        return parts.map { part in
            let next = angle + room(part) / total * degrees
            defer { angle = next }
            return Stretch(from: part.from, to: part.to, angleFrom: angle, angleTo: next)
        }
    }

    /// A layout part of the way from this one to `other`: every minute of the day sits at an angle
    /// between its two. Stepping `fraction` from 0 to 1 is how the dial moves from one layout to
    /// another, drawn frame by frame.
    func blended(with other: DayDialScale, fraction: Double) -> DayDialScale {
        let fraction = max(0, min(1, fraction))
        if fraction == 0 { return self }
        if fraction == 1 { return other }
        var cuts: Set<Double> = [0, Self.minutesInDay]
        for stretch in stretches + other.stretches {
            cuts.insert(stretch.from)
            cuts.insert(stretch.to)
        }
        let minutes = cuts.sorted()
        func mixed(_ minute: Double) -> Double {
            angle(at: minute) * (1 - fraction) + other.angle(at: minute) * fraction
        }
        return DayDialScale(stretches: zip(minutes, minutes.dropFirst()).map { from, to in
            Stretch(from: from, to: to, angleFrom: mixed(from), angleTo: mixed(to))
        })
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
/// The circle is not an honest clock (see `DayDialScale`). At rest, tasks are drawn large and long
/// empty stretches are squeezed. While a pill is held, every other task shrinks to a small circle
/// and the empty line stretches to take the room, so the pill is easy to place; when it is let go,
/// the day is laid out again round where it landed.
///
/// The move from one layout to the other is not left to the chart. `Face` steps a number from 0 to
/// 1 and every frame is drawn afresh from a layout blended that far (`DayDialScale.blended`), with
/// the chart's own animation switched off. Left to animate marks coming and going by itself, the
/// chart drew rounded marks thinner than their corners for a frame and stopped the app.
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
    /// Called when a pill is tapped.
    var onTap: ((_ id: String) -> Void)?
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
        onTap: ((_ id: String) -> Void)? = nil,
        @ViewBuilder center: @escaping (DayDialMove?) -> Center
    ) {
        self.pills = pills
        self.bands = bands
        self.wakeMinute = wakeMinute
        self.sleepMinute = sleepMinute
        self.diameter = diameter
        self.showsHours = showsHours
        self.onMove = onMove
        self.onTap = onTap
        self.center = center
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glide: Glide?
    /// The pill that was let go, until the day has been laid out again round it.
    @State private var settle: Held?
    /// 0 is the resting layout and 1 the moving layout. Animated; `Face` draws each step.
    @State private var lift = 0.0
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
    /// The pill that is held is drawn as a circle this many degrees across.
    private static var heldDegrees: Double { 19 }
    /// A press that is let go before the finger has travelled this far changes nothing.
    private static var leastTravelDegrees: Double { 1.5 }
    /// The same for the outer lane, in degrees.
    private static var outerFloorDegrees: Double { 10.5 }
    /// Color meets gray in a running pill over a soft band, as it did on the old timeline: at
    /// most this many degrees to each side of now, and at most 18% of the pill.
    private static var featherDegrees: Double { 13 }
    /// A pill settles on the nearest five minutes when it is let go.
    private static var snapMinutes: Double { 5 }

    private var scale: CGFloat { diameter / (Self.designRadius * 2) }
    /// The line is 3 points thick on a dial of any size.
    private var lineHalf: CGFloat { 1.5 / max(scale, 0.01) }
    private var lineColor: Color { Color(.systemGray) }
    private var waitingColor: Color { Color(.systemGray3) }

    var body: some View {
        let held = glide.map { Held(id: $0.id, scale: $0.scale, center: $0.center, start: nil) } ?? settle

        Face(
            dial: self,
            lift: lift,
            held: held,
            move: glide.map { DayDialMove(id: $0.id, startMinute: snapped($0)) }
        )
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .onTapGesture(coordinateSpace: .global) { point in
            let finger = polar(point)
            if let item = pillUnder(degrees: finger.degrees, radius: finger.radius) { onTap?(item.id) }
        }
        .modifier(GlideGesture(isOn: onMove != nil, changed: glideChanged, ended: glideEnded))
    }

    /// The pill that is off the line: held under the finger, or on its way back to the line.
    private struct Held {
        let id: String
        /// The moving layout it was held in.
        let scale: DayDialScale
        /// Where its middle is while it is fully lifted, in degrees from the top.
        let center: Double
        /// The start it was let go at. Nil while it is still held.
        let start: Int?
    }

    /// Draws the dial at one step between its two layouts. SwiftUI animates `lift`, and this view
    /// is asked for each step on the way.
    private struct Face: View, Animatable {
        let dial: DayDial
        var lift: Double
        let held: Held?
        let move: DayDialMove?

        var animatableData: Double {
            get { lift }
            set { lift = newValue }
        }

        var body: some View {
            dial.face(lift: lift, held: held, move: move)
        }
    }

    /// The dial at `lift` between the resting layout (0) and the moving layout (1). Reads nothing
    /// but its arguments and the dial's inputs, so it can be drawn for any step.
    private func face(lift: Double, held: Held?, move: DayDialMove?) -> some View {
        let lift = held == nil ? 0 : max(0, min(1, lift))
        let all = arranged(held)
        let resting = restingScale(for: all)
        let dayScale = held.map { resting.blended(with: $0.scale, fraction: lift) } ?? resting
        // Off the line as soon as it starts to lift; the line runs on beneath it.
        let floating = lift > 0 ? all.first { $0.id == held?.id } : nil
        let shown = all.filter { $0.id != floating?.id }
        let lane0 = shown.filter { $0.lane == 0 }
        let lane1 = shown.filter { $0.lane != 0 }
        let lifted = floating.flatMap { item in held.map { lifted(item, held: $0, lift: lift, resting: resting) } }

        return ZStack {
            Group {
                if !bands.isEmpty {
                    ring(bandSlices(on: dayScale))
                }

                ring(lineSlices(lane0, on: dayScale, lift: lift))
                if lane0.contains(where: \.pill.isRunning) {
                    ring(fillSlices(lane0, on: dayScale, lift: lift))
                        .mask { elapsedMask(lane0, on: dayScale) }
                }

                if !lane1.isEmpty {
                    ring(laneSlices(lane1, on: dayScale, lift: lift))
                    if lane1.contains(where: \.pill.isRunning) {
                        ring(fillSlices(lane1, on: dayScale, lift: lift))
                            .mask { elapsedMask(lane1, on: dayScale) }
                    }
                }

                // The held pill floats over the line and takes its own color as it lifts, so it is
                // the one thing on the dial that is not a gray circle.
                if let floating, let lifted {
                    ring(spaced([(floating.id, lifted.from, lifted.to, lifted.half, pillStyle(floating.pill))], radius: lifted.radius))
                    ring(spaced([("lift-\(floating.id)", lifted.from, lifted.to, lifted.half, AnyShapeStyle(floating.pill.color.gradient))], radius: lifted.radius))
                        .opacity(lift)
                        .shadow(color: .black.opacity(0.28 * lift), radius: 6 * scale, y: 2 * scale)
                }

                ForEach(marks(shown, floating: floating, lifted: lifted, lift: lift, on: dayScale)) { mark in
                    Image(systemName: mark.symbol)
                        .font(.system(size: mark.size * scale, weight: .semibold))
                        .foregroundStyle(mark.color)
                        .position(point(degrees: mark.degrees, radius: mark.radius))
                }

                if showsHours {
                    ForEach([0, 6, 12, 18], id: \.self) { hour in
                        Text(Self.hourLabel(hour))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            .position(point(degrees: dayScale.angle(at: Double(hour * 60)), radius: Self.hourRadius))
                    }
                }
            }
            // Every step is already drawn where it belongs: nothing here animates by itself.
            .transaction { $0.animation = nil }
            .allowsHitTesting(false)

            center(move)
                .frame(width: 104 * scale)
        }
    }

    // MARK: Where each pill is

    private struct Placed: Identifiable {
        let pill: DayDialPill
        var start: Double
        var end: Double
        var lane: Int
        var id: String { pill.id }
    }

    private func placed(_ pills: [DayDialPill]) -> [Placed] {
        pills.map {
            Placed(pill: $0, start: Double($0.startMinute), end: Double($0.endMinute), lane: $0.lane == 0 ? 0 : 1)
        }
    }

    /// Every pill where it rests. A pill that was let go rests at the start it was let go at,
    /// whether or not the app has yet moved its task there.
    private func arranged(_ held: Held?) -> [Placed] {
        guard let held, let start = held.start, let index = pills.firstIndex(where: { $0.id == held.id }) else {
            return placed(pills)
        }
        var moved = pills
        moved[index].endMinute = start + moved[index].endMinute - moved[index].startMinute
        moved[index].startMinute = start
        return placed(moved.laidInLanes())
    }

    private func lineTasks(_ all: [Placed]) -> [(start: Double, end: Double)] {
        all.filter { $0.lane == 0 }.map { (start: $0.start, end: $0.end) }
    }

    private func restingScale(for all: [Placed]) -> DayDialScale {
        DayDialScale.resting(tasks: lineTasks(all))
    }

    /// Where the pill that is off the line is drawn at `lift`: from its place on the line (0) to a
    /// circle under the finger (1).
    private func lifted(_ item: Placed, held: Held, lift: Double, resting: DayDialScale) -> (from: Double, to: Double, radius: CGFloat, half: CGFloat) {
        let rest = span(of: item, on: resting)
        let from = max(0, min(360 - Self.heldDegrees, held.center - Self.heldDegrees / 2))
        let radius = laneRadius(of: item) + (Self.lineRadius - laneRadius(of: item)) * lift
        let half = half(of: item) + (14 - half(of: item)) * lift
        return (
            rest.from + (from - rest.from) * lift,
            rest.to + (from + Self.heldDegrees - rest.to) * lift,
            radius,
            min(half, Self.designRadius - radius)
        )
    }

    /// Half the thickness a pill is drawn at on its lane: full at rest (`lift` 0), and a small
    /// circle while another pill is held (`lift` 1), so that the line has the room.
    private func half(of item: Placed, lift: Double = 0) -> CGFloat {
        let rest: CGFloat = item.lane == 0 ? 12 : 9
        let small: CGFloat = item.lane == 0 ? 8 : 7
        return rest + (small - rest) * lift
    }

    /// A symbol on the dial: one for each pill.
    private struct Mark: Identifiable {
        let id: String
        let symbol: String
        let degrees: Double
        let radius: CGFloat
        let size: CGFloat
        let color: Color
    }

    private func marks(
        _ shown: [Placed],
        floating: Placed?,
        lifted: (from: Double, to: Double, radius: CGFloat, half: CGFloat)?,
        lift: Double,
        on dayScale: DayDialScale
    ) -> [Mark] {
        // Every pill carries its task's symbol, whatever has become of the task.
        var marks = shown.map { item in
            let span = span(of: item, on: dayScale)
            let size: CGFloat = item.lane == 0 ? 13 - 3 * lift : 11 - 2 * lift
            return Mark(
                id: item.id, symbol: item.pill.symbol, degrees: (span.from + span.to) / 2,
                radius: laneRadius(of: item), size: size, color: symbolColor(for: item.pill)
            )
        }
        if let floating, let lifted {
            marks.append(Mark(
                id: floating.id, symbol: floating.pill.symbol, degrees: (lifted.from + lifted.to) / 2,
                radius: lifted.radius, size: 13 + lift,
                color: lift > 0.5 ? floating.pill.onColor : symbolColor(for: floating.pill)
            ))
        }
        return marks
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
        // A mark with no width, or with a width that is not a number, is never handed to the chart.
        Chart(slices.filter { $0.degrees.isFinite && $0.degrees > 0.0001 }) { slice in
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
    ///
    /// A pill is never rounded more than its length allows. One shorter than its gaps and corners
    /// gives them up, down to a plain sliver; the chart cannot draw a rounded mark of no length.
    private func slice(_ id: String, from: Double, to: Double, radius: CGFloat, half: CGFloat, isLine: Bool = false, style: AnyShapeStyle) -> Slice {
        let degrees = max(0, to - from)
        let length = degrees / 180 * .pi * radius * scale
        let inset: CGFloat = isLine ? 0 : min(2, max(0, (length - 1) / 2))
        let corner: CGFloat = isLine ? 0 : min(half * scale, max(0, (length - 2 * inset) / 2))
        return Slice(
            id: id,
            degrees: degrees,
            inner: (radius - half) / (radius + half),
            outer: (radius + half) / Self.designRadius,
            corner: corner,
            inset: inset,
            style: style
        )
    }

    private func space(_ id: String, from: Double, to: Double) -> Slice {
        Slice(id: id, degrees: to - from, inner: 0.5, outer: 0.6, corner: 0, inset: 0, style: AnyShapeStyle(Color.clear))
    }

    /// Gray while the task is ahead, its own color once it is done, and its color muted with
    /// gray when its time has passed and it was not ticked.
    private func pillStyle(_ pill: DayDialPill) -> AnyShapeStyle {
        switch pill.state {
        case .done: AnyShapeStyle(pill.color.gradient)
        case .missed: AnyShapeStyle(waitingColor.mix(with: pill.color, by: 0.5))
        case .upcoming, .running: AnyShapeStyle(waitingColor)
        }
    }

    /// The line and the pills on it: the whole day, in order from midnight.
    private func lineSlices(_ lane: [Placed], on dayScale: DayDialScale, lift: Double) -> [Slice] {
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
                    radius: Self.lineRadius, half: lineHalf, isLine: true,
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
                half: half(of: item, lift: lift),
                style: pillStyle(item.pill)
            ))
            cursor = end
        }
        line(to: day)
        return slices
    }

    /// The outer lane: only the pills that run at the same time as another, and nothing between.
    private func laneSlices(_ lane: [Placed], on dayScale: DayDialScale, lift: Double) -> [Slice] {
        spaced(lane.map { item in
            let span = span(of: item, on: dayScale)
            return (item.id, span.from, span.to, half(of: item, lift: lift), pillStyle(item.pill))
        }, radius: Self.outerLaneRadius)
    }

    /// Each running pill again, whole and in its own color. `elapsedMask` shows only the part of
    /// it that is behind now, so the color keeps the pill's shape as it moves along it.
    private func fillSlices(_ lane: [Placed], on dayScale: DayDialScale, lift: Double) -> [Slice] {
        spaced(lane.filter(\.pill.isRunning).map { item in
            let span = span(of: item, on: dayScale)
            return ("fill-\(item.id)", span.from, span.to, half(of: item, lift: lift), AnyShapeStyle(item.pill.color.gradient))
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
        case .missed: PlannerTheme.inkPrimary
        case .upcoming: PlannerTheme.inkSecondary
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
        /// Where the pill started before it was picked up.
        let original: Int
        /// The moving layout, fixed for as long as the pill is held so that nothing shifts
        /// under the finger.
        let scale: DayDialScale
        /// Where the middle of the pill is, in degrees from the top.
        var center: Double
        /// Where the finger last was, in degrees from the top.
        var finger: Double
        /// How far the finger has travelled in all.
        var travelled = 0.0
    }

    /// The start the held pill would take if it were let go now.
    private func snapped(_ glide: Glide) -> Int {
        guard glide.travelled >= Self.leastTravelDegrees else { return glide.original }
        let latest = max(0, Self.minutesInDay - glide.length)
        let start = glide.scale.minute(at: glide.center) - glide.length / 2
        let settled = (start / Self.snapMinutes).rounded() * Self.snapMinutes
        return Int(max(0, min(latest, settled)))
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

    /// The pill at a place on the dial in the resting layout, with a little room round it.
    private func pillUnder(degrees: Double, radius: CGFloat) -> Placed? {
        let all = placed(pills)
        let resting = restingScale(for: all)
        return all
            .filter { item in
                let span = span(of: item, on: resting)
                return degrees >= span.from - 4 && degrees <= span.to + 4 && abs(radius - laneRadius(of: item)) <= 22
            }
            .min { abs(radius - laneRadius(of: $0)) < abs(radius - laneRadius(of: $1)) }
    }

    private func laneRadius(of item: Placed) -> CGFloat {
        item.lane == 0 ? Self.lineRadius : Self.outerLaneRadius
    }

    private func glideChanged(_ globalPoint: CGPoint) {
        guard !pressMissed else { return }
        let finger = polar(globalPoint)

        guard var current = glide else {
            // Picking up: find the pill under the finger in the resting layout. Not while the
            // last pill is still on its way back to the line.
            let all = placed(pills)
            let resting = restingScale(for: all)
            guard settle == nil, let item = pillUnder(degrees: finger.degrees, radius: finger.radius) else {
                pressMissed = true
                return
            }

            // The moving layout keeps this pill's time at the angle it is at now, so the pill
            // stays under the finger while every other task shrinks and the line stretches.
            let span = span(of: item, on: resting)
            let middle = (item.start + item.end) / 2
            let moving = DayDialScale.moving(
                tasks: lineTasks(all.filter { $0.id != item.id }),
                pin: (minute: middle, degrees: (span.from + span.to) / 2)
            )
            let picked = Glide(
                id: item.id,
                length: item.end - item.start,
                original: item.pill.startMinute,
                scale: moving,
                center: moving.angle(at: middle),
                finger: finger.degrees
            )
            AudioHapticEngine.shared.playPickupFeedback()
            glide = picked
            PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) { lift = 1 }
            return
        }

        // The finger's travel since the last reading, the short way round. The pill does not
        // pass midnight: it stops at the top on either side.
        var travel = finger.degrees - current.finger
        if travel > 180 { travel -= 360 }
        if travel < -180 { travel += 360 }
        let before = snapped(current)
        let earliest = current.scale.angle(at: current.length / 2)
        let latest = current.scale.angle(at: Self.minutesInDay - current.length / 2)
        current.finger = finger.degrees
        current.travelled += abs(travel)
        current.center = max(earliest, min(latest, current.center + travel))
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
        if start != current.original { onMove?(current.id, start) }
        // Letting go lays the day out again round where the pill landed. Until that is done the
        // pill is drawn at the start it was let go at.
        settle = Held(id: current.id, scale: current.scale, center: current.center, start: start)
        glide = nil
        withAnimation(
            reduceMotion ? .easeInOut(duration: 0.16) : PlannerMotion.gentle,
            completionCriteria: .logicallyComplete
        ) {
            lift = 0
        } completion: {
            settle = nil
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
