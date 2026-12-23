import Foundation

/// How the day is laid round the dial: the person's choice in Settings, read by every dial in the
/// app and by the widget. Both are true clocks, the same every day.
///
/// - `day24`: 24 hours on one circle, midnight at the top and noon at the bottom.
/// - `twelve`: a clock face of 12 hours, turned twice. The first turn, midnight to noon, is the
///   outer ring; the second, noon to midnight, the inner ring.
///
/// On a true clock a short task is shorter than a pill is thick. It is drawn as a circle on its own
/// time, and a task whose circle would touch another's goes on the next lane, as tasks that share
/// time do.
nonisolated enum DialFace: String, CaseIterable, Sendable {
    case day24 = "24h"
    case twelve = "12h"

    static let storageKey = "dialFace"

    /// The face chosen in Settings, as the widget reads it.
    static var stored: DialFace {
        DialFace(rawValue: SharedContainer.sharedDefaults.string(forKey: storageKey) ?? "") ?? .day24
    }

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

/// Where each minute of the day is on the dial: midnight at the top, clockwise, at one size all
/// round. On a 12-hour face the day goes round twice, and angles past 360 are on the inner ring.
struct DayDialScale: Equatable {
    static let minutesInDay = 1440.0

    /// 360, or 720 for a face that goes round twice.
    let fullTurn: Double

    static func clock(_ face: DialFace) -> DayDialScale {
        DayDialScale(fullTurn: 360 * Double(face.turns))
    }

    /// Degrees clockwise from the top for a minute of the day.
    func angle(at minute: Double) -> Double {
        max(0, min(Self.minutesInDay, minute)) / Self.minutesInDay * fullTurn
    }

    /// The angle at which something that starts at `minute` begins: on a true clock, the same.
    func angle(startingAt minute: Double) -> Double {
        angle(at: minute)
    }

    /// The minute of the day at an angle in degrees clockwise from the top.
    func minute(at angle: Double) -> Double {
        max(0, min(fullTurn, angle)) / fullTurn * Self.minutesInDay
    }

    /// The minute of the day under a finger: its angle, and how far it is from the middle as a share
    /// of the dial's radius, which says which ring it is on when there are two.
    func minute(atDegrees degrees: Double, distanceShare: Double) -> Double {
        let inner = fullTurn > 360 && distanceShare < DialFace.ringBoundaryShare
        return minute(at: degrees + (inner ? 360 : 0))
    }
}

/// Where each task of a day goes on the dial: which lane, and which stretch of the circle.
///
/// Tasks that share time cannot share a place, so they go on different lanes, as a calendar puts
/// them in different columns. The first is on the line, the second just outside it, the third just
/// inside it (on a 12-hour face there is one lane beside each ring). Each is drawn from the place
/// of its own start to the place of its own end, so a task inside a longer one sits over the part
/// of it that it shares.
///
/// A task too short to be drawn at its length is laid out as the circle it is drawn as, round its
/// middle, so a task whose circle would touch it is dealt the next lane.
///
/// When the lanes run out, a further task at the same time stands on the outer lane beside whatever
/// is already there: the tasks that meet on that lane divide the time they cover between them, in
/// the order they start. Every task is always drawn.
struct DayDialLayout {
    struct Task: Equatable {
        let id: String
        /// Minutes after midnight.
        var start: Double
        var end: Double
    }

    struct Piece: Equatable, Identifiable {
        let id: String
        /// 0 is the line, 1 the lane outside it, 2 the lane inside it. On the inner ring of a
        /// 12-hour face, 1 is the lane inside it.
        var lane: Int
        /// The stretch of its ring it has, in degrees clockwise from the top.
        var from: Double
        var to: Double
        /// It stands beside other tasks on the outer lane, and so is not drawn at its exact time.
        var sharesLane = false
        /// 0 the outer ring, 1 the inner ring of a 12-hour face.
        var ring = 0
        /// A task that runs across noon on a 12-hour face is in two parts, one on each ring.
        var part = 0
        /// Tells the parts of one task apart, where the pieces are listed for drawing.
        var key: String { part == 0 ? id : "\(id)#\(part)" }
    }

    static let line = 0
    static let outer = 1
    static let inner = 2

    /// The tasks as they are drawn, in the order they are laid: by start, then the longer first,
    /// then by name, so that the same day is always laid out the same way whatever order it came
    /// in. Of tasks that start together the longest keeps the line, and the briefer ones sit over it.
    let tasks: [Task]
    /// The lane each task was dealt, from 0 up. Lanes past the last are drawn on the outer lane.
    let lanes: [String: Int]
    let face: DialFace

    init(tasks: [Task], face: DialFace) {
        self.face = face
        let length = Dictionary(tasks.map { ($0.id, $0.end - $0.start) }, uniquingKeysWith: { first, _ in first })
        let sorted = tasks.map { Self.drawn($0, on: face) }.sorted { first, second in
            if first.start != second.start { return first.start < second.start }
            if first.end != second.end { return first.end > second.end }
            // Two drawn alike because both are short: the one that is truly longer keeps the line.
            let a = length[first.id] ?? 0
            let b = length[second.id] ?? 0
            if a != b { return a > b }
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

    /// The stretch a task is drawn over: its own, or if that is shorter than a pill is thick, a
    /// circle's worth round its middle, kept inside its ring and the day.
    private static func drawn(_ task: Task, on face: DialFace) -> Task {
        let day = DayDialScale.minutesInDay
        let start = max(0, min(day - 1, task.start))
        let end = max(start + 1, min(day, task.end))
        let ring = face.ring(ofMinute: start)
        let least = face.leastDegrees(ring: ring) * day / (360 * Double(face.turns))
        guard end - start < least else { return Task(id: task.id, start: start, end: end) }
        let middle = (start + end) / 2
        var from = middle - least / 2
        var to = middle + least / 2
        let low = face == .twelve ? Double(ring) * 720 : 0
        let high = face == .twelve ? low + 720 : day
        if from < low {
            to += low - from
            from = low
        }
        if to > high {
            from -= to - high
            to = high
        }
        return Task(id: task.id, start: from, end: to)
    }

    /// The lane a task is drawn on.
    func drawnLane(of id: String) -> Int {
        let lane = lanes[id] ?? Self.line
        return lane >= face.laneCount ? Self.outer : lane
    }

    /// The groups of tasks that have to stand beside each other on the outer lane: each has a
    /// task that was dealt a lane past the last, and every outer task it shares time with.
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

    /// The scale the day is drawn on. It is the same while a task is held: the others only grow
    /// slimmer.
    func resting() -> DayDialScale {
        .clock(face)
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
