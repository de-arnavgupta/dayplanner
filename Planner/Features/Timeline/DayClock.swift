import SwiftUI

/// The time now, to the second, in the system's rounded numerals: hours and minutes large, seconds
/// smaller beside them. It sits in the corner above the day dial on today only, where it says how
/// far round the dial the day has got.
///
/// The digits change without moving. A clock that rolled or faded every second would be motion
/// nobody asked for, in the corner of the eye for as long as the screen is open.
struct DayClock: View {
    var body: some View {
        // Starting from the top of the second keeps the change in step with the system clock.
        let start = Calendar.current.dateInterval(of: .second, for: .now)?.start ?? .now

        TimelineView(.periodic(from: start, by: 1)) { context in
            Text(Self.text(for: context.date))
                .font(.system(.title2, design: .rounded, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PlannerTheme.inkPrimary)
                .lineLimit(1)
                // It shares its corner with the dial, so it grows only as far as the corner allows.
                .railTextSize()
                .accessibilityElement()
                .accessibilityLabel("Time now")
                // Read to the minute: nobody wants the seconds spoken as they pass.
                .accessibilityValue(context.date.formatted(date: .omitted, time: .shortened))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    /// The time as the phone is set to write it, 12 or 24 hours, with the seconds (and AM or PM)
    /// smaller and quieter than the hours and minutes.
    static func text(for date: Date, locale: Locale = .autoupdatingCurrent) -> AttributedString {
        var text = date.formatted(.dateTime.hour().minute().second().locale(locale).attributedStyle)
        let small = Font.system(.callout, design: .rounded, weight: .medium).monospacedDigit()

        for (field, range) in text.runs[\.dateField] {
            guard field == .second || field == .amPM else { continue }
            var quiet = range
            // The mark before the seconds belongs with them.
            if field == .second, range.lowerBound > text.startIndex {
                let before = text.characters.index(before: range.lowerBound)
                if !text.characters[before].isNumber { quiet = before..<range.upperBound }
            }
            text[quiet].font = small
            text[quiet].foregroundColor = PlannerTheme.inkSecondary
        }
        return text
    }
}
