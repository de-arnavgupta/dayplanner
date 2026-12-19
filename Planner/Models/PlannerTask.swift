import Foundation
import SwiftData

nonisolated enum RecurrenceFrequency: String, CaseIterable, Codable, Identifiable, Sendable {
    case none
    case daily
    case weekdays
    case weekends
    case weekly
    /// On the chosen days of every other week, counted from the week the task starts (MED-4.3).
    case everyTwoWeeks = "biweekly"
    case monthly
    /// On the same date each year: birthdays, renewals (MED-4.3).
    case yearly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: "Does Not Repeat"
        case .daily: "Every Day"
        case .weekdays: "Weekdays (Mon–Fri)"
        case .weekends: "Weekends (Sat–Sun)"
        case .weekly: "Every Week"
        case .everyTwoWeeks: "Every 2 Weeks"
        case .monthly: "Every Month"
        case .yearly: "Every Year"
        }
    }

    /// The name alone, for a menu or a chip: "Weekdays" for "Weekdays (Mon–Fri)".
    var shortName: String {
        displayName.components(separatedBy: " (").first ?? displayName
    }

    /// Repeats that fall on chosen days of the week.
    var takesWeekdays: Bool { self == .weekly || self == .everyTwoWeeks }
}

nonisolated enum EnergyImpact: String, CaseIterable, Codable, Identifiable, Sendable {
    case rechargingHigh
    case rechargingLow
    case neutral
    case drainingLow
    case drainingMedium
    case drainingHigh

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rechargingHigh: "Deep Recharge"
        case .rechargingLow: "Light Recharge"
        case .neutral: "Neutral"
        case .drainingLow: "Light Effort"
        case .drainingMedium: "Moderate Focus"
        case .drainingHigh: "Heavy Effort"
        }
    }

    /// The choice as the editor menu lists it, with its rate spelled out.
    var menuLabel: String {
        switch self {
        case .neutral: displayName
        default: "\(displayName), \(hourlyDelta < 0 ? "+" : "−")\(Int(abs(hourlyDelta))) per hour"
        }
    }

    var shortLabel: String {
        switch self {
        case .rechargingHigh: "+20/hr"
        case .rechargingLow: "+10/hr"
        case .neutral: "0"
        case .drainingLow: "-10/hr"
        case .drainingMedium: "-20/hr"
        case .drainingHigh: "-30/hr"
        }
    }

    /// Positive points represent energy cost (drain), negative points represent recharge.
    var hourlyDelta: Double {
        switch self {
        case .rechargingHigh: -20
        case .rechargingLow: -10
        case .neutral: 0
        case .drainingLow: 10
        case .drainingMedium: 20
        case .drainingHigh: 30
        }
    }

    /// How the task feels, in the one word the app uses (7.10): the six stored levels read as
    /// three. Light effort is not tiring.
    var feel: EnergyFeel {
        switch self {
        case .rechargingHigh, .rechargingLow: .restful
        case .neutral, .drainingLow: .neutral
        case .drainingMedium, .drainingHigh: .tiring
        }
    }

    func points(forDurationMinutes minutes: Int) -> Int {
        guard hourlyDelta != 0 else { return 0 }
        let raw = (Double(max(5, minutes)) / 60.0) * hourlyDelta
        return Int(raw.rounded())
    }
}

/// Restful, Neutral or Tiring: how a task is marked when Energy is on.
nonisolated enum EnergyFeel: String, CaseIterable, Identifiable, Sendable {
    case restful
    case neutral
    case tiring

    var id: String { rawValue }

    var name: String {
        switch self {
        case .restful: "Restful"
        case .neutral: "Neutral"
        case .tiring: "Tiring"
        }
    }

    /// The level stored for a task marked this way. A task already stored at a level that reads
    /// as this feel keeps it.
    var storedImpact: EnergyImpact {
        switch self {
        case .restful: .rechargingLow
        case .neutral: .neutral
        case .tiring: .drainingMedium
        }
    }
}

nonisolated enum TimelinePerspective: String, CaseIterable, Codable, Identifiable, Sendable {
    case daily
    case weekly
    case monthly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .daily: "Day"
        case .weekly: "Week"
        case .monthly: "Month"
        }
    }
}

nonisolated enum ExternalTaskSource: String, Codable, Sendable {
    case native
    case appleCalendar
    case appleReminders
}

