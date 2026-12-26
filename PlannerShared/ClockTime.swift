import Foundation

/// A time of day as the phone's own clock and time pickers write it: "07:30" or "7:30 AM". The one
/// place times are written, for the app, its widgets and Siri. (`Date.FormatStyle` drops the zero
/// in much of Europe, so Today said 7:30 where the picker beside it said 07:30.)
nonisolated enum ClockTime {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    static func text(minuteOfDay: Int) -> String {
        formatter.string(from: date(minuteOfDay))
    }

    /// Today at that minute.
    static func date(_ minuteOfDay: Int) -> Date {
        let clamped = max(0, min(1439, minuteOfDay))
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        parts.hour = clamped / 60
        parts.minute = clamped % 60
        return Calendar.current.date(from: parts) ?? Date()
    }
}
