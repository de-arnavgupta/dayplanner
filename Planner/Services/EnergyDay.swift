import Foundation

/// A day's energy in words (7.10): how many hours are tiring and how many restful, the longest
/// stretch of tiring hours, and whether the day has more of them than the person wants.
/// Wake Up and Bedtime are left out.
nonisolated struct EnergyDay: Equatable, Sendable {
    struct Stretch: Equatable, Sendable {
        let start: Int
        let minutes: Int
    }

    let tiringMinutes: Int
    let restfulMinutes: Int
    /// The longest run of tiring tasks with no more than a quarter of an hour between them.
    let longestTiring: Stretch?
    let limitHours: Int

    /// Two hours or more of tiring tasks back to back are worth a word.
    static let notableStretch = 120

    var isOver: Bool { tiringMinutes > limitHours * 60 }

    static func make(blocks: [TimelineRenderBlock], limitHours: Int) -> EnergyDay {
        let counted = blocks.filter { !$0.isBookendAnchor }
        let tiring = counted.filter { $0.energyImpact.feel == .tiring }.sorted { $0.startMinute < $1.startMinute }
        let restful = counted.filter { $0.energyImpact.feel == .restful }

        var longest: Stretch?
        var runStart: Int?
        var runEnd = 0
        func close() {
            guard let start = runStart else { return }
            let stretch = Stretch(start: start, minutes: runEnd - start)
            if stretch.minutes > (longest?.minutes ?? 0) { longest = stretch }
        }
        for block in tiring {
            let end = block.startMinute + block.durationMinutes
            if let _ = runStart, block.startMinute <= runEnd + 15 {
                runEnd = max(runEnd, end)
            } else {
                close()
                runStart = block.startMinute
                runEnd = end
            }
        }
        close()

        return EnergyDay(
            tiringMinutes: tiring.reduce(0) { $0 + $1.durationMinutes },
            restfulMinutes: restful.reduce(0) { $0 + $1.durationMinutes },
            longestTiring: longest,
            limitHours: max(1, limitHours)
        )
    }

    /// "4 hours tiring, 2 hours restful."
    var plannedSentence: String {
        switch (tiringMinutes > 0, restfulMinutes > 0) {
        case (true, true): "\(Self.hours(tiringMinutes)) tiring, \(Self.hours(restfulMinutes)) restful."
        case (true, false): "\(Self.hours(tiringMinutes)) tiring, nothing restful."
        case (false, true): "Nothing tiring, \(Self.hours(restfulMinutes)) restful."
        case (false, false): "Nothing marked tiring or restful."
        }
    }

    /// "3 tiring hours in a row from 14:00.", when there is such a stretch.
    var stretchSentence: String? {
        guard let stretch = longestTiring, stretch.minutes >= Self.notableStretch else { return nil }
        return "\(Self.hours(stretch.minutes, unit: "tiring")) in a row from \(DayKeyFormatter.formatTime(minuteOfDay: stretch.start))."
    }

    /// What the day's list says, if anything: too many tiring hours first, else a long stretch.
    var notice: String? {
        if isOver {
            return "\(Self.hours(tiringMinutes, unit: "tiring")), over your limit of \(limitHours)"
        }
        if let stretch = longestTiring, stretch.minutes >= Self.notableStretch {
            return "\(Self.hours(stretch.minutes, unit: "tiring")) in a row from \(DayKeyFormatter.formatTime(minuteOfDay: stretch.start))"
        }
        return nil
    }

    /// Hours in words, to the nearest half: "1 hour", "2½ hours", "½ hour", or minutes below that.
    /// With a unit, it goes between the number and "hours": "3 tiring hours".
    static func hours(_ minutes: Int, unit: String? = nil) -> String {
        let between = unit.map { " \($0)" } ?? ""
        if minutes < 25 {
            return unit == nil ? "\(minutes) min" : "\(minutes) min\(between)"
        }
        let halves = Int((Double(minutes) / 30).rounded())
        let whole = halves / 2
        let half = halves % 2 == 1
        let number = whole == 0 ? "½" : (half ? "\(whole)½" : "\(whole)")
        let noun = (whole == 1 && !half) || whole == 0 ? "hour" : "hours"
        return "\(number)\(between) \(noun)"
    }
}

extension EnergyFeel {
    private static let tiringWords: Set<String> = [
        "gym", "workout", "run", "running", "training", "hiit", "lift", "lifting", "crossfit", "spin",
        "exam", "exams", "deadline", "presentation", "pitch", "interview", "report", "taxes", "tax",
        "study", "revise", "revision", "assignment", "essay", "thesis", "move", "moving", "commute",
        "audit", "budget", "review", "meeting", "meetings", "workshop", "shift", "overtime",
    ]
    private static let restfulWords: Set<String> = [
        "walk", "nap", "meditate", "meditation", "yoga", "stretch", "stretching", "read", "reading",
        "bath", "massage", "spa", "break", "rest", "relax", "music", "podcast", "movie", "film",
        "coffee", "tea", "lunch", "picnic", "garden", "gardening", "journal", "breathe", "breathing",
        "sauna", "swim", "beach", "park",
    ]

    /// What a title suggests a task feels like: from its words first ("gym" is tiring, "yoga"
    /// restful), else from its type where the type says it (work is tiring). Nothing when unsure.
    static func suggested(forTitle title: String) -> EnergyFeel? {
        let words = title.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let tiring = words.contains(where: tiringWords.contains)
        let restful = words.contains(where: restfulWords.contains)
        if tiring != restful { return tiring ? .tiring : .restful }
        if tiring && restful { return nil }
        switch IconSuggestionEngine.suggestion(for: title)?.category {
        case .work: return .tiring
        default: return nil
        }
    }
}