@Model
final class TaskSubtask {
    var id: UUID = UUID()
    var title: String = ""
    var isCompleted: Bool = false
    var sortOrder: Int = 0
    var startMinuteOfDay: Int?
    var parentTask: PlannerTask?

    init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        sortOrder: Int = 0,
        startMinuteOfDay: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.sortOrder = sortOrder
        self.startMinuteOfDay = startMinuteOfDay
    }

    /// The title without a start time typed into it. Subtasks made by dragging a task in used to be
    /// saved as "6:00 · walk"; the time is now shown beside the title from `startMinuteOfDay`.
    var displayTitle: String {
        Self.displayTitle(title, startMinuteOfDay: startMinuteOfDay)
    }

    nonisolated static func displayTitle(_ title: String, startMinuteOfDay: Int?) -> String {
        guard let startMinuteOfDay else { return title }
        let prefix = "\(DayKeyFormatter.formatTime(minuteOfDay: startMinuteOfDay)) · "
        return title.hasPrefix(prefix) ? String(title.dropFirst(prefix.count)) : title
    }
}

@Model
final class PlannerTask {
    var id: UUID = UUID()
    var title: String = ""
    var notes: String = ""
    var iconName: String = "checklist"
    /// Always the category's colour: set through `category`, kept here for the widgets, the Lock
    /// Screen and backups, which read a colour, not a category.
    var colorToken: String = TaskPaletteColor.appDefault.rawValue
    /// A `TaskCategory`; empty in tasks made before categories, which are given one at launch.
    var categoryRaw: String = ""
    /// Canonical yyyy-MM-dd string in user's local calendar. `nil` indicates an Inbox item.
    var dayKey: String?
    /// Minutes from midnight (`0...1439`). `nil` when All-Day or Inbox.
    var startMinuteOfDay: Int?
    var durationMinutes: Int = 15
    var isCompleted: Bool = false
    var isAllDay: Bool = false
    var isBookendAnchor: Bool = false
    var allDayOrder: Int = 0
    var inboxOrder: Int = 0

    var recurrenceRaw: String = RecurrenceFrequency.none.rawValue
    var recurrenceEndDayKey: String?
    /// For Every Week and Every 2 Weeks: the days it falls on, as `Calendar` weekdays (1 is Sunday).
    /// Empty means the weekday of its first day, as before days could be chosen.
    var recurrenceWeekdays: [Int] = []
    var excludedDayKeys: [String] = []
    var completedDayKeys: [String] = []

    var energyImpactRaw: String = EnergyImpact.neutral.rawValue
    /// Offsets relative to start time in minutes (`0` = at start, `durationMinutes` = at end, `-5` = 5 min before).
    var alertOffsets: [Int] = [0]
    var alertAtEnd: Bool = true
    /// An all-day task's one alert (MED-4.5). Off for tasks made before it existed.
    var allDayAlertOn: Bool = false
    /// When it goes off, in minutes from midnight; nil means at that day's Wake Up.
    var allDayAlertMinute: Int?
    var customSoundName: String = "Chime"
    /// Where it happens, as typed ("Pure Gym"); nil for none. Optional, as tasks made before it have none.
    var location: String?

