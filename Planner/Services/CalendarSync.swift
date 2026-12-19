import EventKit
import Foundation
import SwiftData

/// Keeps copied calendar events in step with Calendar, both ways (user's choice, 19 Dec 2026):
/// - a new event is copied in;
/// - a copy moved, renamed or changed here is written to its event (`EventKitImporter.writeChanges`);
/// - deleting a copy here asks whether to delete the event too;
/// - an event changed in Calendar changes its copy, unless the copy was changed here (moved,
///   renamed, ticked or deleted), which is then left as the user made it;
/// - an event deleted in Calendar takes its copy with it, unless the copy was ticked as done.
/// Each copy remembers what the event looked like when last read (`externalFingerprint`).
enum CalendarSync {
    /// An event as read from Calendar, apart from EventKit so the rules can be tested.
    struct Event: Equatable {
        /// What the copy is found by: the event, and for a repeating one which time it is.
        let key: String
        /// Keys the copy may carry from older versions of the app.
        var legacyKeys: [String] = []
        let title: String
        let notes: String
        let dayKey: String
        let startMinute: Int?
        let durationMinutes: Int
        let isAllDay: Bool

        var fingerprint: String {
            CalendarSync.fingerprint(title: title, notes: notes, dayKey: dayKey, startMinute: startMinute, durationMinutes: durationMinutes, isAllDay: isAllDay)
        }
    }

    static func fingerprint(title: String, notes: String, dayKey: String, startMinute: Int?, durationMinutes: Int, isAllDay: Bool) -> String {
        [title, notes, dayKey, startMinute.map(String.init) ?? "-", String(durationMinutes), isAllDay ? "1" : "0"]
            .joined(separator: "\u{1F}")
    }

    /// The copy as it is now, in the same form.
    static func fingerprint(of task: PlannerTask) -> String {
        fingerprint(title: task.title, notes: task.notes, dayKey: task.dayKey ?? "", startMinute: task.startMinuteOfDay, durationMinutes: task.durationMinutes, isAllDay: task.isAllDay)
    }

    /// The day the event was on when last read: from the fingerprint, or from an older key.
    static func calendarDay(of task: PlannerTask) -> String? {
        if let print = task.externalFingerprint {
            let parts = print.components(separatedBy: "\u{1F}")
            return parts.count > 2 ? parts[2] : nil
        }
        // Only Calendar's own keys: the demo's made-up events are never taken for deleted ones.
        guard let key = task.externalIdentifier, key.hasPrefix("cal-"), key.count > 10 else { return nil }
        let suffix = String(key.suffix(10))
        return DayKeyFormatter.date(from: suffix) == nil ? nil : suffix
    }

    /// The event a copy stands for: its identifier, and for one time of a repeating event (or a
    /// key from an older version) the day that ends the key.
    static func eventReference(from key: String) -> (id: String, day: String?)? {
        guard key.hasPrefix("cal-") else { return nil }
        let rest = String(key.dropFirst(4))
        if rest.count > 11 {
            let suffix = String(rest.suffix(10))
            let dash = rest[rest.index(rest.endIndex, offsetBy: -11)]
            if dash == "-", DayKeyFormatter.date(from: suffix) != nil {
                return (String(rest.dropLast(11)), suffix)
            }
        }
        return rest.isEmpty ? nil : (rest, nil)
    }

    /// Copies changed here since Calendar was last read, to be written to their events: on a day
    /// (the Inbox has no place in Calendar), not deleted here, read at least once with this
    /// version's fingerprint, and not among those kept apart.
    static func changedHere(_ tasks: [PlannerTask], keptApart: Set<String>) -> [PlannerTask] {
        tasks.filter { task in
            task.externalSource == .appleCalendar
                && !task.isHiddenLocally
                && task.dayKey != nil
                && task.externalFingerprint != nil
                && task.externalFingerprint != fingerprint(of: task)
                && !keptApart.contains(task.id.uuidString)
        }
    }

    /// Where the IDs of copies that are never written to Calendar are kept. Absent until the first
    /// run with two-way sync, which puts there every copy already changed here: those were changed
    /// when copies were apart from Calendar, so they stay apart. Copies whose event can't be
    /// changed (a subscribed calendar, Birthdays) or that went to the Inbox join them.
    static let keptApartKey = "calendarCopiesKeptApart"

