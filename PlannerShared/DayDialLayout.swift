import Foundation

/// How the day is laid round the dial: the person's choice in Settings, read by every dial in the
/// app and by the widget.
///
/// - `day24`: a clock of 24 hours, midnight at the top and noon at the bottom, every day the same.
/// - `twelve`: a clock face of 12 hours, turned twice. The first turn, midnight to noon, is the
///   outer ring; the second, noon to midnight, the inner ring.
/// - `stretched`: the first dial, which drew tasks larger than true and squeezed empty hours. It
///   is no longer offered.
///
/// On a true clock a short task is shorter than a pill is thick. It is drawn as a circle on its own
/// time, and a task whose circle would touch another's goes on the next lane, as tasks that share
/// time do.
nonisolated enum DialFace: String, CaseIterable, Sendable {
    case day24 = "24h"
    case twelve = "12h"
    case stretched

    static let storageKey = "dialFace"

    /// The face chosen in Settings, as the widget reads it.
    static var stored: DialFace {
        DialFace(rawValue: SharedContainer.sharedDefaults.string(forKey: storageKey) ?? "")
            .flatMap { choices.contains($0) ? $0 : nil } ?? .day24
    }

    /// The two faces there is a choice of.
    static let choices: [DialFace] = [.day24, .twelve]

    var isClock: Bool { self != .stretched }

    /// How many times round the day goes: once, or twice for the 12-hour face.
    var turns: Int { self == .twelve ? 2 : 1 }

    /// Lanes on each ring: the line and two beside it, or on the 12-hour face the line and one,
    /// outside the outer ring and inside the inner one.
    var laneCount: Int { self == .twelve ? 2 : 3 }

    /// The least stretch of its ring a task on the line is drawn in, in degrees: enough for a
    /// circle as wide as the pill is thick. The inner ring is smaller, so it needs more degrees.
    func leastDegrees(ring: Int) -> Double {
        self == .twelve ? (ring == 0 ? 15 : 20) : 16
    }

    /// A finger nearer the middle than this share of the dial's radius is on the inner ring.
    static let ringBoundaryShare = 87.5 / 130

    /// The ring a minute of the day is on.
    func ring(ofMinute minute: Double) -> Int {
        self == .twelve && minute >= 720 ? 1 : 0
    }
}

/// How the day is laid round the circle. Midnight is always at the top and the order of the day
/// never changes, but the circle is not an honest clock: on one, a 15-minute task is about 6 points
/// of line, too small to see, to carry a symbol or to hold. There are two layouts.
///
/// - `resting`: how the day is shown. Every task is drawn larger than true, and none is given
///   less of the circle than it needs to be a circle with its symbol in it. Long empty stretches
///   such as the night are squeezed to pay for it.
/// - `moving`: how it is shown while one task is held. Every other task shrinks where it is to a
///   small circle and the line on each side of it takes the room that frees, so that a small move
///   in time is a comfortable move of the finger. Nothing travels round the circle.
///
/// One rule holds in both: a minute of the day has one place on the circle. A task is drawn from
/// the place of its start to the place of its end, whichever lane it is on, so tasks that share
/// time share that stretch of the circle and nothing is drawn at a time that is not its own.
struct DayDialScale {
    static let minutesInDay = 1440.0

    /// Something that needs room on the circle: a task, from its start to its end in minutes
    /// after midnight, and the least stretch of the circle it can be drawn in, in degrees. The
    /// least is in degrees because everything on the dial grows and shrinks together, so the same
    /// angle is a circle on a dial of any size.
    struct Span: Equatable {
        var start: Double
        var end: Double
        var least: Double
    }

    private struct Stretch {
        let from: Double
        let to: Double
        let angleFrom: Double
        let angleTo: Double
    }

    private let stretches: [Stretch]

    private init(stretches: [Stretch]) {
        self.stretches = stretches
    }

    // MARK: At rest

