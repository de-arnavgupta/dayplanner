import SwiftUI

/// "Now", the title and "until 17:30"; or "Next" and "at 18:00"; or, with nothing ahead, the same
/// words as the app's circle: "Nothing planned" or "3 of 5 done".
struct DialCenter: View {
    let snapshot: WidgetDaySnapshot
    let date: Date
    let compact: Bool

    var body: some View {
        let running = snapshot.running(at: date)
        let next = snapshot.next(at: date)
        let shown = running ?? next
        let dayTasks = snapshot.isFor(date) ? snapshot.upcomingBlocks : []
        let done = dayTasks.filter(\.isCompleted).count

        VStack(spacing: 1) {
            if shown != nil {
                Text(running != nil ? "Now" : "Next")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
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
                Text(dayTasks.isEmpty ? "Nothing planned" : "\(done) of \(dayTasks.count) done")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
        }
        .lineLimit(1)
    }
}
