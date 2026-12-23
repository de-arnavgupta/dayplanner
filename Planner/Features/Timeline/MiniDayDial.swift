import SwiftUI

/// A day's dial, small: in the navigation bar while the day is scrolled down and the big dial is
/// out of sight, and beside each day of the week. At this size symbols cannot be read, so it is
/// drawn plainly: the line, each task as a short thick stroke on it (gray while ahead, its color
/// once under way or done, as on the big dial), and on today the hand.
struct MiniDayDial: View {
    let date: Date
    let allTasks: [PlannerTask]
    var diameter: CGFloat = 28

    private var calendar: Calendar { .current }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let blocks = TimelineLayoutEngine.dayBlocks(from: allTasks, on: date, calendar: calendar)
            let relation = TimelineLayoutEngine.dayRelation(for: date, relativeTo: context.date, calendar: calendar)
            let nowSecond = DayKeyFormatter.secondOfDay(from: context.date, calendar: calendar)
            let face = AppPreferences.shared.dialFace
            let marks = blocks.map { block in
                let state = DayDialDayView.state(of: block, relation: relation, nowSecond: nowSecond)
                let lit: Bool = switch state {
                case .upcoming: false
                default: true
                }
                return (start: Double(block.startMinute),
                        end: Double(min(1440, block.startMinute + max(1, block.durationMinutes))),
                        color: lit ? TaskColorStyle(token: block.colorToken).badgeColor : Color(.systemGray3))
            }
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
                for mark in marks {
                    // At least a dot's worth, so a short task still shows.
                    var from = scale.angle(at: mark.start)
                    var to = max(scale.angle(at: mark.end), from + 14)
                    let ring = face.ring(ofMinute: mark.start)
                    from -= Double(ring) * 360
                    to = min(to - Double(ring) * 360, 360)
                    context.stroke(arc(from, to, ring: ring), with: .color(mark.color),
                                   style: StrokeStyle(lineWidth: 4 * unit, lineCap: .round))
                }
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
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}