    /// The layout the day is shown in.
    /// - Parameters:
    ///   - spans: Every task, whether or not it shares its time with another.
    ///   - taskBoost: How much larger than true time with a task in it is drawn, before the
    ///     circle is closed.
    ///   - fullFreeMinutes: An empty stretch is drawn at its true size up to this length.
    ///   - squeezedShare: The share of its true size the rest of a longer empty stretch is drawn at.
    ///   - mostHeldDegrees: On a day too full for every task to have its least, the leasts give
    ///     way together so that they never take more of the circle than this. There is always
    ///     line left between tasks.
    static func resting(
        spans: [Span],
        taskBoost: Double = 1.25,
        fullFreeMinutes: Double = 120,
        squeezedShare: Double = 0.4,
        mostHeldDegrees: Double = 252
    ) -> DayDialScale {
        let spans = tidied(spans)
        let cuts = cuts(spans, from: 0, to: minutesInDay)
        let lengths = zip(cuts, cuts.dropFirst()).map { $1 - $0 }
        let ranges = spans.map { range(of: $0, in: cuts) }

        var taken = [Bool](repeating: false, count: lengths.count)
        for range in ranges {
            for index in range { taken[index] = true }
        }
        var rooms: [Double] = []
        for index in lengths.indices {
            let length = lengths[index]
            rooms.append(
                taken[index]
                    ? length * taskBoost
                    : min(length, fullFreeMinutes) + max(0, length - fullFreeMinutes) * squeezedShare
            )
        }

        // What the leasts alone would take. If that is too much of the circle, they all give way.
        var leasts = spans.map(\.least)
        let nothing = [Double](repeating: 0, count: lengths.count)
        let leastInAll = raised(nothing, lengths: lengths, ranges: ranges, leasts: leasts).reduce(0, +)
        if leastInAll > mostHeldDegrees {
            leasts = leasts.map { $0 * mostHeldDegrees / leastInAll }
        }

        // Everything is drawn at one size of degrees to the minute, except that a task which
        // would come out shorter than its least is held at it. The size is whichever closes the
        // circle: found by halving, because holding one task changes the room left for the rest.
        let roomInAll = rooms.reduce(0, +)
        guard roomInAll > 0 else { return DayDialScale(stretches: []) }
        var low = 0.0
        var high = 360 / roomInAll
        for _ in 0..<60 {
            let middle = (low + high) / 2
            let widths = raised(rooms.map { $0 * middle }, lengths: lengths, ranges: ranges, leasts: leasts)
            if widths.reduce(0, +) < 360 {
                low = middle
            } else {
                high = middle
            }
        }
        let widths = raised(rooms.map { $0 * high }, lengths: lengths, ranges: ranges, leasts: leasts)
        let total = widths.reduce(0, +)
        guard total > 0 else { return DayDialScale(stretches: []) }

        var stretches: [Stretch] = []
        var angle = 0.0
        for index in widths.indices {
            let next = index == widths.count - 1 ? 360 : angle + widths[index] / total * 360
            stretches.append(Stretch(from: cuts[index], to: cuts[index + 1], angleFrom: angle, angleTo: next))
            angle = next
        }
        return DayDialScale(stretches: stretches)
    }

    /// The layout for a day whose tasks never share time: each is given at least
    /// `leastTaskDegrees`, enough for a pill on the line as long as it is thick.
    static func resting(tasks: [(start: Double, end: Double)], leastTaskDegrees: Double = 16) -> DayDialScale {
        resting(spans: tasks.map { Span(start: $0.start, end: $0.end, least: leastTaskDegrees) })
    }

    // MARK: A true clock

    /// The day at one size all round: once round the circle, or twice for a 12-hour face, where
    /// angles past 360 are on the inner ring.
    static func clock(_ face: DialFace) -> DayDialScale {
        DayDialScale(stretches: [Stretch(from: 0, to: minutesInDay, angleFrom: 0, angleTo: 360 * Double(face.turns))])
    }

    /// 360, or 720 for a scale that goes round twice.
    var fullTurn: Double { stretches.last?.angleTo ?? 360 }

    /// The minute of the day under a finger: its angle, and how far it is from the middle as a share
    /// of the dial's radius, which says which ring it is on when there are two.
    func minute(atDegrees degrees: Double, distanceShare: Double) -> Double {
        let inner = fullTurn > 360 && distanceShare < DialFace.ringBoundaryShare
        return minute(at: degrees + (inner ? 360 : 0))
    }

    // MARK: While one task is held

