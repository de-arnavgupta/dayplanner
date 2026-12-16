import SwiftUI

/// Ticks for one timeline row: once when its span starts, every `interval` while "now" is inside
/// it, once when it ends, then never again. A row that's over or hasn't started doesn't redraw
/// every 15 seconds just because the clock moved.
nonisolated struct RowSpanSchedule: TimelineSchedule {
    let start: Date
    let end: Date
    var interval: TimeInterval = 15

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = startDate
        let start = start
        let end = end
        let interval = interval
        return AnyIterator {
            guard let current = next else { return nil }
            if current < start {
                next = start
            } else if current < end {
                next = min(current.addingTimeInterval(interval), end)
            } else {
                next = nil
            }
            return current
        }
    }
}

/// Hands its content the current time. On today it redraws on the row's own schedule; on any
/// other day the row's relation to now doesn't change, so it's drawn once.
struct RowClock<Content: View>: View {
    let isLive: Bool
    let start: Date
    let end: Date
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if isLive {
            TimelineView(RowSpanSchedule(start: start, end: end)) { context in
                content(context.date)
            }
        } else {
            content(Date())
        }
    }
}
