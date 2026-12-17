import Foundation

nonisolated struct ParsedTaskDetails: Equatable, Sendable {
    let cleanedTitle: String
    let startMinute: Int?
    let durationMinutes: Int?
    let dayOffset: Int?

    var hasAnyMatch: Bool {
        startMinute != nil || durationMinutes != nil || dayOffset != nil
    }
}

nonisolated enum TaskTitleParser {
    /// Whether saving a new task should take the times found in its title. It does unless the person
    /// dismissed the suggestion; an existing task's title is never re-read.
    static func shouldAutoApply(parse: ParsedTaskDetails?, isDismissed: Bool, isEditing: Bool) -> Bool {
        guard let parse, parse.hasAnyMatch else { return false }
        return !isDismissed && !isEditing
    }

    static func parse(_ input: String) -> ParsedTaskDetails? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var working = trimmed
        var detectedDayOffset: Int?
        var detectedStartMinute: Int?
        var detectedDuration: Int?

        // 1. Day offset ("today" / "tomorrow")
        if let match = firstMatch(pattern: #"\b(tomorrow|today)\b"#, in: working) {
            let token = substring(working, range: match.range(at: 1)).lowercased()
            detectedDayOffset = (token == "tomorrow") ? 1 : 0
            working = removing(range: match.range, from: working)
        }

        // 2. Duration: combined "1h 30m" / "1 hr 30 min" / "1 hour 30 minutes"
        if let match = firstMatch(
            pattern: #"(?:\bfor\s+)?\b(\d{1,2})\s*(?:h|hr|hrs|hour|hours)\s*(\d{1,2})\s*(?:m|min|mins|minute|minutes)\b"#,
            in: working
        ) {
            let hours = Int(substring(working, range: match.range(at: 1))) ?? 0
            let mins = Int(substring(working, range: match.range(at: 2))) ?? 0
            let total = hours * 60 + mins
            if total > 0 && total <= 720 {
                detectedDuration = total
                working = removing(range: match.range, from: working)
            }
        } else if let match = firstMatch(
            pattern: #"(?:\bfor\s+)?\b(\d{1,2})\s*(?:h|hr|hrs|hour|hours)\b"#,
            in: working
        ) {
            let hours = Int(substring(working, range: match.range(at: 1))) ?? 0
            let total = hours * 60
            if total > 0 && total <= 720 {
                detectedDuration = total
                working = removing(range: match.range, from: working)
            }
        } else if let match = firstMatch(
            pattern: #"(?:\bfor\s+)?\b(\d{1,3})\s*(?:m|min|mins|minute|minutes)\b"#,
            in: working
        ) {
            let mins = Int(substring(working, range: match.range(at: 1))) ?? 0
            if mins > 0 && mins <= 720 {
                detectedDuration = mins
                working = removing(range: match.range, from: working)
            }
        }

        // 3. Time: 12-hour ("6pm", "6:30 pm", "at 9:15am")
        if let match = firstMatch(
            pattern: #"(?:\bat\s+)?\b(1[0-2]|0?[1-9])(?::([0-5]\d))?\s*(am|pm)\b"#,
            in: working
        ) {
            let rawHour = Int(substring(working, range: match.range(at: 1))) ?? 0
            let minute = match.range(at: 2).location != NSNotFound
                ? (Int(substring(working, range: match.range(at: 2))) ?? 0)
                : 0
            let meridiem = substring(working, range: match.range(at: 3)).lowercased()
            var hour24 = rawHour % 12
            if meridiem == "pm" {
                hour24 += 12
            }
            detectedStartMinute = hour24 * 60 + minute
            working = removing(range: match.range, from: working)
        } else if let match = firstMatch(
            // 24-hour ("14:00", "09:30", "at 18:45")
            pattern: #"(?:\bat\s+)?\b([01]?\d|2[0-3]):([0-5]\d)\b"#,
            in: working
        ) {
            let hour24 = Int(substring(working, range: match.range(at: 1))) ?? 0
            let minute = Int(substring(working, range: match.range(at: 2))) ?? 0
            detectedStartMinute = hour24 * 60 + minute
            working = removing(range: match.range, from: working)
        }

        guard detectedDayOffset != nil || detectedStartMinute != nil || detectedDuration != nil else {
            return nil
        }

        // Clean up dangling connectors ("at", "for", "on") and whitespace
        working = working.replacingOccurrences(
            of: #"\s+(?:at|for|on)\s*$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        working = working.replacingOccurrences(
            of: #"\s{2,}"#,
            with: " ",
            options: .regularExpression
        )
        let cleaned = working.trimmingCharacters(in: .whitespacesAndNewlines)

        return ParsedTaskDetails(
            cleanedTitle: cleaned.isEmpty ? trimmed : cleaned,
            startMinute: detectedStartMinute,
            durationMinutes: detectedDuration,
            dayOffset: detectedDayOffset
        )
    }

    private static func firstMatch(pattern: String, in text: String) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range)
    }

    private static func substring(_ text: String, range: NSRange) -> String {
        guard let swiftRange = Range(range, in: text) else { return "" }
        return String(text[swiftRange])
    }

    private static func removing(range: NSRange, from text: String) -> String {
        guard let swiftRange = Range(range, in: text) else { return text }
        var copy = text
        copy.replaceSubrange(swiftRange, with: " ")
        return copy
    }
}
