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
    /// Puts each pill that runs at the same time as an earlier one on the outer lane. Of two that
    /// start together, the briefer keeps the line. The order never depends on the order the pills
    /// came in, so the same day is always laid out the same way.
    func laidInLanes() -> [DayDialPill] {
        var lineEnd = 0
        return sorted {
            ($0.startMinute, $0.endMinute, $0.id) < ($1.startMinute, $1.endMinute, $1.id)
        }.map { pill in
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
/// - `moving`: how it is shown while one task is held. Every other task shrinks where it is to a
///   small circle and the line on each side of it takes the room that frees, so that a small move
///   in time is a comfortable move of the finger. Nothing travels round the circle.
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
        /// How many other tasks run at the same time as this one and are drawn above it.
        var riders = 0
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
    ///   - riders: For each task, how many others run at the same time and are drawn above it on
    ///     the outer lane. A task is given room for all of them to stand side by side.
    ///   - leastTaskDegrees: The least stretch of the circle a task is given: enough for a pill as
    ///     long as it is thick. It is given in degrees because everything on the dial grows and
    ///     shrinks together, so the same angle is a circle on a dial of any size.
    ///   - riderDegrees: The room one pill on the outer lane needs.
    ///   - taskBoost: How much larger than true a task is drawn, before the circle is closed.
    ///   - fullFreeMinutes: An empty stretch is drawn at its true size up to this length.
    ///   - squeezedShare: The share of its true size the rest of a longer empty stretch is drawn at.
    static func resting(
        tasks: [(start: Double, end: Double)],
        riders: [Int] = [],
        leastTaskDegrees: Double = 16,
        riderDegrees: Double = 10.5,
        taskBoost: Double = 1.25,
        fullFreeMinutes: Double = 120,
        squeezedShare: Double = 0.4
    ) -> DayDialScale {
        let parts = parts(tasks, riders: riders)
        let rooms = parts.map { part in
            part.isTask
                ? part.length * taskBoost
                : squeezed(part.length, fullFreeMinutes: fullFreeMinutes, squeezedShare: squeezedShare)
        }
        // On a day too full for it, the least gives way: tasks at their least never take more
        // than seven tenths of the circle, so there is always line between them.
        let wanted = parts.map { $0.isTask ? max(leastTaskDegrees, riderDegrees * Double($0.riders)) : 0 }
        let wantedInAll = wanted.reduce(0, +)
        let give = wantedInAll > 252 ? 252 / wantedInAll : 1
        let leasts = wanted.map { $0 * give }

        // Tasks that would come out shorter than their least are held at it, and everything else
        // shares what is left. Holding some can leave others short, so it is done until none is.
        var held: Set<Int> = []
        var unit = 0.0
        while true {
            let room = rooms.indices.filter { !held.contains($0) }.reduce(0) { $0 + rooms[$1] }
            guard room > 0 else {
                unit = 0
                break
            }
            unit = (360 - held.reduce(0) { $0 + leasts[$1] }) / room
            let short = rooms.indices.filter { parts[$0].isTask && !held.contains($0) && rooms[$0] * unit < leasts[$0] }
            if short.isEmpty { break }
            held.formUnion(short)
        }

        let widths = rooms.indices.map { held.contains($0) ? leasts[$0] : rooms[$0] * unit }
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

    /// The layout while one task is held: `tasks` are all the others on the line.
    ///
    /// Nothing travels. Every other task shrinks round its own middle to a small circle, and the
    /// line on each side of it takes the room it gives up.
    /// - Parameters:
    ///   - resting: The layout the day was shown in when the task was picked up, that task included.
    ///   - compactDegrees: How much of the circle each other task keeps, whatever its length.
    ///   - pin: A minute of the day that stays at the angle it had at rest: the middle of the held
    ///     task, so that the task does not shift under the finger. Inside another task it is ignored.
    static func moving(
        from resting: DayDialScale,
        tasks: [(start: Double, end: Double)],
        riders: [Int] = [],
        compactDegrees: Double = 11,
        riderDegrees: Double = 8.5,
        pin: Double? = nil
    ) -> DayDialScale {
        var points: [(minute: Double, angle: Double)] = [(0, 0)]

        func add(_ minute: Double, _ angle: Double) {
            guard let last = points.last, minute >= last.minute else { return }
            points.append((minute, max(last.angle, min(360, angle))))
        }
        func addPin(before minute: Double) {
            guard let pin, let last = points.last, pin > last.minute, pin < minute else { return }
            add(pin, resting.angle(at: pin))
        }

        for part in parts(tasks, riders: riders) where part.isTask {
            addPin(before: part.from)
            let from = resting.angle(at: part.from)
            let to = resting.angle(at: part.to)
            // Small, but still wide enough for the tasks that stand above it.
            let width = min(max(compactDegrees, riderDegrees * Double(part.riders)), to - from)
            add(part.from, (from + to - width) / 2)
            add(part.to, (from + to + width) / 2)
        }
        addPin(before: minutesInDay)
        add(minutesInDay, 360)

        return DayDialScale(stretches: zip(points, points.dropFirst()).map { from, to in
            Stretch(from: from.minute, to: to.minute, angleFrom: from.angle, angleTo: to.angle)
        })
    }

    /// The day cut into tasks and the empty time between them, in order from midnight.
    private static func parts(_ tasks: [(start: Double, end: Double)], riders: [Int] = []) -> [Part] {
        var parts: [Part] = []
        var cursor = 0.0
        for (index, task) in tasks.enumerated().sorted(by: { $0.element.start < $1.element.start }) {
            let start = max(cursor, min(minutesInDay, task.start))
            let end = min(minutesInDay, task.end)
            guard end > start else { continue }
            if start > cursor { parts.append(Part(from: cursor, to: start, isTask: false)) }
            parts.append(Part(from: start, to: end, isTask: true, riders: index < riders.count ? riders[index] : 0))
            cursor = end
        }
        if cursor < minutesInDay { parts.append(Part(from: cursor, to: minutesInDay, isTask: false)) }
        return parts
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

    /// The angle at which something that starts at `minute` begins. Where two tasks meet with a
    /// gap of line drawn between them, the later one begins after the gap, not before it.
    func angle(startingAt minute: Double) -> Double {
        let minute = max(0, min(Self.minutesInDay, minute))
        guard let stretch = stretches.first(where: { minute < $0.to }) ?? stretches.last else {
            return minute / Self.minutesInDay * 360
        }
        let share = stretch.to > stretch.from ? (minute - stretch.from) / (stretch.to - stretch.from) : 1
        return stretch.angleFrom + (stretch.angleTo - stretch.angleFrom) * max(0, min(1, share))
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
/// Every pill is a shape of its own, an arc with round ends, so SwiftUI moves it: its start, its
/// end, its thickness and its color go from one value to the next on a spring, and a spring can be
/// caught part of the way and sent somewhere else. Nothing here steps an animation by hand.
///
/// The circle is not an honest clock (see `DayDialScale`). At rest, tasks are drawn large and long
/// empty stretches are squeezed. While a pill is held, every other task shrinks where it is to a
/// small circle and the line takes the room; when it is let go, the day is laid out again round
/// where it landed.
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
    /// Where a pill was let go, until the app has moved its task there. If the app does not, the
    /// pill goes back to where it came from.
    @State private var landed: DayDialMove?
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
    /// The pill that is held rides this far from the middle: on the outer lane, lifted off the
    /// line. There it hides neither the line nor the tasks on it, and the mark on the line shows
    /// where it would land. Riding on the line it hid the task it was passing; riding inside it
    /// sat on the hour numbers.
    private static var heldRadius: CGFloat { outerLaneRadius }
    /// A press that is let go before the finger has travelled this far changes nothing.
    private static var leastTravelDegrees: Double { 1.5 }
    /// A pill on the outer lane is never shorter than this: a circle, as on the line.
    private static var outerFloorDegrees: Double { 10.5 }
    /// Color meets gray in a running pill over a soft band, as it did on the old timeline: at
    /// most this many degrees to each side of now, and at most 18% of the pill.
    private static var featherDegrees: Double { 13 }
    /// A pill settles on the nearest five minutes when it is let go.
    private static var snapMinutes: Double { 5 }

    private var scale: CGFloat { diameter / (Self.designRadius * 2) }
    /// The clear space between a pill and the line or the next pill: 2 points on a dial of any size.
    private var gap: CGFloat { 2 / max(scale, 0.01) }
    private var lineColor: Color { Color(.systemGray) }
    private var waitingColor: Color { Color(.systemGray3) }

    var body: some View {
        let all = arranged()
        let dayScale = glide?.scale ?? restingScale(for: all)
        let pieces = pieces(all, glide: glide)

        ZStack {
            Group {
                ForEach(bands) { band in
                    DayDialArc(
                        from: dayScale.angle(at: Double(band.startMinute)),
                        to: dayScale.angle(at: Double(band.endMinute)),
                        radius: Self.bandRadius * scale
                    )
                    .stroke(band.color, style: StrokeStyle(lineWidth: 4 * scale, lineCap: .round))
                }

                line(pieces, on: dayScale)

                // Where the held task would land: the stretch of line it would take, at its true
                // length. The pill itself is only a handle.
                if let glide, let held = pieces.first(where: \.isHeld) {
                    let start = Double(snapped(glide))
                    DayDialArc(
                        from: dayScale.angle(startingAt: start),
                        to: dayScale.angle(at: start + glide.length),
                        radius: Self.lineRadius * scale
                    )
                    .stroke(held.pill.color, style: StrokeStyle(lineWidth: 8 * scale, lineCap: .round))
                    .transition(.opacity)
                }

                ForEach(pieces) { piece in
                    pill(piece)
                        .zIndex(piece.isHeld ? 1 : 0)
                }

                if showsHours {
                    ForEach([0, 6, 12, 18], id: \.self) { hour in
                        Text(Self.hourLabel(hour))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            .modifier(DayDialPlace(degrees: dayScale.angle(at: Double(hour * 60)), radius: Self.hourRadius * scale))
                    }
                }
            }
            .allowsHitTesting(false)

            // What the middle says changes at once: words that fade through each other cannot
            // be read, and the time is changing under the finger anyway.
            center(glide.map { DayDialMove(id: $0.id, startMinute: snapped($0)) })
                .frame(width: 104 * scale)
                .transaction { $0.animation = nil }
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .onTapGesture(coordinateSpace: .global) { point in
            let finger = polar(point)
            if let piece = pillUnder(degrees: finger.degrees, radius: finger.radius) { onTap?(piece.id) }
        }
        .modifier(GlideGesture(isOn: onMove != nil, changed: glideChanged, ended: glideEnded))
        // The app has moved the task: the pills now say so themselves.
        .onChange(of: pills) { landed = nil }
        .task(id: landed) {
            // The app did not take the move: the pill goes back to where it came from.
            guard landed != nil else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            PlannerMotion.run(PlannerMotion.settle, reduceMotion: reduceMotion) { landed = nil }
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

    /// Every pill where it rests. A pill that was let go rests at the start it was let go at,
    /// whether or not the app has yet moved its task there.
    private func arranged() -> [Placed] {
        var pills = pills
        if let landed, let index = pills.firstIndex(where: { $0.id == landed.id }) {
            pills[index].endMinute = landed.startMinute + pills[index].endMinute - pills[index].startMinute
            pills[index].startMinute = landed.startMinute
            pills = pills.laidInLanes()
        }
        return pills.map {
            Placed(pill: $0, start: Double($0.startMinute), end: Double($0.endMinute), lane: $0.lane == 0 ? 0 : 1)
        }
    }

    /// The tasks on the line, and for each how many others run at the same time and stand above
    /// it on the outer lane.
    private func line(_ all: [Placed]) -> (tasks: [(start: Double, end: Double)], riders: [Int]) {
        let onLine = all.filter { $0.lane == 0 }
        let outer = all.filter { $0.lane != 0 }
        return (
            onLine.map { (start: $0.start, end: $0.end) },
            onLine.map { host in outer.filter { $0.start >= host.start && $0.start < host.end }.count }
        )
    }

    private func restingScale(for all: [Placed]) -> DayDialScale {
        let line = line(all)
        return DayDialScale.resting(tasks: line.tasks, riders: line.riders)
    }

    /// A pill as it is drawn: where on the circle, how far out and how thick. Lengths are for a
    /// dial 260 points across.
    private struct Piece: Identifiable {
        let pill: DayDialPill
        /// The stretch of the circle it has, in degrees from the top, gaps included.
        var from: Double
        var to: Double
        var radius: CGFloat
        var half: CGFloat
        var lane: Int
        var isHeld = false
        /// How far round the finger has carried it since it was picked up, in degrees.
        var carried = 0.0
        var symbolScale: CGFloat = 1
        var id: String { pill.id }
    }

    private func pieces(_ all: [Placed], glide: Glide?) -> [Piece] {
        let dayScale = glide?.scale ?? restingScale(for: all)
        let isMoving = glide != nil
        var pieces: [Piece] = []
        /// The pill before this one on the outer lane.
        var lastOuter: Int?

        for item in all.sorted(by: { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }) {
            let onLine = item.lane == 0
            if let glide, glide.id == item.id {
                // The held pill is a circle that rides just outside the line, whichever lane it
                // came from, so it hides neither the line nor the tasks on it. The finger turns it
                // round the dial from where it was picked up.
                let half: CGFloat = 13
                let reach = Double((half + gap) / Self.heldRadius) * 180 / .pi
                pieces.append(Piece(
                    pill: item.pill,
                    from: glide.origin - reach,
                    to: glide.origin + reach,
                    radius: Self.heldRadius,
                    half: half,
                    lane: item.lane,
                    isHeld: true,
                    carried: glide.center - glide.origin,
                    symbolScale: onLine ? 14 / 13 : 14 / 11
                ))
                continue
            }

            var from = dayScale.angle(startingAt: item.start)
            var to = dayScale.angle(at: item.end)
            if !onLine {
                let floor = isMoving ? 8.5 : Self.outerFloorDegrees
                if to - from < floor {
                    from = min(max(0, (from + to - floor) / 2), 360 - floor)
                    to = from + floor
                }
                // Outer pills that share time stand side by side. The earlier one gives up its
                // tail, down to a circle, and the later one starts where it ends: none hides
                // another, and none is cut shorter than a circle.
                if let last = lastOuter, from < pieces[last].to {
                    pieces[last].to = max(pieces[last].from + floor, from)
                    from = pieces[last].to
                    to = max(to, from + floor)
                }
                lastOuter = pieces.count
            }
            pieces.append(Piece(
                pill: item.pill,
                from: from,
                to: to,
                radius: onLine ? Self.lineRadius : Self.outerLaneRadius,
                // Full at rest, and a small circle while another pill is held.
                half: onLine ? (isMoving ? 8 : 12) : (isMoving ? 7 : 9),
                lane: item.lane,
                symbolScale: isMoving ? (onLine ? 10 / 13 : 9 / 11) : 1
            ))
        }
        return pieces
    }

    // MARK: Drawing

    /// The middle line of a pill. Its round ends reach half its thickness further at each end,
    /// which is what makes the briefest pill a circle.
    private func arc(_ piece: Piece) -> DayDialArc {
        let cap = Double((piece.half + gap) / piece.radius) * 180 / .pi
        let middle = (piece.from + piece.to) / 2
        let from = min(middle, piece.from + cap)
        let to = max(middle, piece.to - cap)
        // Never quite a point: a line of no length at all is not always drawn, round ends or not.
        let least = Double(0.6 / max(piece.radius * scale, 1)) * 180 / .pi
        return DayDialArc(from: from, to: max(to, from + least), radius: piece.radius * scale)
    }

    /// The line of the day: fainter through the night, and cleared a little way round each pill
    /// that sits on it.
    private func line(_ pieces: [Piece], on dayScale: DayDialScale) -> some View {
        let cuts = [0, Double(wakeMinute % 1440), Double(sleepMinute % 1440), Self.minutesInDay].sorted()

        return ZStack {
            ForEach(0..<3, id: \.self) { index in
                let from = cuts[index]
                let to = cuts[index + 1]
                DayDialArc(from: dayScale.angle(at: from), to: dayScale.angle(at: to), radius: Self.lineRadius * scale)
                    .stroke(lineColor.opacity(isNight((from + to) / 2) ? 0.35 : 1), style: StrokeStyle(lineWidth: 3))
            }

            // The pill that is held floats above the line, which runs on beneath it.
            ForEach(pieces.filter { $0.lane == 0 }) { piece in
                arc(piece)
                    .stroke(
                        Color.black.opacity(piece.isHeld ? 0 : 1),
                        style: StrokeStyle(lineWidth: (piece.half + gap) * 2 * scale, lineCap: .round)
                    )
                    .blendMode(.destinationOut)
            }
        }
        .compositingGroup()
    }

    /// How much of its own color a pill shows over the gray: none while its task is ahead, all of
    /// it once the task is done, and half when its time has passed and it was not ticked.
    private func colorAmount(_ state: DayDialPill.State) -> Double {
        switch state {
        case .done, .running: 1
        case .missed: 0.5
        case .upcoming: 0
        }
    }

    private func pill(_ piece: Piece) -> some View {
        let pill = piece.pill
        let shape = arc(piece)
        let style = StrokeStyle(lineWidth: piece.half * 2 * scale, lineCap: .round)

        return ZStack {
            shape.stroke(waitingColor, style: style)

            if case .running(let fraction) = pill.state, !piece.isHeld {
                shape.stroke(pill.color, style: style)
                    .mask { elapsed(piece, fraction: fraction) }
            } else {
                shape.stroke(pill.color, style: style)
                    .opacity(piece.isHeld ? 1 : colorAmount(pill.state))
            }

            Image(systemName: pill.symbol)
                .font(.system(size: (piece.lane == 0 ? 13 : 11) * scale, weight: .semibold))
                .foregroundStyle(symbolColor(for: piece))
                .scaleEffect(piece.symbolScale)
                // Turned back by as much as the pill is carried round, so that it stays upright.
                .rotationEffect(.degrees(-piece.carried))
                .modifier(DayDialPlace(degrees: (piece.from + piece.to) / 2, radius: piece.radius * scale))
        }
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(piece.carried))
        .shadow(color: .black.opacity(piece.isHeld ? 0.3 : 0), radius: 7 * scale, y: 3 * scale)
    }

    /// Shows a running pill's color from its start as far as now, fading out over a soft band
    /// round now instead of stopping at an edge.
    private func elapsed(_ piece: Piece, fraction: Double) -> some View {
        let inset = Double(gap / piece.radius) * 180 / .pi
        let start = piece.from + inset
        let end = max(start, piece.to - inset)
        let now = start + (end - start) * max(0, min(1, fraction))
        let feather = min(Self.featherDegrees, (end - start) * 0.18)
        let radius = piece.radius * scale

        return DayDialArc(from: piece.from - 20, to: now, radius: radius)
            .stroke(Color.black, style: StrokeStyle(lineWidth: (piece.half * 2 + 60) * scale))
            .blur(radius: feather / 180 * .pi * radius / 2)
    }

    private func isNight(_ minute: Double) -> Bool {
        let wake = Double(wakeMinute % 1440)
        let sleep = Double(sleepMinute % 1440)
        if wake == sleep { return false }
        if wake < sleep { return minute < wake || minute >= sleep }
        return minute >= sleep && minute < wake
    }

    private func symbolColor(for piece: Piece) -> Color {
        if piece.isHeld { return piece.pill.onColor }
        switch piece.pill.state {
        case .done: return piece.pill.onColor
        case .running(let fraction): return fraction > 0.5 ? piece.pill.onColor : PlannerTheme.inkSecondary
        case .missed: return PlannerTheme.inkPrimary
        case .upcoming: return PlannerTheme.inkSecondary
        }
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
        /// Where the middle of the pill was when it was picked up, in degrees from the top.
        let origin: Double
        /// Where the middle of the pill is now.
        var center: Double
        /// Where the finger last was.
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

    /// The pill at a place on the dial as it rests, with a little room round it.
    private func pillUnder(degrees: Double, radius: CGFloat) -> Piece? {
        pieces(arranged(), glide: nil)
            .filter { degrees >= $0.from - 4 && degrees <= $0.to + 4 && abs(radius - $0.radius) <= 22 }
            .min { abs(radius - $0.radius) < abs(radius - $1.radius) }
    }

    private func glideChanged(_ globalPoint: CGPoint) {
        guard !pressMissed else { return }
        let finger = polar(globalPoint)

        guard var current = glide else {
            // Picking up: find the pill under the finger as the day rests.
            let all = arranged()
            guard
                let piece = pillUnder(degrees: finger.degrees, radius: finger.radius),
                let item = all.first(where: { $0.id == piece.id })
            else {
                pressMissed = true
                return
            }

            // Every other task shrinks where it is. The middle of this one keeps its angle, so
            // the pill stays under the finger.
            let middle = (item.start + item.end) / 2
            let others = line(all.filter { $0.id != item.id })
            let moving = DayDialScale.moving(
                from: restingScale(for: all),
                tasks: others.tasks,
                riders: others.riders,
                pin: item.lane == 0 ? middle : nil
            )
            let origin = moving.angle(at: middle)
            let picked = Glide(
                id: item.id,
                length: item.end - item.start,
                original: Int(item.start),
                scale: moving,
                origin: origin,
                center: origin,
                finger: finger.degrees
            )
            AudioHapticEngine.shared.playPickupFeedback()
            PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) { glide = picked }
            return
        }

        // The finger's travel since the last reading, the short way round. The pill does not
        // pass midnight: it stops at the top on either side. It follows the finger directly,
        // with no animation between the two.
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
        let move = start != current.original ? DayDialMove(id: current.id, startMinute: start) : nil
        // Letting go lays the day out again round where the pill landed, in one movement. The app
        // is told once the pill has come to rest: saving the task and reordering what is on
        // screen in the same instant made the movement stumble as it began.
        withAnimation(
            reduceMotion ? .easeInOut(duration: 0.16) : PlannerMotion.settle,
            completionCriteria: .logicallyComplete
        ) {
            glide = nil
            if let move { landed = move }
        } completion: {
            // Not if it has been picked up and let go somewhere else in the meantime.
            if let move, landed == move { onMove?(move.id, move.startMinute) }
        }
    }
}

/// A stretch of a circle round the middle of its frame, from one angle to another in degrees
/// clockwise from the top. SwiftUI moves it from one stretch to another by itself.
private struct DayDialArc: Shape {
    var from: Double
    var to: Double
    var radius: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, CGFloat> {
        get { AnimatablePair(AnimatablePair(from, to), radius) }
        set {
            from = newValue.first.first
            to = newValue.first.second
            radius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard to > from, radius > 0 else { return path }
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: radius,
            startAngle: .degrees(from - 90),
            endAngle: .degrees(to - 90),
            clockwise: false
        )
        return path
    }
}

/// Moves a view from the middle of the dial out to a place on it. Between two places it goes
/// round the circle, not straight across it.
private struct DayDialPlace: GeometryEffect {
    var degrees: Double
    var radius: CGFloat

    var animatableData: AnimatablePair<Double, CGFloat> {
        get { AnimatablePair(degrees, radius) }
        set {
            degrees = newValue.first
            radius = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let angle = degrees / 180 * .pi
        return ProjectionTransform(CGAffineTransform(translationX: radius * sin(angle), y: -radius * cos(angle)))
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
