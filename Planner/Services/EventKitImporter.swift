import EventKit
import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class EventKitImporter {
    static let shared = EventKitImporter()

    private let store = EKEventStore()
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
        guard !isImporting else { return }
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
}
