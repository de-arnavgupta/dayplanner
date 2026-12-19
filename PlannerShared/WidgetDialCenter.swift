import SwiftUI

/// "Now", the title and "until 17:30"; or "Next" and "at 18:00"; or Free.
struct DialCenter: View {
    let snapshot: WidgetDaySnapshot
    let date: Date
    let compact: Bool

    var body: some View {
        let running = snapshot.running(at: date)
        let next = snapshot.next(at: date)
        let shown = running ?? next
        let left = snapshot.notOver(at: date).filter { !$0.isCompleted }.count

        VStack(spacing: 1) {
            Text(running != nil ? "Now" : next != nil ? "Next" : "Free")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if let shown, let start = shown.startMinute {
                Text(shown.title)
                    .font((compact ? Font.footnote : .subheadline).weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)
                Text(running != nil
                     ? "until \(WidgetTheme.formatTime(minute: (start + shown.durationMinutes) % 1440))"
                     : "at \(WidgetTheme.formatTime(minute: start))")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Text(left == 0 ? "All done" : "\(left) left")
                    .font(.footnote.weight(.semibold))
            }
        }
        .lineLimit(1)
    }
}
