import EventKit
import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class EventKitImporter {
    static let shared = EventKitImporter()

    private let store = EKEventStore()
    /// Off when the app runs on made-up tasks (the demo launches), so they never reach the real
    /// Calendar. Reading still works.
    static var writesToCalendar = true
    /// Off in the setup rehearsal, which shows made-up events instead: its screens never carry
    /// the real calendar's events.
    static var readsCalendar = true
    var hasCalendarAccess = false
    var hasRemindersAccess = false

    private init() {
        refreshPermissions()
    }

    func refreshPermissions() {
        let calStatus = EKEventStore.authorizationStatus(for: .event)
        hasCalendarAccess = calStatus == .fullAccess || calStatus == .writeOnly
        let remStatus = EKEventStore.authorizationStatus(for: .reminder)
        hasRemindersAccess = remStatus == .fullAccess
    }

    func requestCalendarAccess() async -> Bool {
        do {
            let granted = try await store.requestFullAccessToEvents()
            refreshPermissions()
            return granted
        } catch {
            refreshPermissions()
            return false
        }
    }

    func requestRemindersAccess() async -> Bool {
        do {
            let granted = try await store.requestFullAccessToReminders()
            refreshPermissions()
            return granted
        } catch {
            refreshPermissions()
            return false
        }
    }

    /// True while an import is running. Two overlapping runs (launch + Settings "Sync now", for example)
    /// would both read the store before either saved and insert the same events twice.
    private var isImporting = false

    func importUpcomingItems(into context: ModelContext, importCalendars: Bool, importReminders: Bool) async {
        guard Self.readsCalendar, !isImporting else { return }
        isImporting = true
        defer { isImporting = false }
        refreshPermissions()
        let existingDescriptor = FetchDescriptor<PlannerTask>()
        let existingTasks = (try? context.fetch(existingDescriptor)) ?? []
        var existingByExternalID: [String: PlannerTask] = [:]
        for task in existingTasks {
            if let extID = task.externalIdentifier {
                existingByExternalID[extID] = task
            }
        }

        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())) ?? Date()
        let end = calendar.date(byAdding: .day, value: 14, to: start) ?? Date()

        if importCalendars && hasCalendarAccess {
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            let events = store.events(matching: predicate).compactMap { CalendarSync.Event($0, calendar: calendar) }
            // A deletion is only believed when the calendar could be read in full: with add-only
            // access every event would look deleted.
            let canRead = EKEventStore.authorizationStatus(for: .event) == .fullAccess
            CalendarSync.apply(
                events,
                window: DayKeyFormatter.string(from: start, calendar: calendar)...DayKeyFormatter.string(from: end, calendar: calendar),
                removesMissing: canRead,
                to: existingTasks,
                in: context
            )
        }

        if importReminders && hasRemindersAccess {
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
            let reminders: [EKReminder] = await withCheckedContinuation { continuation in
                store.fetchReminders(matching: predicate) { result in
                    continuation.resume(returning: result ?? [])
                }
            }

            for reminder in reminders {
                let remID = "rem-\(reminder.calendarItemIdentifier)"
                let dueDate = reminder.dueDateComponents.flatMap { calendar.date(from: $0) }
                let dayKey = dueDate.map { DayKeyFormatter.string(from: $0, calendar: calendar) }
                let hasTime = reminder.dueDateComponents?.hour != nil
                let startMinute = (dueDate != nil && hasTime) ? DayKeyFormatter.minuteOfDay(from: dueDate!, calendar: calendar) : nil
                let isAllDay = dayKey != nil && !hasTime

                // Like an event: copied once, then left to the user.
                if existingByExternalID[remID] == nil {
                    let imported = PlannerTask(
                        title: reminder.title ?? "Reminder",
                        notes: reminder.notes ?? "",
                        iconName: IconSuggestionEngine.suggestSymbol(for: reminder.title ?? ""),
                        dayKey: dayKey,
                        startMinuteOfDay: startMinute,
                        durationMinutes: 15,
                        isAllDay: isAllDay,
                        energyImpact: .neutral,
                        alertOffsets: [],
                        alertAtEnd: false,
                        externalSource: .appleReminders,
                        externalIdentifier: remID
                    )
                    context.insert(imported)
                }
            }
        }

        TaskDeduplicator.removeDuplicates(in: context)
        try? context.save()
    }

    // MARK: - Writing to Calendar

    private var canWrite: Bool {
        Self.writesToCalendar
            && AppPreferences.shared.importCalendarsEnabled
            && EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    /// Writes the copies changed here (moved, stretched, renamed, notes) to their events, after
    /// every save. A copy that can't be written is kept apart from then on, as it is here.
    func writeChanges(in context: ModelContext) {
        guard canWrite else { return }
        let tasks = (try? context.fetch(FetchDescriptor<PlannerTask>())) ?? []
        let defaults = SharedContainer.sharedDefaults
        guard let stored = defaults.stringArray(forKey: CalendarSync.keptApartKey) else {
            // The first run with two-way sync: what was changed before stays apart.
            let before = CalendarSync.changedHere(tasks, keptApart: []).map(\.id.uuidString)
            defaults.set(before, forKey: CalendarSync.keptApartKey)
            return
        }
        var keptApart = Set(stored)
        var wrote = false
        for task in CalendarSync.changedHere(tasks, keptApart: keptApart) {
            guard let event = event(for: task), event.calendar.allowsContentModifications,
                  let dayKey = task.dayKey, let day = DayKeyFormatter.date(from: dayKey) else {
                keptApart.insert(task.id.uuidString)
                continue
            }
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: day)
            event.title = task.title
            event.notes = task.notes.isEmpty ? nil : task.notes
            if task.isAllDay {
                event.isAllDay = true
                event.startDate = start
                event.endDate = start
            } else {
                event.isAllDay = false
                let begins = start.addingTimeInterval(TimeInterval((task.startMinuteOfDay ?? 0) * 60))
                event.startDate = begins
                event.endDate = begins.addingTimeInterval(TimeInterval(max(1, task.durationMinutes) * 60))
            }
            do {
                try store.save(event, span: .thisEvent, commit: false)
                task.externalFingerprint = CalendarSync.fingerprint(of: task)
                wrote = true
            } catch {
                store.reset()
                keptApart.insert(task.id.uuidString)
            }
        }
        if wrote {
            try? store.commit()
            try? context.save()
        }
        if keptApart != Set(stored) {
            defaults.set(Array(keptApart), forKey: CalendarSync.keptApartKey)
        }
    }

    /// Whether deleting this copy can delete its event too.
    func canDeleteEvent(of task: PlannerTask) -> Bool {
        guard canWrite, task.externalSource == .appleCalendar, let event = event(for: task) else { return false }
        return event.calendar.allowsContentModifications
    }

    /// Whether the copy is one time of a repeating event, of which only that time is deleted.
    func isRepeating(_ task: PlannerTask) -> Bool {
        guard canWrite, let event = event(for: task) else { return false }
        return event.hasRecurrenceRules || event.isDetached
    }

    /// Deletes the copy's event, this time only. False if Calendar refused.
    func deleteEvent(of task: PlannerTask) -> Bool {
        guard canWrite, let event = event(for: task), event.calendar.allowsContentModifications else { return false }
        do {
            try store.remove(event, span: .thisEvent, commit: true)
            return true
        } catch {
            store.reset()
            return false
        }
    }

    /// The event a copy stands for, found on the day Calendar last had it.
    private func event(for task: PlannerTask) -> EKEvent? {
        guard let key = task.externalIdentifier, let reference = CalendarSync.eventReference(from: key) else { return nil }
        let calendar = Calendar.current
        if let dayKey = CalendarSync.calendarDay(of: task) ?? reference.day,
           let day = DayKeyFormatter.date(from: dayKey, calendar: calendar),
           let from = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: day)),
           let to = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: day)) {
            let matches = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
                .filter { $0.eventIdentifier == reference.id }
            if let wanted = reference.day,
               let time = matches.first(where: { DayKeyFormatter.string(from: $0.occurrenceDate ?? $0.startDate, calendar: calendar) == wanted }) {
                return time
            }
            if matches.count == 1 { return matches[0] }
        }
        guard let single = store.event(withIdentifier: reference.id), !single.hasRecurrenceRules else { return nil }
        return single
    }
}