    /// The layout while one task is held: `spans` are all the others, with the least each needs
    /// as a small circle.
    ///
    /// Nothing travels. Tasks that share time are one group. Each group shrinks round its own
    /// middle to the least that still holds every task in it, and the line on each side takes the
    /// room it gives up.
    /// - Parameters:
    ///   - resting: The layout the day was shown in when the task was picked up, that task included.
    ///   - pin: A minute of the day that stays at the angle it had at rest: the middle of the held
    ///     task, so that the task does not shift under the finger. Inside another task it is ignored.
    static func moving(from resting: DayDialScale, spans: [Span], pin: Double? = nil) -> DayDialScale {
        let spans = tidied(spans).sorted { $0.start != $1.start ? $0.start < $1.start : $0.end < $1.end }
        var points: [(minute: Double, angle: Double)] = [(0, 0)]

        func add(_ minute: Double, _ angle: Double) {
            guard let last = points.last, minute >= last.minute else { return }
            points.append((minute, max(last.angle, min(360, angle))))
        }
        func addPin(before minute: Double) {
            guard let pin, let last = points.last, pin > last.minute, pin < minute else { return }
            add(pin, resting.angle(at: pin))
        }

        var index = 0
        while index < spans.count {
            // One group: this task and every task that starts before the group has ended.
            var group = [spans[index]]
            let start = spans[index].start
            var end = spans[index].end
            index += 1
            while index < spans.count, spans[index].start < end {
                group.append(spans[index])
                end = max(end, spans[index].end)
                index += 1
            }

            addPin(before: start)
            let cuts = cuts(group, from: start, to: end)
            let lengths = zip(cuts, cuts.dropFirst()).map { $1 - $0 }
            let widths = raised(
                [Double](repeating: 0, count: lengths.count),
                lengths: lengths,
                ranges: group.map { range(of: $0, in: cuts) },
                leasts: group.map(\.least)
            )
            let from = resting.angle(at: start)
            let to = resting.angle(at: end)
            let wanted = widths.reduce(0, +)
            // Never larger than it was at rest.
            let fit = wanted > to - from && wanted > 0 ? (to - from) / wanted : 1
            var angle = (from + to - wanted * fit) / 2
            add(start, angle)
            for (offset, width) in widths.enumerated() {
                angle += width * fit
                add(cuts[offset + 1], angle)
            }
        }
        addPin(before: minutesInDay)
        add(minutesInDay, 360)

        return DayDialScale(stretches: zip(points, points.dropFirst()).map { from, to in
            Stretch(from: from.minute, to: to.minute, angleFrom: from.angle, angleTo: to.angle)
        })
    }

    /// The moving layout for a day whose tasks never share time.
    static func moving(
        from resting: DayDialScale,
        tasks: [(start: Double, end: Double)],
        compactDegrees: Double = 11,
        pin: Double? = nil
    ) -> DayDialScale {
        moving(
            from: resting,
            spans: tasks.map { Span(start: $0.start, end: $0.end, least: compactDegrees) },
            pin: pin
        )
    }

    // MARK: The arithmetic both layouts share

    /// Spans kept inside the day and never empty.
    private static func tidied(_ spans: [Span]) -> [Span] {
        spans.map { span in
            let start = max(0, min(minutesInDay - 1, span.start))
            let end = max(start + 1, min(minutesInDay, span.end))
            return Span(start: start, end: end, least: max(0, span.least))
        }
    }

    /// Every minute between `from` and `to` at which a task starts or ends, in order, with the
    /// two ends themselves. Between one and the next, the same tasks are under way throughout.
    private static func cuts(_ spans: [Span], from: Double, to: Double) -> [Double] {
        var all: Set<Double> = [from, to]
        for span in spans {
            all.insert(max(from, min(to, span.start)))
            all.insert(max(from, min(to, span.end)))
        }
        return all.sorted()
    }

    /// Which of the stretches between `cuts` a span covers.
    private static func range(of span: Span, in cuts: [Double]) -> Range<Int> {
        let low = cuts.firstIndex { $0 >= span.start } ?? 0
        let high = cuts.firstIndex { $0 >= span.end } ?? cuts.count - 1
        return low..<max(low, high)
    }

    /// The widths with every task given at least its least: a task that falls short has the
    /// stretches it covers widened, each in proportion, until it does not. The briefest tasks are
    /// seen to first, since widening them widens the longer tasks they sit in.
    private static func raised(
        _ widths: [Double],
        lengths: [Double],
        ranges: [Range<Int>],
        leasts: [Double]
    ) -> [Double] {
        var widths = widths
        func minutes(_ index: Int) -> Double { ranges[index].reduce(0) { $0 + lengths[$1] } }
        let order = ranges.indices.sorted { first, second in
            let a = minutes(first)
            let b = minutes(second)
            if a != b { return a < b }
            if ranges[first].lowerBound != ranges[second].lowerBound {
                return ranges[first].lowerBound < ranges[second].lowerBound
            }
            return first < second
        }
        for index in order {
            let range = ranges[index]
            guard !range.isEmpty else { continue }
            let width = range.reduce(0) { $0 + widths[$1] }
            guard width < leasts[index] else { continue }
            if width > 0.000_001 {
                let grow = leasts[index] / width
                for stretch in range { widths[stretch] *= grow }
            } else {
                let length = minutes(index)
                for stretch in range {
                    widths[stretch] = length > 0
                        ? leasts[index] * lengths[stretch] / length
                        : leasts[index] / Double(range.count)
                }
            }
        }
        return widths
    }

