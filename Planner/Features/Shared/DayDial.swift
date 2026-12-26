import SwiftUI

/// One task on the day dial.
struct DayDialPill: Identifiable, Equatable {
    enum State: Equatable {
        /// Still ahead: plain gray.
        case upcoming
        /// Under way: its own color as far as `fraction` of its length, gray after that.
        case running(fraction: Double)
        /// Ticked: its own color, faded, as its row in the list.
        case done
        /// Wake Up or Bedtime once its time has come: its own color, but never ticked, since it is
        /// a moment of the day and not a task.
        case passed
        /// Over and not ticked: its own color in full, since it still waits.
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
    /// A calendar event: drawn like a task, but it stays where it is. A hold on it glides nothing.
    var isFixed = false
}

extension Array where Element == DayDialPill {
    /// Where each pill is, and nothing else: what to watch to know that the day has changed.
    var placements: [DayDialPill.Placement] {
        map { DayDialPill.Placement(id: $0.id, startMinute: $0.startMinute, endMinute: $0.endMinute) }
    }
}

extension DayDialPill {
    struct Placement: Hashable {
        let id: String
        let startMinute: Int
        let endMinute: Int
    }
}

/// A pill glided out past the circle is carried off it, to another day, All-day or the Inbox.
/// The dial only reports the finger: where the task lands is the app's business.
enum DayDialCarry: Equatable {
    case began(id: String, at: CGPoint)
    case moved(CGPoint)
    case ended
}

/// Something carried onto the dial from outside it (the +, or a task from the Inbox), and the
/// stretch it would take if it were let go now.
struct DayDialArrival: Equatable {
    var startMinute: Int
    var length: Int
    var color: Color
}

/// A task that is being glided round the dial, and where it has got to.
struct DayDialMove: Equatable {
    let id: String
    /// The start it would take if it were let go now, to the nearest five minutes.
    var startMinute: Int
}

/// The day as one thin line in a circle, midnight at the top, clockwise: 24 hours round one circle,
/// or on the 12-hour face (`DialFace`) the morning round an outer ring and the afternoon and evening
/// round an inner one. A task takes
/// the place of its stretch of line as a pill. Pills are gray until their task happens and take
/// its color as it does, which is also what shows where the day has got to: there is no marker
/// for now.
///
/// Every pill is a shape of its own, an arc with round ends, so SwiftUI moves it: its start, its
/// end, its thickness and its color go from one value to the next on a spring, and a spring can be
/// caught part of the way and sent somewhere else. Nothing here steps an animation by hand.
///
/// The circle is a true clock, the same every day. A task too short to show its length is a circle
/// on its own time. While a pill is held the others grow slimmer where they are, and the held pill
/// follows the finger round, on the 12-hour face past noon onto the inner ring.
///
/// Tasks that share time, or whose circles would touch, are on different lanes (see
/// `DayDialLayout`): the line, just outside it and just inside it. Each is drawn at its own time.
struct DayDial<Center: View>: View {
    var pills: [DayDialPill]
    var wakeMinute: Int
    var sleepMinute: Int
    var diameter: CGFloat
    var showsHours: Bool
    /// Called when a pill has been held, glided to a new time and let go. Without it, pills
    /// cannot be moved.
    var onMove: ((_ id: String, _ startMinute: Int) -> Void)?
    /// Called when a pill is tapped.
    var onTap: ((_ id: String) -> Void)?
    /// Called with true when a pill is picked up and false when it is let go.
    var onHold: ((Bool) -> Void)?
    /// Something carried onto the dial from outside it: where it would land is marked on the line.
    var arriving: DayDialArrival?
    /// Told when a glided pill is carried out past the circle, and of every move after that. Without
    /// it, a pill stays on the dial however far the finger goes.
    var onCarry: ((DayDialCarry) -> Void)?
    /// Places the pill could go, outlined with dashes behind the pills: the suggested times in Plan.
    var ghosts: [DayDialArrival]
    /// A pill settles on the nearest this many minutes when it is let go.
    var snapMinutes: Double
    /// The minute of the day it is now, on today only: a hand points at it from the middle.
    var now: Double?
    /// The face it is drawn with: the one chosen in Settings, unless it is given one.
    private let faceOverride: DialFace?
    private let center: (DayDialMove?) -> Center

