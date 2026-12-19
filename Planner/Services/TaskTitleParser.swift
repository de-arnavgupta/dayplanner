import Foundation
import Synchronization

/// What was read from a typed title: the day, the time, the length and the place, each with the
/// words it was read from, so they can be shown as what was understood and waved away one by one.
nonisolated struct ParsedTaskDetails: Equatable, Sendable {
    /// What a reading is of.
    enum Kind: String, Hashable, Sendable, CaseIterable {
        case day, time, length, place
    }

    /// The title with the words that were read taken out.
    let cleanedTitle: String
    let startMinute: Int?
    let durationMinutes: Int?
    /// Days from today: 0 today, 1 tomorrow, up to 6 for a weekday named.
    let dayOffset: Int?
    /// Where it happens ("Pure Gym"), read only when asked for, from "at" or "@" and a capital.
    var place: String? = nil
    /// The words each reading came from, as typed ("tomorrow", "6pm", "1h").
    var matchedText: [Kind: String] = [:]

    var hasAnyMatch: Bool {
        startMinute != nil || durationMinutes != nil || dayOffset != nil || place != nil
    }
}

nonisolated enum TaskTitleParser {
    /// Whether saving a new task should take the times found in its title. It does unless the person
    /// dismissed the suggestion; an existing task's title is never re-read.
    static func shouldAutoApply(parse: ParsedTaskDetails?, isDismissed: Bool, isEditing: Bool) -> Bool {
        guard let parse, parse.hasAnyMatch else { return false }
        return !isDismissed && !isEditing
    }

    /// Reads a day, a time and a length from what was typed. A kind in `ignoring` is not read, so
    /// its words stay in the title. Times are read with am or pm ("6pm", "9.30 am") or as a 24-hour
    /// clock with a colon ("18:00"); a bare number is never taken for a time.
    ///
    /// `spoken` is for words Siri wrote down: "p.m." is read as pm, and a bare hour after "at" is a
    /// time, as people say it: 1 to 6 in the afternoon, 7 to 11 in the morning, 12 at noon.
    ///
    /// `readsPlace` also reads a place: "at" or "@" followed by a name with a capital ("at Pure
    /// Gym", "@ Café Nero"), up to a comma, "with" or the end. Only the add sheet asks for it, since
    /// only it keeps the place; elsewhere those words stay in the title.
    static func parse(
        _ input: String,
        ignoring: Set<ParsedTaskDetails.Kind> = [],
        spoken: Bool = false,
        readsPlace: Bool = false,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ParsedTaskDetails? {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if spoken {
            trimmed = trimmed
                .replacingOccurrences(of: #"\b([ap])\.\s?m\.?"#, with: "$1m", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        }
        guard !trimmed.isEmpty else { return nil }

        var working = trimmed
        var matched: [ParsedTaskDetails.Kind: String] = [:]
        var detectedDayOffset: Int?
        var detectedStartMinute: Int?
        var detectedDuration: Int?
        var detectedPlace: String?

        func take(_ match: NSTextCheckingResult, as kind: ParsedTaskDetails.Kind) {
            matched[kind] = substring(working, range: match.range).trimmingCharacters(in: .whitespaces)
            working = removing(range: match.range, from: working)
        }

        // 1. The day: today, tomorrow, or a weekday ("friday", "on fri").
        if !ignoring.contains(.day) {
            if let match = firstMatch(pattern: #"\b(tomorrow|today)\b"#, in: working) {
                detectedDayOffset = substring(working, range: match.range(at: 1)).lowercased() == "tomorrow" ? 1 : 0
                take(match, as: .day)
            } else if let match = firstMatch(
                pattern: #"(?:\bon\s+)?\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b|\bon\s+(mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)\b"#,
                in: working
            ) {
                let full = substring(working, range: match.range(at: 1))
                let short = substring(working, range: match.range(at: 2))
                if let weekday = weekdayNumber(full.isEmpty ? short : full) {
                    let today = calendar.component(.weekday, from: now)
                    // The next one, or today if it is today.
                    detectedDayOffset = (weekday - today + 7) % 7
                    take(match, as: .day)
                }
            }
        }

        // 2. The length: "1h 30m", "1h30", "1 hour", "45 min".
        if !ignoring.contains(.length) {
            let patterns: [(String, (NSTextCheckingResult) -> Int)] = [
                (#"(?:\bfor\s+)?\b(\d{1,2})\s*(?:h|hr|hrs|hour|hours)\s*(\d{1,2})\s*(?:m|min|mins|minute|minutes)\b"#,
                 { m in hourMinutes(m, in: working) }),
                (#"(?:\bfor\s+)?\b(\d{1,2})h(\d{2})\b"#,
                 { m in hourMinutes(m, in: working) }),
                (#"(?:\bfor\s+)?\b(\d{1,2})\s*(?:h|hr|hrs|hour|hours)\b"#,
                 { m in (Int(substring(working, range: m.range(at: 1))) ?? 0) * 60 }),
                (#"(?:\bfor\s+)?\b(\d{1,3})\s*(?:m|min|mins|minute|minutes)\b"#,
                 { m in Int(substring(working, range: m.range(at: 1))) ?? 0 }),
            ]
            for (pattern, minutes) in patterns {
                guard let match = firstMatch(pattern: pattern, in: working) else { continue }
                let total = minutes(match)
                if total > 0 && total <= 720 {
                    detectedDuration = total
                    take(match, as: .length)
                }
                break
            }
        }

        // 3. The time: "6pm", "6:30 pm", "9.15am", "at 18:45".
        if !ignoring.contains(.time) {
            if let match = firstMatch(
                pattern: #"(?:\bat\s+)?\b(1[0-2]|0?[1-9])(?:[:.]([0-5]\d))?\s*(am|pm)\b"#,
                in: working
            ) {
                let rawHour = Int(substring(working, range: match.range(at: 1))) ?? 0
                let minute = match.range(at: 2).location != NSNotFound
                    ? (Int(substring(working, range: match.range(at: 2))) ?? 0)
                    : 0
                let isPM = substring(working, range: match.range(at: 3)).lowercased() == "pm"
                detectedStartMinute = (rawHour % 12 + (isPM ? 12 : 0)) * 60 + minute
                take(match, as: .time)
            } else if let match = firstMatch(
                pattern: #"(?:\bat\s+)?\b([01]?\d|2[0-3]):([0-5]\d)\b"#,
                in: working
            ) {
                let hour = Int(substring(working, range: match.range(at: 1))) ?? 0
                let minute = Int(substring(working, range: match.range(at: 2))) ?? 0
                detectedStartMinute = hour * 60 + minute
                take(match, as: .time)
            } else if spoken, let match = firstMatch(pattern: #"\bat\s+(1[0-2]|0?[1-9])\b"#, in: working) {
                let hour = Int(substring(working, range: match.range(at: 1))) ?? 0
                detectedStartMinute = (hour == 12 ? 12 : hour <= 6 ? hour + 12 : hour) * 60
                take(match, as: .time)
            }
        }

        // 4. The place: "at Pure Gym", "@ home". After the time, so "at 18:00" is never a place.
        if readsPlace, !ignoring.contains(.place) {
            working = working.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if let match = firstMatch(pattern: #"(\bat\s+|@\s*)([^,@]+?)(?=\s+with\b|\s*,|$)"#, in: working) {
                let marker = substring(working, range: match.range(at: 1))
                let name = substring(working, range: match.range(at: 2))
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
                // After "at", only a name: "look at the report" has no place in it.
                let isName = marker.hasPrefix("@") || name.first?.isUppercase == true
                if isName, !name.isEmpty, name.count <= 40, name.split(separator: " ").count <= 5 {
                    detectedPlace = name
                    take(match, as: .place)
                }
            }
        }

        guard detectedDayOffset != nil || detectedStartMinute != nil || detectedDuration != nil || detectedPlace != nil else {
            return nil
        }

        // Connectors left hanging ("at", "for", "on") and doubled spaces go.
        working = working.replacingOccurrences(
            of: #"\s+(?:at|for|on)\s*$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        working = working.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        let cleaned = working.trimmingCharacters(in: .whitespacesAndNewlines)

        return ParsedTaskDetails(
            cleanedTitle: cleaned.isEmpty ? trimmed : cleaned,
            startMinute: detectedStartMinute,
            durationMinutes: detectedDuration,
            dayOffset: detectedDayOffset,
            place: detectedPlace,
            matchedText: matched
        )
    }

    private static func hourMinutes(_ match: NSTextCheckingResult, in text: String) -> Int {
        let hours = Int(substring(text, range: match.range(at: 1))) ?? 0
        let minutes = Int(substring(text, range: match.range(at: 2))) ?? 0
        return hours * 60 + minutes
    }

    /// Sunday is 1, as `Calendar` counts.
    private static func weekdayNumber(_ name: String) -> Int? {
        switch name.lowercased().prefix(3) {
        case "sun": 1
        case "mon": 2
        case "tue": 3
        case "wed": 4
        case "thu": 5
        case "fri": 6
        case "sat": 7
        default: nil
        }
    }

    /// Each pattern is compiled once: the add sheet reads the line on every keystroke.
    private static let compiled = Mutex<[String: NSRegularExpression]>([:])

    private static func firstMatch(pattern: String, in text: String) -> NSTextCheckingResult? {
        let cached = compiled.withLock { $0[pattern] }
        guard let regex = cached ?? (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])) else {
            return nil
        }
        if cached == nil { compiled.withLock { $0[pattern] = regex } }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range)
    }

    private static func substring(_ text: String, range: NSRange) -> String {
        guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return "" }
        return String(text[swiftRange])
    }

    private static func removing(range: NSRange, from text: String) -> String {
        guard let swiftRange = Range(range, in: text) else { return text }
        var copy = text
        copy.replaceSubrange(swiftRange, with: " ")
        return copy
    }
}