    var externalSourceRaw: String = ExternalTaskSource.native.rawValue
    var externalIdentifier: String?
    /// A copied calendar event as Calendar last had it (`CalendarSync`): a change made in Calendar
    /// reaches the copy only if the copy still matches this, so a move made here is never undone.
    var externalFingerprint: String?
    var isHiddenLocally: Bool = false
    var createdAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \TaskSubtask.parentTask)
    var subtasks: [TaskSubtask] = []

    init(
        id: UUID = UUID(),
        title: String,
        notes: String = "",
        iconName: String = "checklist",
        category: TaskCategory? = nil,
        dayKey: String? = nil,
        startMinuteOfDay: Int? = nil,
        durationMinutes: Int = 15,
        isCompleted: Bool = false,
        isAllDay: Bool = false,
        isBookendAnchor: Bool = false,
        allDayOrder: Int = 0,
        inboxOrder: Int = 0,
        recurrence: RecurrenceFrequency = .none,
        recurrenceEndDayKey: String? = nil,
        energyImpact: EnergyImpact = .neutral,
        alertOffsets: [Int] = [0],
        alertAtEnd: Bool = true,
        externalSource: ExternalTaskSource = .native,
        externalIdentifier: String? = nil
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.iconName = iconName
        self.dayKey = dayKey
        self.startMinuteOfDay = startMinuteOfDay
        self.durationMinutes = durationMinutes
        self.isCompleted = isCompleted
        self.isAllDay = isAllDay
        self.isBookendAnchor = isBookendAnchor
        self.allDayOrder = allDayOrder
        self.inboxOrder = inboxOrder
        self.recurrenceRaw = recurrence.rawValue
        self.recurrenceEndDayKey = recurrenceEndDayKey
        self.energyImpactRaw = energyImpact.rawValue
        self.alertOffsets = alertOffsets
        self.alertAtEnd = alertAtEnd
        self.externalSourceRaw = externalSource.rawValue
        self.externalIdentifier = externalIdentifier
        // Given, or guessed from the title; the colour follows.
        self.category = category ?? TaskCategory.guess(title: title, isBookendAnchor: isBookendAnchor)
    }

    /// What kind of task this is. Setting it sets the colour too.
    var category: TaskCategory {
        get { TaskCategory(rawValue: categoryRaw) ?? TaskCategory.guess(title: title, isBookendAnchor: isBookendAnchor) }
        set {
            categoryRaw = newValue.rawValue
            colorToken = newValue.colorToken
        }
    }

    var recurrence: RecurrenceFrequency {
        get { RecurrenceFrequency(rawValue: recurrenceRaw) ?? .none }
        set { recurrenceRaw = newValue.rawValue }
    }

    var energyImpact: EnergyImpact {
        get { EnergyImpact(rawValue: energyImpactRaw) ?? .neutral }
        set { energyImpactRaw = newValue.rawValue }
    }

    var externalSource: ExternalTaskSource {
        get { ExternalTaskSource(rawValue: externalSourceRaw) ?? .native }
        set { externalSourceRaw = newValue.rawValue }
    }

    var isExternal: Bool {
        externalSource != .native
    }

    var isInbox: Bool {
        dayKey == nil
    }

    var sortedSubtasks: [TaskSubtask] {
        subtasks.sorted { lhs, rhs in
            switch (lhs.startMinuteOfDay, rhs.startMinuteOfDay) {
            case let (l?, r?):
                if l != r { return l < r }
                return lhs.sortOrder < rhs.sortOrder
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return lhs.sortOrder < rhs.sortOrder
            }
        }
    }

    func isCompleted(on targetDayKey: String) -> Bool {
        if recurrence == .none {
            return isCompleted
        }
        return completedDayKeys.contains(targetDayKey)
    }

    func toggleCompleted(on targetDayKey: String) {
        if recurrence == .none {
            isCompleted.toggle()
        } else if let idx = completedDayKeys.firstIndex(of: targetDayKey) {
            completedDayKeys.remove(at: idx)
        } else {
            completedDayKeys.append(targetDayKey)
        }
    }

    func occurs(on date: Date, calendar: Calendar = .current) -> Bool {
        guard !isHiddenLocally, let originKey = dayKey, let originDate = DayKeyFormatter.date(from: originKey, calendar: calendar) else {
            return false
        }
        let targetKey = DayKeyFormatter.string(from: date, calendar: calendar)
        if excludedDayKeys.contains(targetKey) {
            return false
        }
        // Its own first day always counts, even when it is not one of the chosen weekdays.
        if recurrence == .none || originKey == targetKey {
            return originKey == targetKey
        }
        let startDay = calendar.startOfDay(for: originDate)
        let targetDay = calendar.startOfDay(for: date)
        // Wake Up and Bedtime frame every day, the ones before they were set up included. A task
        // that repeats starts on its first day.
        guard isBookendAnchor || targetDay >= startDay else { return false }
        if let endKey = recurrenceEndDayKey, let endDate = DayKeyFormatter.date(from: endKey, calendar: calendar),
           targetDay > calendar.startOfDay(for: endDate) {
            return false
        }

        let weekday = calendar.component(.weekday, from: targetDay)
        switch recurrence {
        case .none:
            return originKey == targetKey
        case .daily:
            return true
        case .weekdays:
            return (2...6).contains(weekday)
        case .weekends:
            return weekday == 1 || weekday == 7
        case .weekly:
            return repeatWeekdays(calendar: calendar).contains(weekday)
        case .everyTwoWeeks:
            guard repeatWeekdays(calendar: calendar).contains(weekday),
                  let firstWeek = calendar.dateInterval(of: .weekOfYear, for: startDay)?.start,
                  let thisWeek = calendar.dateInterval(of: .weekOfYear, for: targetDay)?.start,
                  let days = calendar.dateComponents([.day], from: firstWeek, to: thisWeek).day
            else { return false }
            // Rounded: a week that crosses a clock change is a little more or less than 7 days.
            return Int((Double(days) / 7).rounded()) % 2 == 0
        case .monthly:
            return calendar.component(.day, from: targetDay) == calendar.component(.day, from: startDay)
        case .yearly:
            return calendar.component(.day, from: targetDay) == calendar.component(.day, from: startDay)
                && calendar.component(.month, from: targetDay) == calendar.component(.month, from: startDay)
        }
    }

    /// The weekdays a weekly repeat falls on: the chosen ones, or the weekday it starts on.
    func repeatWeekdays(calendar: Calendar = .current) -> Set<Int> {
        if !recurrenceWeekdays.isEmpty { return Set(recurrenceWeekdays) }
        guard let key = dayKey, let start = DayKeyFormatter.date(from: key, calendar: calendar) else { return [] }
        return [calendar.component(.weekday, from: start)]
    }

    /// The repeat in words: "Every Week on Mon, Wed", "Every Year, until 5 Jan 2028".
    func repeatWords(calendar: Calendar = .current) -> String {
        Self.repeatWords(recurrence, weekdays: repeatWeekdays(calendar: calendar), endDayKey: recurrenceEndDayKey, calendar: calendar)
    }

    static func repeatWords(_ frequency: RecurrenceFrequency, weekdays: Set<Int>, endDayKey: String?, calendar: Calendar = .current) -> String {
        guard frequency != .none else { return "Never" }
        var words = frequency.shortName
        if frequency.takesWeekdays, !weekdays.isEmpty {
            words += " on " + weekdayWords(weekdays, calendar: calendar)
        }
        if let endDayKey, let end = DayKeyFormatter.date(from: endDayKey, calendar: calendar) {
            words += ", until " + end.formatted(.dateTime.day().month(.abbreviated).year())
        }
        return words
    }

    /// "Mon, Wed, Fri" in the order the week starts where the person lives.
    static func weekdayWords(_ weekdays: Set<Int>, calendar: Calendar = .current) -> String {
        let symbols = calendar.shortWeekdaySymbols
        return orderedWeekdays(calendar: calendar).filter(weekdays.contains).map { symbols[$0 - 1] }.joined(separator: ", ")
    }

    /// The seven weekdays (1 is Sunday) starting from the first day of the week here.
    static func orderedWeekdays(calendar: Calendar = .current) -> [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }
}