    /// - Parameter center: What stands in the middle. It is given the pill being glided, if any,
    ///   so that it can say where the pill has got to.
    init(
        pills: [DayDialPill],
        wakeMinute: Int,
        sleepMinute: Int,
        diameter: CGFloat = 260,
        showsHours: Bool = true,
        onMove: ((_ id: String, _ startMinute: Int) -> Void)? = nil,
        onTap: ((_ id: String) -> Void)? = nil,
        onHold: ((Bool) -> Void)? = nil,
        arriving: DayDialArrival? = nil,
        onCarry: ((DayDialCarry) -> Void)? = nil,
        ghosts: [DayDialArrival] = [],
        snapMinutes: Double = 5,
        now: Double? = nil,
        face: DialFace? = nil,
        @ViewBuilder center: @escaping (DayDialMove?) -> Center
    ) {
        self.pills = pills
        self.wakeMinute = wakeMinute
        self.sleepMinute = sleepMinute
        self.diameter = diameter
        self.showsHours = showsHours
        self.onMove = onMove
        self.onTap = onTap
        self.onHold = onHold
        self.arriving = arriving
        self.onCarry = onCarry
        self.ghosts = ghosts
        self.snapMinutes = snapMinutes
        self.now = now
        self.faceOverride = face
        self.center = center
    }

    /// Read where it is drawn, so that a change in Settings redraws every dial.
    private var face: DialFace { faceOverride ?? AppPreferences.shared.dialFace }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @State private var glide: Glide?
    /// Where a pill was let go, until the app has moved its task there. If the app does not, the
    /// pill goes back to where it came from.
    @State private var landed: DayDialMove?
    /// A press that began where there is no pill: nothing moves until it ends.
    @State private var pressMissed = false
    /// The pill carried off the dial, if one is: it waits, faded, where it was.
    @State private var carrying: String?
    @State private var frame = CGRect.zero

    // The drawing is laid out for a dial 260 points across and scaled from there.
    private static var designRadius: CGFloat { 130 }
    private static var lineRadius: CGFloat { 97 }
    private static var outerLaneRadius: CGFloat { 121 }
    private static var innerLaneRadius: CGFloat { 75 }
    private static var hourRadius: CGFloat { 69 }
    private static var minutesInDay: Double { DayDialScale.minutesInDay }
    /// The pill that is held rides this far from the middle: on the outer lane, lifted off the
    /// line. There it hides neither the line nor the tasks on it, and the mark on the line shows
    /// where it would land. Riding on the line it hid the task it was passing; riding inside it
    /// sat on the hour numbers.
    private static var heldRadius: CGFloat { outerLaneRadius }
    /// How far out the finger must go, in the dial's design points, for a glided pill to come off
    /// the dial: clear of the held pill's outer edge, so a wobble while gliding never lifts it.
    private static var carryRadius: CGFloat { 152 }
    /// A press that is let go before the finger has travelled this far changes nothing.
    private static var leastTravelDegrees: Double { 1.5 }
    /// Color meets gray in a running pill over a soft band, as it did on the old timeline: at
    /// most this many degrees to each side of now, and at most 18% of the pill.
    private static var featherDegrees: Double { 13 }

    // The 12-hour face: two rings, each with a lane beside it on the side away from the other,
    // and the hours inside the inner ring.
    private static var twelveOuterLine: CGFloat { 100 }
    private static var twelveOuterLane: CGFloat { 121 }
    private static var twelveInnerLine: CGFloat { 75 }
    private static var twelveInnerLane: CGFloat { 53 }
    private static var twelveHourRadius: CGFloat { 52 }

    /// Where the line of a ring is.
    private func lineRadius(ring: Int) -> CGFloat {
        guard face == .twelve else { return Self.lineRadius }
        return ring == 0 ? Self.twelveOuterLine : Self.twelveInnerLine
    }

