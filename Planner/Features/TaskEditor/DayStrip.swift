import SwiftUI

/// The day as a strip of hours that scrolls under a fixed line: the line is the new task's start.
/// The other tasks that day pass beneath in gray, so a clash is seen before it is read. It snaps
/// every 5 minutes and ticks every quarter hour. VoiceOver adjusts it 5 minutes at a time.
/// Custom, as the HIG has no control for placing something on a day; the rest of the sheet is
/// system controls.
struct DayStrip: View {
    /// The other tasks on that day: start and length in minutes, and their symbol.
    struct Other: Identifiable, Equatable {
        let id: UUID
        let start: Int
        let length: Int
        let symbol: String
    }

    @Binding var startMinute: Int
    let length: Int
    let others: [Other]
    let color: Color
    let onColor: Color
    let symbol: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 72 points an hour: about five hours across an iPhone.
    static let pointsPerMinute: CGFloat = 1.2
    static let step = 5
    private static let height: CGFloat = 70
    private static let pillHeight: CGFloat = 30

    @State private var position = ScrollPosition(edge: .leading)
    @State private var isScrolling = false
    @State private var width: CGFloat = 0
    /// The quarter hour last passed, for the tick.
    @State private var quarter = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView(.horizontal) {
                content
                    .padding(.horizontal, width / 2)
            }
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .scrollTargetBehavior(SnapBehavior(step: CGFloat(Self.step) * Self.pointsPerMinute))
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
                guard isScrolling else { return }
                let minute = Self.snapped(Int((x / Self.pointsPerMinute).rounded()))
                if minute != startMinute { startMinute = minute }
                if minute / 15 != quarter { quarter = minute / 15 }
            }
            .onScrollPhaseChange { _, phase in
                isScrolling = phase != .idle
            }

            // The task, fixed at the line, as long as it is.
            newPill
                .offset(x: width / 2, y: Self.height - Self.pillHeight - 6)
                .allowsHitTesting(false)

            Rectangle()
                .fill(.primary)
                .frame(width: 2, height: Self.height - 4)
                .clipShape(.capsule)
                .offset(x: width / 2 - 1, y: 2)
                .allowsHitTesting(false)
        }
        .frame(height: Self.height)
        .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 14))
        .clipShape(.rect(cornerRadius: 14))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
            width = new
            scroll(to: startMinute, animated: false)
        }
        .onChange(of: startMinute) { _, minute in
            // Typed words or the time picker moved it: the day follows.
            if !isScrolling { scroll(to: minute, animated: true) }
        }
        .sensoryFeedback(.selection, trigger: quarter)
        .accessibilityElement()
        .accessibilityLabel("Start time")
        .accessibilityValue(DayKeyFormatter.formatTime(minuteOfDay: startMinute))
        .accessibilityHint("Swipe up or down to move it 5 minutes.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: startMinute = min(1440 - Self.step, startMinute + Self.step)
            case .decrement: startMinute = max(0, startMinute - Self.step)
            @unknown default: break
            }
        }
    }

    /// The hours and the other tasks, 24 hours wide.
    private var content: some View {
        let unit = Self.pointsPerMinute
        return ZStack(alignment: .topLeading) {
            ForEach(0..<25, id: \.self) { hour in
                VStack(spacing: 4) {
                    Text(String(format: "%02d", hour % 24))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Rectangle()
                        .fill(.quaternary)
                        .frame(width: 1, height: 6)
                }
                .frame(width: 30)
                .offset(x: CGFloat(hour * 60) * unit - 15, y: 6)
            }
            ForEach(others) { other in
                Capsule()
                    .fill(Color(.systemGray3))
                    .overlay {
                        if CGFloat(other.length) * unit >= 26 {
                            Image(systemName: other.symbol)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color(.secondaryLabel))
                        }
                    }
                    .frame(width: max(8, CGFloat(other.length) * unit), height: Self.pillHeight)
                    .offset(x: CGFloat(other.start) * unit, y: Self.height - Self.pillHeight - 6)
            }
        }
        .frame(width: 1440 * unit, height: Self.height, alignment: .topLeading)
    }

    private var newPill: some View {
        Capsule()
            .fill(color)
            .overlay(Capsule().strokeBorder(Color(.systemBackground).opacity(0.6), lineWidth: 1.5))
            .overlay(alignment: .leading) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(onColor)
                    .padding(.leading, 9)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: max(Self.pillHeight, CGFloat(length) * Self.pointsPerMinute), height: Self.pillHeight)
            .animation(reduceMotion ? nil : PlannerMotion.quick, value: length)
    }

    private func scroll(to minute: Int, animated: Bool) {
        let x = CGFloat(minute) * Self.pointsPerMinute
        if animated && !reduceMotion {
            withAnimation(PlannerMotion.quick) { position.scrollTo(x: x) }
        } else {
            position.scrollTo(x: x)
        }
    }

    static func snapped(_ minute: Int) -> Int {
        let rounded = Int((Double(minute) / Double(step)).rounded()) * step
        return min(1440 - step, max(0, rounded))
    }
}

/// Comes to rest on a whole step: every 5 minutes.
private struct SnapBehavior: ScrollTargetBehavior {
    let step: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        target.rect.origin.x = (target.rect.origin.x / step).rounded() * step
    }
}
