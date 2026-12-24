import SwiftUI

/// A day's dial, small: in the navigation bar while the day is scrolled down and the big dial is
/// out of sight, beside each day of the week, and in a task's details. At this size symbols cannot
/// be read, so it is drawn plainly: the line, each task as a short thick stroke on it (gray while
/// ahead, its color once under way or done, half of it if missed, as on the big dial), and on
/// today the hand.
struct MiniDayDial: View {
    let date: Date
    let allTasks: [PlannerTask]
    var diameter: CGFloat = 28
    /// One task picked out, in a task's details: it is in its colour and thicker, whatever the
    /// time, and the rest of the day is gray around it.
    var highlight: UUID? = nil
    /// A face to draw instead of the one chosen in Settings: for picking between the two there.
    var face: DialFace? = nil
    /// Whether Wake Up and Bedtime are marked. An empty day in the week is a plain ring.
    var showsBookends = true

    private var calendar: Calendar { .current }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: date, calendar: calendar)
                .filter { showsBookends || !$0.isBookendAnchor }
            let relation = TimelineLayoutEngine.dayRelation(for: date, relativeTo: context.date, calendar: calendar)
            let nowSecond = DayKeyFormatter.secondOfDay(from: context.date, calendar: calendar)
            let face = self.face ?? AppPreferences.shared.dialFace
            let marks = blocks.map { block in
                let state = DayDialDayView.state(of: block, relation: relation, nowSecond: nowSecond)
                let lit: Bool = switch state {
                case .upcoming: false
                default: true
                }
                let missed = if case .missed = state { true } else { false }
                let picked = highlight != nil && block.taskID == highlight
                let color: Color = if highlight == nil && missed {
                    TaskColorStyle(token: block.colorToken).badgeColor.opacity(0.4)
                } else if picked || (highlight == nil && lit) {
                    TaskColorStyle(token: block.colorToken).badgeColor
                } else {
                    Color(highlight == nil ? .systemGray3 : .systemGray4)
                }
                return (start: Double(block.startMinute),
                        end: Double(min(1440, block.startMinute + max(1, block.durationMinutes))),
                        color: color,
                        picked: picked)
            }
            // The picked one last, so nothing is drawn over it.
            .sorted { !$0.picked && $1.picked }
            let now = relation == .today ? Double(nowSecond) / 60 : nil
            let accent = PlannerTheme.liveIndicator
            let line = Color(.systemGray)

            Canvas { context, size in
                // Drawn for 28 points and grown in step, the strokes a little less than the size.
                let unit = min(1.6, size.width / 28)
                let middle = CGPoint(x: size.width / 2, y: size.height / 2)
                let scale = DayDialScale.clock(face)
                // One ring, or for the 12-hour face the morning outside and the rest inside.
                func radius(ring: Int) -> CGFloat {
                    face == .twelve ? (ring == 0 ? size.width * 0.42 : size.width * 0.27) : size.width * 0.40
                }
                func arc(_ from: Double, _ to: Double, ring: Int) -> Path {
                    Path { path in
                        path.addArc(center: middle, radius: radius(ring: ring),
                                    startAngle: .degrees(from - 90), endAngle: .degrees(to - 90), clockwise: false)
                    }
                }
                for ring in 0..<face.turns {
                    context.stroke(arc(0, 360, ring: ring), with: .color(line.opacity(0.55)), lineWidth: 1.5 * unit)
                }
                // Large enough to need them: a short tick inward at each quarter, so the top, the
                // right, the bottom and the left read as hours.
                if size.width >= 60 {
                    for quarter in 0..<4 {
                        let radians = Double(quarter) * .pi / 2 - .pi / 2
                        let outer = radius(ring: 0) - 3 * unit
                        let inner = outer - 3 * unit
                        var tick = Path()
                        tick.move(to: CGPoint(x: middle.x + outer * cos(radians), y: middle.y + outer * sin(radians)))
                        tick.addLine(to: CGPoint(x: middle.x + inner * cos(radians), y: middle.y + inner * sin(radians)))
                        context.stroke(tick, with: .color(line.opacity(0.7)), style: StrokeStyle(lineWidth: 1.2 * unit, lineCap: .round))
                    }
                }
                // The hand first, beneath the marks, so a task under way takes it into itself.
                if let now {
                    let ring = face.ring(ofMinute: now)
                    let radians = (scale.angle(at: now) - Double(ring) * 360 - 90) * .pi / 180
                    let tip = CGPoint(x: middle.x + radius(ring: ring) * cos(radians),
                                      y: middle.y + radius(ring: ring) * sin(radians))
                    var hand = Path()
                    hand.move(to: middle)
                    hand.addLine(to: tip)
                    context.stroke(hand, with: .color(accent), style: StrokeStyle(lineWidth: 1.6 * unit, lineCap: .round))
                    let dot = 1.6 * unit
                    context.fill(Path(ellipseIn: CGRect(x: middle.x - dot, y: middle.y - dot, width: dot * 2, height: dot * 2)),
                                 with: .color(accent))
                }
                for mark in marks {
                    // At least a dot's worth, so a short task still shows.
                    var from = scale.angle(at: mark.start)
                    var to = max(scale.angle(at: mark.end), from + 14)
                    let ring = face.ring(ofMinute: mark.start)
                    from -= Double(ring) * 360
                    to = min(to - Double(ring) * 360, 360)
                    context.stroke(arc(from, to, ring: ring), with: .color(mark.color),
                                   style: StrokeStyle(lineWidth: (mark.picked ? 6 : 4) * unit, lineCap: .round))
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}