    // MARK: Reading it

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
        let angle = max(0, min(fullTurn, angle))
        guard let stretch = stretches.first(where: { angle <= $0.angleTo }) ?? stretches.last else {
            return angle / 360 * Self.minutesInDay
        }
        let share = stretch.angleTo > stretch.angleFrom ? (angle - stretch.angleFrom) / (stretch.angleTo - stretch.angleFrom) : 0
        return stretch.from + (stretch.to - stretch.from) * share
    }
}

/// Where each task of a day goes on the dial: which lane, and which stretch of the circle.
///
/// Tasks that share time cannot share a place, so they go on different lanes, as a calendar puts
/// them in different columns. The first is on the line, the second just outside it, the third just
/// inside it. Each is drawn from the place of its own start to the place of its own end, so a
/// task inside a longer one sits over the part of it that it shares.
///
/// There is room for three lanes. A fourth task at the same time, and any after it, stands on the
/// outer lane beside whatever is already there: the tasks that meet on that lane divide the time
/// they cover between them, in the order they start. Every task is always drawn.
struct DayDialLayout {
    struct Task: Equatable {
        let id: String
        /// Minutes after midnight.
        var start: Double
        var end: Double
    }

    struct Piece: Equatable, Identifiable {
        let id: String
        /// 0 is the line, 1 the lane outside it, 2 the lane inside it.
        var lane: Int
        /// The stretch of the circle it has, in degrees clockwise from the top.
        var from: Double
        var to: Double
        /// It stands beside other tasks on the outer lane, and so is not drawn at its exact time.
        var sharesLane = false
        /// 0 the outer ring, 1 the inner ring of a 12-hour face. Its angles are on its own ring.
        var ring = 0
        /// A task that runs across noon on a 12-hour face is in two parts, one on each ring.
        var part = 0
        /// Tells the parts of one task apart, where the pieces are listed for drawing.
        var key: String { part == 0 ? id : "\(id)#\(part)" }
    }

    static let line = 0
    static let outer = 1
    static let inner = 2

    /// The least stretch of the circle a pill is given: on the line, enough to be as long as it
    /// is thick. Off the line it is the same for both lanes, so that two tasks of the same length
    /// at the same time are the same size; the inner lane is a smaller circle, where a pill at
    /// its least is drawn a little over its ends.
    static func least(lane: Int, moving: Bool) -> Double {
        if lane == line { return moving ? 11 : 16 }
        return moving ? 8.5 : 10.5
    }

    /// The tasks in the order they are laid: by start, then the longer first, then by name, so
    /// that the same day is always laid out the same way whatever order it came in. Of tasks that
    /// start together the longest keeps the line, and the briefer ones sit over it.
    let tasks: [Task]
    /// The lane each task was dealt, from 0 up. Lanes past the last are drawn on the outer lane.
    let lanes: [String: Int]
    let face: DialFace

    /// - Parameter face: On a true clock, a task too short to be drawn at its length is laid out
    ///   as the circle it is drawn as, round its middle, so that one that would touch it is
    ///   dealt the next lane.
    init(tasks: [Task], face: DialFace) {
        self.face = face
        let tasks = face.isClock ? tasks.map { Self.drawn($0, on: face) } : tasks
        let sorted = tasks.sorted { first, second in
            if first.start != second.start { return first.start < second.start }
            if first.end != second.end { return first.end > second.end }
            return first.id < second.id
        }
        var ends: [Double] = []
        var lanes: [String: Int] = [:]
        for task in sorted {
            // The first lane that is free when the task starts.
            if let free = ends.firstIndex(where: { $0 <= task.start }) {
                ends[free] = task.end
                lanes[task.id] = free
            } else {
                lanes[task.id] = ends.count
                ends.append(task.end)
            }
        }
        self.tasks = sorted
        self.lanes = lanes
    }