    private var scale: CGFloat { diameter / (Self.designRadius * 2) }
    /// The clear space between a pill and the line or the next pill: 2 points on a dial of any size.
    private var gap: CGFloat { 2 / max(scale, 0.01) }
    private var lineColor: Color { Color(.systemGray) }
    private var waitingColor: Color { Color(.systemGray3) }

    var body: some View {
        let all = arranged()
        let layout = self.layout(all)
        let dayScale = glide?.scale ?? layout.resting()
        let pieces = pieces(all, layout: layout, on: dayScale, glide: glide)

        ZStack {
            Group {
                line(pieces, on: dayScale)

                // The time now: a hand from the middle to the line, as on a clock. It runs beneath
                // the pills, so a task under way takes the hand into itself and keeps its symbol.
                if let now {
                    hand(at: now, on: dayScale)
                }

                // Where the held task would land: the stretch of line it would take, at its true
                // length. The pill itself is only a handle.
                if let glide, let held = pieces.first(where: \.isHeld) {
                    let start = Double(snapped(glide))
                    ForEach(stretches(from: start, to: start + glide.length, on: dayScale), id: \.ring) { stretch in
                        DayDialArc(from: stretch.from, to: stretch.to, radius: lineRadius(ring: stretch.ring) * scale)
                            .stroke(held.pill.color, style: StrokeStyle(lineWidth: 8 * scale, lineCap: .round))
                    }
                    .transition(.opacity)
                }

                // Where something carried in would land, marked the same way as a held pill's.
                if glide == nil, let arriving {
                    let start = Double(arriving.startMinute)
                    ForEach(stretches(from: start, to: start + Double(arriving.length), on: dayScale), id: \.ring) { stretch in
                        DayDialArc(from: stretch.from, to: stretch.to, radius: lineRadius(ring: stretch.ring) * scale)
                            .stroke(arriving.color, style: StrokeStyle(lineWidth: 8 * scale, lineCap: .round))
                    }
                    .transition(.opacity)
                }

                ForEach(ghosts, id: \.startMinute) { ghost in
                    outline(ghost, on: dayScale)
                }

                ForEach(pieces) { piece in
                    pill(piece)
                        .opacity(piece.pill.id == carrying ? 0.3 : 1)
                        .zIndex(piece.isHeld ? 1 : 0)
                }

                if showsHours, face == .twelve {
                    ForEach(clockHours(clearOf: pieces).filter { !handCovers(degrees: Double($0) * 30, on: dayScale) }, id: \.self) { hour in
                        Text(hour == 0 ? "12" : String(hour))
                            .font(.caption2)
                            .monospacedDigit()
                            .railTextSize()
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            .modifier(DayDialPlace(degrees: Double(hour) * 30, radius: Self.twelveHourRadius * scale))
                            .transition(.opacity)
                    }
                } else if showsHours {
                    ForEach(hours(on: dayScale, clearOf: pieces).filter { !handCovers(degrees: dayScale.angle(at: Double($0 * 60)), on: dayScale) }, id: \.self) { hour in
                        Text(Self.hourLabel(hour))
                            .font(.caption2)
                            .monospacedDigit()
                            // The ring has a fixed room for them: they stop growing where it ends.
                            .railTextSize()
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            .modifier(DayDialPlace(degrees: dayScale.angle(at: Double(hour * 60)), radius: Self.hourRadius * scale))
                            .transition(.opacity)
                    }
                }
            }
            .allowsHitTesting(false)

            // What the middle says changes at once: words that fade through each other cannot
            // be read, and the time is changing under the finger anyway.
            center(glide.map { DayDialMove(id: $0.id, startMinute: snapped($0)) })
                // The middle is a fixed circle too; the list below says the same in full size.
                .railTextSize()
                // Inside the inner ring of a 12-hour face there is less room.
                .frame(width: (face == .twelve ? 80 : 104) * scale)
                .transaction { $0.animation = nil }
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .onTapGesture(coordinateSpace: .global) { point in
            let finger = polar(point)
            if let piece = pillUnder(degrees: finger.degrees, radius: finger.radius) { onTap?(piece.pill.id) }
        }
        .modifier(GlideGesture(isOn: onMove != nil, changed: glideChanged, ended: glideEnded))
        // The app has moved the task: the pills now say so themselves.
        // Only where the pills are: their colours are rebuilt on every redraw and never compare
        // equal, so watching the whole pill threw away a landing the moment the day redrew.
        .onChange(of: pills.placements) { landed = nil }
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
        var id: String { pill.id }
    }

    /// Every pill where it rests. A pill that was let go rests at the start it was let go at,
    /// whether or not the app has yet moved its task there.
    private func arranged() -> [Placed] {
        pills.map { pill in
            var start = pill.startMinute
            var end = pill.endMinute
            if let landed, landed.id == pill.id {
                end = landed.startMinute + end - start
                start = landed.startMinute
            }
            return Placed(pill: pill, start: Double(start), end: Double(max(end, start + 1)))
        }
    }

    private func layout(_ all: [Placed]) -> DayDialLayout {
        DayDialLayout(tasks: all.map { DayDialLayout.Task(id: $0.id, start: $0.start, end: $0.end) }, face: face)
    }

    /// The stretches of line from one minute to another: one, or two across noon on a 12-hour
    /// face, each with its ring and its angles on that ring.
    private func stretches(from start: Double, to end: Double, on dayScale: DayDialScale) -> [(ring: Int, from: Double, to: Double)] {
        let from = dayScale.angle(startingAt: start)
        let to = dayScale.angle(at: end)
        guard dayScale.fullTurn > 360 else { return [(0, from, to)] }
        if from < 360, to > 360 { return [(0, from, 360), (1, 0, to - 360)] }
        return from >= 360 ? [(1, from - 360, to - 360)] : [(0, from, to)]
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
        /// 0 the line, 1 outside it, 2 inside it.
        var lane: Int
        var isHeld = false
        /// How far round the finger has carried it since it was picked up, in degrees.
        var carried = 0.0
        var symbolScale: CGFloat = 1
        /// 0, or 1 for the inner ring of a 12-hour face.
        var ring = 0
        /// A task across noon on a 12-hour face is drawn in two parts.
        var part = 0
        var id: String { part == 0 ? pill.id : "\(pill.id)#\(part)" }
    }

    private func radius(ring: Int, lane: Int) -> CGFloat {
        if face == .twelve {
            if ring == 0 { return lane == DayDialLayout.line ? Self.twelveOuterLine : Self.twelveOuterLane }
            return lane == DayDialLayout.line ? Self.twelveInnerLine : Self.twelveInnerLane
        }
        switch lane {
        case DayDialLayout.line: return Self.lineRadius
        case DayDialLayout.inner: return Self.innerLaneRadius
        default: return Self.outerLaneRadius
        }
    }

    /// Half a pill's thickness: full at rest, and smaller while another pill is held.
    private func half(lane: Int, moving: Bool) -> CGFloat {
        if face == .twelve {
            // Slimmer than on one circle: the two rings share the room.
            return lane == DayDialLayout.line ? (moving ? 8 : 11) : (moving ? 6 : 7.5)
        }
        return switch lane {
        case DayDialLayout.line: moving ? 8 : 12
        // A little slimmer than the outer lane: on the smaller circle, neighbors would touch.
        case DayDialLayout.inner: moving ? 6 : 7
        default: moving ? 7 : 9
        }
    }

    private func symbolSize(lane: Int) -> CGFloat {
        if face == .twelve { return lane == DayDialLayout.line ? 12 : 9.5 }
        return switch lane {
        case DayDialLayout.line: 13
        case DayDialLayout.inner: 10
        default: 11
        }
    }

    private func pieces(_ all: [Placed], layout: DayDialLayout, on dayScale: DayDialScale, glide: Glide?) -> [Piece] {
        let isMoving = glide != nil
        let pills = Dictionary(all.map { ($0.id, $0.pill) }, uniquingKeysWith: { first, _ in first })

        var pieces = layout.pieces(on: dayScale, without: glide?.id).compactMap { placed -> Piece? in
            guard let pill = pills[placed.id] else { return nil }
            return Piece(
                pill: pill,
                from: placed.from,
                to: placed.to,
                radius: radius(ring: placed.ring, lane: placed.lane),
                half: half(lane: placed.lane, moving: isMoving),
                lane: placed.lane,
                symbolScale: isMoving ? (placed.lane == DayDialLayout.line ? 10 / 13 : 0.82) : 1,
                ring: placed.ring,
                part: placed.part
            )
        }

        if let glide, let pill = pills[glide.id] {
            // The held pill is a circle that rides beside the line, on the side away from the
            // middle (inside the inner ring of a 12-hour face), whichever lane it came from, so it
            // hides neither the line nor the tasks on it. It is drawn where the finger has
            // carried it; on a 12-hour face, past noon it is on the inner ring.
            let lane = layout.drawnLane(of: glide.id)
            let ring = glide.center >= 360 ? 1 : 0
            let along = glide.center - Double(ring) * 360
            let riding = face == .twelve ? radius(ring: ring, lane: DayDialLayout.outer) : Self.heldRadius
            let half: CGFloat = face == .twelve ? 12 : 13
            let reach = Double((half + gap) / riding) * 180 / .pi
            pieces.append(Piece(
                pill: pill,
                from: along - reach,
                to: along + reach,
                radius: riding,
                half: half,
                lane: lane,
                isHeld: true,
                symbolScale: 14 / symbolSize(lane: lane),
                ring: ring
            ))
        }
        return pieces
    }

    /// The hours that are numbered: every third, where there is room for the number. Midnight,
    /// noon, 6 and 18 are placed first; one that would crowd another, or sit under a pill on the
    /// inner lane, is left out.
    private func hours(on dayScale: DayDialScale, clearOf pieces: [Piece]) -> [Int] {
        let room = Self.hourLabel(0).count > 2 ? 26.0 : 15.0
        let inner = pieces.filter { $0.lane == DayDialLayout.inner && !$0.isHeld }
        var kept: [Int] = []
        for hour in [0, 12, 6, 18, 3, 9, 15, 21] {
            let degrees = dayScale.angle(at: Double(hour * 60))
            let crowded = kept.contains { other in
                let apart = abs(dayScale.angle(at: Double(other * 60)) - degrees)
                return min(apart, 360 - apart) < room
            }
            // Midnight is at both ends of the circle.
            let covered = inner.contains { piece in
                [degrees, degrees + 360, degrees - 360].contains { $0 > piece.from - 7 && $0 < piece.to + 7 }
            }
            if !crowded && !covered { kept.append(hour) }
        }
        return kept.sorted()
    }

    /// The hours numbered inside the inner ring of a 12-hour face: 12, 3, 6 and 9, where no task
    /// on the lane inside the inner ring covers them.
    private func clockHours(clearOf pieces: [Piece]) -> [Int] {
        let inside = pieces.filter { $0.ring == 1 && $0.lane != DayDialLayout.line && !$0.isHeld }
        return [0, 3, 6, 9].filter { hour in
            let degrees = Double(hour) * 30
            return !inside.contains { piece in
                [degrees, degrees + 360].contains { $0 > piece.from - 12 && $0 < piece.to + 12 }
            }
        }
    }

    // MARK: Drawing

    /// Where the middle's words end and the hand begins, in design points from the middle.
    private var handInnerRadius: CGFloat { face == .twelve ? 44 : 58 }

    /// Whether the hand passes over an hour number at `degrees` on the outer ring's turn.
    private func handCovers(degrees: Double, on dayScale: DayDialScale) -> Bool {
        guard let now else { return false }
        let ring = face.ring(ofMinute: now)
        // On a 12-hour face the numbers sit inside the inner ring, which every hand crosses.
        let at = dayScale.angle(at: now) - Double(ring) * 360
        let apart = abs(at - degrees).truncatingRemainder(dividingBy: 360)
        return min(apart, 360 - apart) < 9
    }

    /// A thin hand in the app's colour from the edge of the middle's words to the line, ending in
    /// a ring on the line at the minute it is now.
    private func hand(at now: Double, on dayScale: DayDialScale) -> some View {
        let ring = face.ring(ofMinute: now)
        let degrees = dayScale.angle(at: now) - Double(ring) * 360
        let outer = lineRadius(ring: ring) * scale
        let inner = handInnerRadius * scale
        let radians = (degrees - 90) * .pi / 180
        let middle = CGPoint(x: diameter / 2, y: diameter / 2)
        func at(_ radius: CGFloat) -> CGPoint {
            CGPoint(x: middle.x + radius * CGFloat(cos(radians)), y: middle.y + radius * CGFloat(sin(radians)))
        }
        let tip = at(outer)
        let knob = max(4.5, 5 * scale)
        return ZStack {
            Path { path in
                path.move(to: at(inner))
                path.addLine(to: at(outer - knob))
            }
            .stroke(PlannerTheme.liveIndicator, style: StrokeStyle(lineWidth: max(2, 2.2 * scale), lineCap: .round))
            Circle()
                .fill(PlannerTheme.paperCanvas)
                .overlay(Circle().stroke(PlannerTheme.liveIndicator, lineWidth: max(2, 2.4 * scale)))
                .frame(width: knob * 2, height: knob * 2)
                .position(tip)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }

    /// On a day with far more tasks than the circle has room for, a pill has less than half the
    /// room it needs to be a circle. Circles would lie over each other and their symbols could not
    /// be read, so such a pill is drawn as a plain slice of the ring, without its symbol.
    private func isSliver(_ piece: Piece) -> Bool {
        guard !piece.isHeld else { return false }
        let circle = Double((piece.half + gap) / piece.radius) * 2 * 180 / .pi
        return piece.to - piece.from < circle * 0.45
    }

    /// The middle line of a pill. Its round ends reach half its thickness further at each end,
    /// which is what makes the briefest pill a circle.
    private func arc(_ piece: Piece) -> DayDialArc {
        if isSliver(piece) {
            // A slice with square ends, and a hair of space each side of it.
            let space = min((piece.to - piece.from) * 0.15, Double(gap / 2 / piece.radius) * 180 / .pi)
            return DayDialArc(from: piece.from + space, to: piece.to - space, radius: piece.radius * scale)
        }
        return capped(from: piece.from, to: piece.to, radius: piece.radius, half: piece.half)
    }

    /// The middle line of a round-ended pill over a stretch, shortened by its ends.
    private func capped(from start: Double, to end: Double, radius: CGFloat, half: CGFloat) -> DayDialArc {
        let cap = Double((half + gap) / radius) * 180 / .pi
        let middle = (start + end) / 2
        let from = min(middle, start + cap)
        let to = max(middle, end - cap)
        // Never quite a point: a line of no length at all is not always drawn, round ends or not.
        let least = Double(0.6 / max(radius * scale, 1)) * 180 / .pi
        return DayDialArc(from: from, to: max(to, from + least), radius: radius * scale)
    }

    /// The line of the day: fainter through the night, and cleared a little way round each pill
    /// that sits on it.
    private func line(_ pieces: [Piece], on dayScale: DayDialScale) -> some View {
        return ZStack {
            ForEach(lineStretches(), id: \.from) { stretch in
                let ring = face.ring(ofMinute: stretch.from)
                let turn = Double(ring) * 360
                // The line always runs to the top, even past a task that ends at midnight and has
                // shrunk back from it.
                DayDialArc(
                    from: dayScale.angle(at: stretch.from) - turn,
                    to: stretch.toTop ? 360 : dayScale.angle(at: stretch.to) - turn,
                    radius: lineRadius(ring: ring) * scale
                )
                .stroke(lineColor.opacity(isNight((stretch.from + stretch.to) / 2) ? 0.35 : 1), style: StrokeStyle(lineWidth: 3))
            }

            // A bead at every hour, larger every third, so the clock can be read without the
            // numbers. One that would touch a pill is left out.
            if showsHours {
                let onLine = pieces.filter { $0.lane == DayDialLayout.line && !$0.isHeld }
                ForEach(0..<24, id: \.self) { hour in
                    let ring = face.ring(ofMinute: Double(hour * 60))
                    let degrees = dayScale.angle(at: Double(hour * 60)) - Double(ring) * 360
                    let size: CGFloat = hour % 3 == 0 ? 6 : 4
                    Circle()
                        .fill(lineColor.opacity(isNight(Double(hour * 60)) ? 0.5 : 1))
                        .frame(width: size, height: size)
                        .modifier(DayDialPlace(degrees: degrees, radius: lineRadius(ring: ring) * scale))
                        .opacity(onLine.contains { $0.ring == ring && degrees > $0.from - 3 && degrees < $0.to + 3 } ? 0 : 1)
                }
            }

            // The pill that is held floats above the line, which runs on beneath it.
            ForEach(pieces.filter { $0.lane == DayDialLayout.line }) { piece in
                arc(piece)
                    .stroke(
                        Color.black.opacity(piece.isHeld ? 0 : 1),
                        style: StrokeStyle(lineWidth: (piece.half + gap) * 2 * scale, lineCap: isSliver(piece) ? .butt : .round)
                    )
                    .blendMode(.destinationOut)
            }
        }
        .compositingGroup()
    }

    /// The pieces the line is drawn in: cut where the night begins and ends, and on a 12-hour face
    /// at noon as well, where it goes from the outer ring to the inner one. `toTop` marks a piece
    /// that runs to the top of its ring.
    private func lineStretches() -> [(from: Double, to: Double, toTop: Bool)] {
        var cuts: Set<Double> = [0, Double(wakeMinute % 1440), Double(sleepMinute % 1440), Self.minutesInDay]
        if face == .twelve { cuts.insert(720) }
        let sorted = cuts.sorted()
        return zip(sorted, sorted.dropFirst()).map { from, to in
            (from, to, to >= Self.minutesInDay || (face == .twelve && to == 720))
        }
    }

    /// How much of its own color a pill shows over the gray: none while its task is ahead, all of
    /// it once its time has come, and half once it is ticked, as the list fades a done row.
    private func colorAmount(_ state: DayDialPill.State) -> Double {
        switch state {
        case .missed, .passed, .running: 1
        case .done: 0.5
        case .upcoming: 0
        }
    }

    private func pill(_ piece: Piece) -> some View {
        let pill = piece.pill
        let shape = arc(piece)
        let sliver = isSliver(piece)
        let style = StrokeStyle(lineWidth: piece.half * 2 * scale, lineCap: sliver ? .butt : .round)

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
                .font(.system(size: symbolSize(lane: piece.lane) * scale, weight: .semibold))
                .foregroundStyle(symbolColor(for: piece))
                .overlay(alignment: .topTrailing) {
                    if showsDoneBadge(piece) {
                        doneBadge(pill, size: symbolSize(lane: piece.lane) * scale)
                    }
                }
                .opacity(sliver ? 0 : 1)
                .scaleEffect(piece.symbolScale)
                // Turned back by as much as the pill is carried round, so that it stays upright.
                .rotationEffect(.degrees(-piece.carried))
                .modifier(DayDialPlace(degrees: (piece.from + piece.to) / 2, radius: piece.radius * scale))
        }
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(piece.carried))
        .shadow(color: .black.opacity(piece.isHeld ? 0.3 : 0), radius: 7 * scale, y: 3 * scale)
    }

