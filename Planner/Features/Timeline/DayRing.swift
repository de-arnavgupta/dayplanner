import SwiftUI

/// The day dial in small: a thin ring for 24 hours, midnight at the top, with each task as a
/// stretch of its color. It goes round a date in the week strip and shows the shape of that day:
/// how full it is and when. It is an honest clock: at this size nothing is stretched.
struct DayRing: View {
    let segments: [DayRingSegment]
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color(.systemGray4), lineWidth: lineWidth - 1)

            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                Circle()
                    .trim(from: CGFloat(segment.startMinute) / 1440, to: Self.end(of: segment))
                    .stroke(
                        TaskColorStyle(token: segment.colorToken).badgeColor,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }

    /// Where a task's stretch ends. Its round ends already make the briefest task a dot, so the
    /// stretch itself is shortened by them and never drawn backwards.
    private static func end(of segment: DayRingSegment) -> CGFloat {
        let start = CGFloat(segment.startMinute) / 1440
        return max(start + 0.002, CGFloat(segment.endMinute) / 1440 - 0.012)
    }
}