    /// The stretch a task is drawn over on a true clock: its own, or if that is shorter than a
    /// pill is thick, a circle's worth round its middle, kept inside its ring.
    private static func drawn(_ task: Task, on face: DialFace) -> Task {
        let ring = face.ring(ofMinute: task.start)
        let least = face.leastDegrees(ring: ring) * DayDialScale.minutesInDay / (360 * Double(face.turns))
        guard task.end - task.start < least else { return task }
        let middle = (task.start + task.end) / 2
        var start = middle - least / 2
        var end = middle + least / 2
        let low = face == .twelve ? Double(ring) * 720 : 0
        let high = face == .twelve ? low + 720 : DayDialScale.minutesInDay
        if start < low {
            end += low - start
            start = low
        }
        if end > high {
            start -= end - high
            end = high
        }
        return Task(id: task.id, start: start, end: end)
    }

    /// The lane a task is drawn on.
    func drawnLane(of id: String) -> Int {
        let lane = lanes[id] ?? Self.line
        return lane >= face.laneCount ? Self.outer : lane
    }

    /// The groups of tasks that have to stand beside each other on the outer lane: each has a
    /// task that was dealt a fourth lane or later, and every outer task it shares time with.
    private func crowds(without held: String?) -> [[Task]] {
        let outer = tasks.filter { $0.id != held && drawnLane(of: $0.id) == Self.outer }
        var groups: [[Task]] = []
        var end = -1.0
        for task in outer {
            if task.start < end, !groups.isEmpty {
                groups[groups.count - 1].append(task)
                end = max(end, task.end)
            } else {
                groups.append([task])
                end = task.end
            }
        }
        return groups.filter { $0.count > 1 }
    }

    /// What the scale has to make room for: every task, and every crowd on the outer lane as one.
    func spans(moving: Bool, without held: String? = nil) -> [DayDialScale.Span] {
        var spans = tasks.filter { $0.id != held }.map { task in
            DayDialScale.Span(start: task.start, end: task.end, least: Self.least(lane: drawnLane(of: task.id), moving: moving))
        }
        for crowd in crowds(without: held) {
            spans.append(DayDialScale.Span(
                start: crowd.map(\.start).min() ?? 0,
                end: crowd.map(\.end).max() ?? 0,
                least: Double(crowd.count) * Self.least(lane: Self.outer, moving: moving)
            ))
        }
        return spans
    }

    /// The layout the day is shown in.
    func resting() -> DayDialScale {
        face.isClock ? .clock(face) : DayDialScale.resting(spans: spans(moving: false))
    }

    /// The layout while the task `held` is held. Every other task stays on the lane it had. On a
    /// true clock nothing moves: the others only grow slimmer.
    func moving(from resting: DayDialScale, holding held: String) -> DayDialScale {
        if face.isClock { return resting }
        let task = tasks.first { $0.id == held }
        // A task on the line keeps its place under the finger. One on another lane sits over a
        // task that is about to shrink, so it cannot.
        let pin = task.flatMap { lanes[$0.id] == Self.line ? ($0.start + $0.end) / 2 : nil }
        return DayDialScale.moving(from: resting, spans: spans(moving: true, without: held), pin: pin)
    }

    /// Where every task but `held` is drawn on `scale`, in the order they are laid.
    func pieces(on scale: DayDialScale, without held: String? = nil) -> [Piece] {
        var shared: [String: (from: Double, to: Double)] = [:]
        for crowd in crowds(without: held) {
            let from = scale.angle(startingAt: crowd.map(\.start).min() ?? 0)
            let to = scale.angle(at: crowd.map(\.end).max() ?? 0)
            let each = (to - from) / Double(crowd.count)
            for (place, task) in crowd.enumerated() {
                shared[task.id] = (from + each * Double(place), from + each * Double(place + 1))
            }
        }
        let whole = tasks.filter { $0.id != held }.map { task in
            if let place = shared[task.id] {
                return Piece(id: task.id, lane: Self.outer, from: place.from, to: place.to, sharesLane: true)
            }
            return Piece(
                id: task.id,
                lane: drawnLane(of: task.id),
                from: scale.angle(startingAt: task.start),
                to: scale.angle(at: task.end)
            )
        }
        guard scale.fullTurn > 360 else { return whole }
        // Two rings: angles past 360 are on the inner ring, and a task across noon is in two parts.
        return whole.flatMap { piece -> [Piece] in
            if piece.from < 360, piece.to > 360 {
                var morning = piece
                morning.to = 360
                var afternoon = piece
                afternoon.from = 0
                afternoon.to = piece.to - 360
                afternoon.ring = 1
                afternoon.part = 1
                return [morning, afternoon]
            }
            guard piece.from >= 360 else { return [piece] }
            var inner = piece
            inner.from -= 360
            inner.to -= 360
            inner.ring = 1
            return [inner]
        }
    }
}
