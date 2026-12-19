import SwiftUI
import WidgetKit

/// The app's day dial, drawn still for a widget: the same layout (quiet hours squeezed, every task
/// big enough to carry its symbol), the same lanes and the same colours. Upcoming tasks are gray,
/// the one under way and done ones are in their colour, missed ones paler (MAJ-13.1).
struct WidgetDayDial<Center: View>: View {
    let snapshot: WidgetDaySnapshot
    let date: Date
    @ViewBuilder let center: () -> Center

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    // Sized for a widget, where the dial is about half as wide as the app's: pills thicker for
    // their circle and symbols larger, so both still read. The layout gives a pill on the line at
    // least 16 degrees, which on this circle is 28 points, as long as the pill is thick.
    private static func radius(lane: Int) -> CGFloat {
        switch lane {
        case DayDialLayout.line: 100
        case DayDialLayout.inner: 76
        default: 127
        }
    }
    private static func half(lane: Int) -> CGFloat {
        switch lane {
        case DayDialLayout.line: 14
        case DayDialLayout.inner: 8
        default: 11
        }
    }
    private static func symbolSize(lane: Int) -> CGFloat {
        switch lane {
        case DayDialLayout.line: 17
        case DayDialLayout.inner: 10
        default: 13
        }
    }

    private enum State { case upcoming, running, done, missed }

    private struct Pill: Identifiable {
        let item: WidgetTaskItem
        let piece: DayDialLayout.Piece
        let state: State
        var id: String { piece.id }
    }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let pills = pills()
            // Fitted to the rings in use: without an outer ring the dial fills the widget.
            let reach = pills.map { Self.radius(lane: $0.piece.lane) + Self.half(lane: $0.piece.lane) }.max()
                ?? Self.radius(lane: DayDialLayout.line) + Self.half(lane: DayDialLayout.line)
            let scale = side / (2 * (reach + 1))
            let usesInner = pills.contains { $0.piece.lane == DayDialLayout.inner }
            // The room inside the innermost ring of pills, for the words in the middle.
            let room = ((usesInner ? Self.radius(lane: DayDialLayout.inner) - Self.half(lane: DayDialLayout.inner)
                                    : Self.radius(lane: DayDialLayout.line) - Self.half(lane: DayDialLayout.line)) - 6) * scale

            ZStack {
                Circle()
                    .stroke(Color(uiColor: .systemGray4), lineWidth: max(1.5, 4 * scale))
                    .frame(width: 2 * Self.radius(lane: DayDialLayout.line) * scale)

                ForEach(pills) { pill in
                    pillView(pill, scale: scale, side: side)
                }

                center()
                    .frame(width: room * 1.55, height: room * 1.5)
            }
            .frame(width: side, height: side)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
    }

    // MARK: Layout

    private func pills() -> [Pill] {
        guard snapshot.isFor(date) else { return [] }
        let all = snapshot.upcomingBlocks.filter { $0.startMinute != nil } + (snapshot.bookends ?? [])
        let items = Dictionary(all.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let bookendIDs = Set((snapshot.bookends ?? []).map(\.id))
        let layout = DayDialLayout(tasks: all.map { item in
            let start = Double(min(1439, item.startMinute ?? 0))
            return DayDialLayout.Task(id: item.id.uuidString, start: start, end: min(1440, max(start + 1, start + Double(item.durationMinutes))))
        })
        let minute = WidgetDaySnapshot.minute(of: date)
        return layout.pieces(on: layout.resting()).compactMap { piece in
            guard let item = items[piece.id] else { return nil }
            let start = item.startMinute ?? 0
            let end = start + max(1, item.durationMinutes)
            let state: State
            if bookendIDs.contains(item.id) {
                // Wake Up and Bedtime are never ticked: they have happened once their time comes.
                state = minute >= start ? .done : .upcoming
            } else if item.isCompleted {
                state = .done
            } else if minute >= end {
                state = .missed
            } else if minute >= start {
                state = .running
            } else {
                state = .upcoming
            }
            return Pill(item: item, piece: piece, state: state)
        }
    }

    // MARK: Drawing

    @ViewBuilder
    private func pillView(_ pill: Pill, scale: CGFloat, side: CGFloat) -> some View {
        let piece = pill.piece
        let radius = Self.radius(lane: piece.lane) * scale
        let half = Self.half(lane: piece.lane) * scale
        // The round ends reach half the thickness past each end of the arc: keep them inside.
        let inset = Double(half / radius) * 180 / .pi + 0.6
        let middle = (piece.from + piece.to) / 2
        // A pill no longer than it is thick is a circle: a hairline of arc, so its round ends draw.
        let from = min(piece.from + inset, middle - 0.2)
        let to = max(piece.to - inset, middle + 0.2)
        let color = WidgetTheme.badgeColor(for: pill.item.colorToken)
        let fill: Color = switch pill.state {
        case .upcoming: Color(uiColor: .systemGray3)
        case .running, .done: color
        case .missed: color.opacity(0.5)
        }
        let symbolColor: Color = switch pill.state {
        case .upcoming: WidgetTheme.inkSecondary
        case .missed: WidgetTheme.inkPrimary
        case .running, .done: colorScheme == .dark ? Color(red: 0.10, green: 0.09, blue: 0.09) : .white
        }
        let place = point(at: middle, radius: radius, side: side)

        ZStack {
            Arc(from: from, to: to, radius: radius)
                .stroke(fill, style: StrokeStyle(lineWidth: half * 2, lineCap: .round))
                .widgetAccentable(pill.state == .running)
            Image(systemName: pill.item.iconName)
                .font(.system(size: max(8, Self.symbolSize(lane: piece.lane) * scale), weight: .semibold))
                .foregroundStyle(symbolColor)
                .position(place)
        }
        .frame(width: side, height: side)
        // A clear or tinted Home Screen shows the shapes in one tone: upcoming ones stay quieter.
        .opacity(renderingMode != .fullColor && pill.state == .upcoming ? 0.45 : 1)
    }

    private func point(at degrees: Double, radius: CGFloat, side: CGFloat) -> CGPoint {
        let angle = (degrees - 90) * .pi / 180
        return CGPoint(x: side / 2 + radius * cos(angle), y: side / 2 + radius * sin(angle))
    }
}

/// A stretch of a circle, in degrees clockwise from the top.
private struct Arc: Shape {
    let from: Double
    let to: Double
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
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