    @MainActor
    static func apply(
        _ events: [Event],
        window: ClosedRange<String>,
        removesMissing: Bool,
        to tasks: [PlannerTask],
        in context: ModelContext
    ) {
        var byKey: [String: PlannerTask] = [:]
        for task in tasks where task.externalSource == .appleCalendar {
            if let key = task.externalIdentifier { byKey[key] = task }
        }
        var seen = Set<ObjectIdentifier>()

        for event in events {
            let found = byKey[event.key] ?? event.legacyKeys.lazy.compactMap { byKey[$0] }.first
            guard let task = found else {
                let copy = PlannerTask(
                    title: event.title,
                    notes: event.notes,
                    iconName: IconSuggestionEngine.suggestSymbol(for: event.title),
                    dayKey: event.dayKey,
                    startMinuteOfDay: event.startMinute,
                    durationMinutes: event.durationMinutes,
                    isAllDay: event.isAllDay,
                    energyImpact: .neutral,
                    alertOffsets: [],
                    alertAtEnd: false,
                    externalSource: .appleCalendar,
                    externalIdentifier: event.key
                )
                copy.externalFingerprint = event.fingerprint
                context.insert(copy)
                byKey[event.key] = copy
                seen.insert(ObjectIdentifier(copy))
                continue
            }
            seen.insert(ObjectIdentifier(task))
            if task.externalIdentifier != event.key {
                byKey[event.key] = task
                task.externalIdentifier = event.key
            }
            let latest = event.fingerprint
            guard task.externalFingerprint != latest else { continue }
            // Changed in Calendar. The copy follows only if nobody touched it here. A copy from
            // before fingerprints is taken as it is: it may have been moved here.
            let untouched = task.externalFingerprint == fingerprint(of: task)
                && !task.isHiddenLocally
                && !task.isCompleted(on: task.dayKey ?? event.dayKey)
            if untouched {
                if task.title != event.title {
                    task.iconName = IconSuggestionEngine.suggestSymbol(for: event.title)
                }
                task.title = event.title
                task.notes = event.notes
                task.dayKey = event.dayKey
                task.startMinuteOfDay = event.startMinute
                task.durationMinutes = event.durationMinutes
                task.isAllDay = event.isAllDay
            }
            task.externalFingerprint = latest
        }

        guard removesMissing else { return }
        for task in tasks where task.externalSource == .appleCalendar && !seen.contains(ObjectIdentifier(task)) {
            // Only events in the days that were read can be said to be gone.
            guard let day = calendarDay(of: task), window.contains(day) else { continue }
            // A ticked copy is kept, as a record of what was done.
            if !task.isHiddenLocally && task.isCompleted(on: task.dayKey ?? day) { continue }
            context.delete(task)
        }
    }
}

extension CalendarSync.Event {
    /// A repeating event is found by which of its times it is (`occurrenceDate`, its original day),
    /// so moving one time in Calendar moves its copy rather than making a second.
    init?(_ event: EKEvent, calendar: Calendar) {
        guard let id = event.eventIdentifier, let start = event.startDate, let end = event.endDate else { return nil }
        let startDay = DayKeyFormatter.string(from: start, calendar: calendar)
        let repeats = event.hasRecurrenceRules || event.isDetached
        if repeats {
            let original = DayKeyFormatter.string(from: event.occurrenceDate ?? start, calendar: calendar)
            key = "cal-\(id)-\(original)"
            legacyKeys = original == startDay ? [] : ["cal-\(id)-\(startDay)"]
        } else {
            key = "cal-\(id)"
            legacyKeys = ["cal-\(id)-\(startDay)"]
        }
        title = event.title ?? "Calendar Event"
        notes = event.notes ?? ""
        dayKey = startDay
        startMinute = event.isAllDay ? nil : DayKeyFormatter.minuteOfDay(from: start, calendar: calendar)
        durationMinutes = max(15, Int(end.timeIntervalSince(start) / 60))
        isAllDay = event.isAllDay
    }
}