nonisolated enum DayKeyFormatter {
    static func string(from date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    static func date(from dayKey: String, calendar: Calendar = .current) -> Date? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        comps.hour = 12
        return calendar.date(from: comps)
    }

    static func minuteOfDay(from date: Date, calendar: Calendar = .current) -> Int {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    static func secondOfDay(from date: Date, calendar: Calendar = .current) -> Int {
        let comps = calendar.dateComponents([.hour, .minute, .second], from: date)
        return (comps.hour ?? 0) * 3600 + (comps.minute ?? 0) * 60 + (comps.second ?? 0)
    }

    static func formatTime(minuteOfDay: Int, calendar: Calendar = .current) -> String {
        let clamped = max(0, min(1439, minuteOfDay))
        let hour = clamped / 60
        let minute = clamped % 60
        var comps = calendar.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour
        comps.minute = minute
        let date = calendar.date(from: comps) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// "8:00–9:00 (1h)": when a task runs and for how long.
    static func formatTimeRange(startMinute: Int, durationMinutes: Int, calendar: Calendar = .current) -> String {
        let start = formatTime(minuteOfDay: startMinute, calendar: calendar)
        let end = formatTime(minuteOfDay: (startMinute + durationMinutes) % 1440, calendar: calendar)
        return "\(start)–\(end) (\(formatDuration(minutes: durationMinutes)))"
    }

    /// A length the way the system writes one in the phone's language: "15 min", "1 hr, 30 min".
    static func formatDuration(minutes: Int) -> String {
        Duration.seconds(max(1, minutes) * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    /// A day with its month, and the year only when it is not this year: "18 Dec", "3 Jan 2025".
    static func shortDate(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return date.formatted(sameYear ? style : style.year())
    }
}
