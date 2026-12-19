import Foundation

extension WidgetDaySnapshot {
    /// The day's blocks as widgets, Shortcuts and Siri should read them: in order of time, done or
    /// not, without Wake Up and Bedtime, which are not tasks.
    static func todayItems(from blocks: [TimelineRenderBlock]) -> [TimelineRenderBlock] {
        blocks
            .filter { !$0.isBookendAnchor }
            .sorted { ($0.startMinute, $0.durationMinutes) < ($1.startMinute, $1.durationMinutes) }
    }
}