    /// A pill's outline in dashes, on the line, at a time it could go.
    private func outline(_ ghost: DayDialArrival, on dayScale: DayDialScale) -> some View {
        let start = Double(ghost.startMinute)
        return ForEach(stretches(from: start, to: start + Double(max(1, ghost.length)), on: dayScale), id: \.ring) { stretch in
            let radius = lineRadius(ring: stretch.ring)
            let half = half(lane: DayDialLayout.line, moving: false)
            let shape = DayDialOutline(
                arc: capped(from: stretch.from, to: stretch.to, radius: radius, half: half),
                width: half * 2 * scale
            )
            shape.fill(PlannerTheme.paperCanvas)
            shape.stroke(ghost.color, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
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

    /// With Differentiate Without Color on, a done pill keeps its own symbol and wears a small
    /// tick beside it, so done and missed (both in colour, one paler) differ in shape too, and the
    /// task can still be told by its symbol. Wake Up and Bedtime are never done, only passed.
    private func showsDoneBadge(_ piece: Piece) -> Bool {
        guard differentiateWithoutColor, !piece.isHeld, case .done = piece.pill.state else { return false }
        return true
    }

    /// A tick in a small disc of the symbol's colour, ringed in the pill's own colour so it stands
    /// clear of the symbol it sits on.
    private func doneBadge(_ pill: DayDialPill, size: CGFloat) -> some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: size * 0.62, weight: .bold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(pill.color, pill.onColor)
            .background(Circle().fill(pill.color).padding(-1.5))
            .offset(x: size * 0.5, y: -size * 0.45)
            .accessibilityHidden(true)
    }

    private func symbolColor(for piece: Piece) -> Color {
        if piece.isHeld { return piece.pill.onColor }
        switch piece.pill.state {
        case .missed, .passed: return piece.pill.onColor
        case .running(let fraction): return fraction > 0.5 ? piece.pill.onColor : PlannerTheme.inkSecondary
        // Fades with its pill, and still reads on it (over 3:1).
        case .done: return PlannerTheme.inkPrimary.opacity(0.85)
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
        /// The face's scale, so that minutes and angles are read the same way for as long as the
        /// pill is held. On the 12-hour face it runs to 720 degrees: past 360 is the inner ring.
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
        let settled = (start / snapMinutes).rounded() * snapMinutes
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
        let all = arranged()
        let layout = self.layout(all)
        return pieces(all, layout: layout, on: layout.resting(), glide: nil)
            .filter { degrees >= $0.from - 4 && degrees <= $0.to + 4 && abs(radius - $0.radius) <= 22 }
            .min { abs(radius - $0.radius) < abs(radius - $1.radius) }
    }

    private func glideChanged(_ globalPoint: CGPoint) {
        guard !pressMissed else { return }
        if carrying != nil {
            onCarry?(.moved(globalPoint))
            return
        }
        let finger = polar(globalPoint)

        // Glided out well past the outer lane: the task is lifted off the dial and carried. The
        // pill goes back to rest, faded, and the app draws the carried task by the finger.
        if let current = glide, let onCarry, finger.radius > Self.carryRadius {
            carrying = current.id
            PlannerMotion.run(PlannerMotion.settle, reduceMotion: reduceMotion) { glide = nil }
            onCarry(.began(id: current.id, at: globalPoint))
            return
        }

        guard var current = glide else {
            // Picking up: find the pill under the finger as the day rests.
            let all = arranged()
            guard
                let piece = pillUnder(degrees: finger.degrees, radius: finger.radius),
                let item = all.first(where: { $0.id == piece.pill.id }),
                pills.first(where: { $0.id == piece.pill.id })?.isFixed != true
            else {
                pressMissed = true
                return
            }

            // Every other task grows slimmer where it is. The pill starts from its own middle.
            let middle = (item.start + item.end) / 2
            let moving = self.layout(all).resting()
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
            onHold?(true)
            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) { glide = picked }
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
        if carrying != nil {
            onCarry?(.ended)
            onHold?(false)
            withAnimation(PlannerMotion.quick) { carrying = nil }
            return
        }
        guard let current = glide else { return }
        onHold?(false)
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

/// The edge of a pill, for drawing only its outline.
private struct DayDialOutline: Shape {
    let arc: DayDialArc
    let width: CGFloat

    func path(in rect: CGRect) -> Path {
        arc.path(in: rect).strokedPath(StrokeStyle(lineWidth: width, lineCap: .round))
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
