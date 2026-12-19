import Foundation
import WidgetKit

nonisolated struct WidgetTaskItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let iconName: String
    let colorToken: String
    let startMinute: Int?
    let durationMinutes: Int
    let isCompleted: Bool
    let isAllDay: Bool
}

nonisolated struct WidgetDaySnapshot: Codable, Equatable, Sendable {
    /// The day's timed tasks, done or not, in order of time, without Wake Up and Bedtime. Readers
    /// take what is still ahead at their own moment with `upcoming(at:)`.
    var upcomingBlocks: [WidgetTaskItem]
    var inboxItems: [WidgetTaskItem]
    var dailyEnergyUsed: Int
    var dailyEnergyLimit: Int
    var updatedAt: Date
    /// The day the list is for (its start). A list from another day shows nothing, rather than
    /// yesterday's tasks under today's date. Missing in snapshots saved before it was added.
    var day: Date? = nil
    /// Wake Up and Bedtime, drawn on the widget's dial as on the app's, but never listed or ticked.
    /// Missing in snapshots saved before it was added.
    var bookends: [WidgetTaskItem]? = nil

    static let empty = WidgetDaySnapshot(
        upcomingBlocks: [],
        inboxItems: [],
        dailyEnergyUsed: 0,
        dailyEnergyLimit: 100,
        updatedAt: Date()
    )

    static let preview = WidgetDaySnapshot(
        upcomingBlocks: [
            WidgetTaskItem(
                id: UUID(),
                title: "Design Review",
                iconName: "laptopcomputer",
                colorToken: "sage",
                startMinute: 540,
                durationMinutes: 60,
                isCompleted: false,
                isAllDay: false
            ),
            WidgetTaskItem(
                id: UUID(),
                title: "Afternoon Walk",
                iconName: "figure.walk",
                colorToken: "sage",
                startMinute: 720,
                durationMinutes: 30,
                isCompleted: false,
                isAllDay: false
            ),
            WidgetTaskItem(
                id: UUID(),
                title: "Read Chapter 4",
                iconName: "book.fill",
                colorToken: "lavender",
                startMinute: 960,
                durationMinutes: 45,
                isCompleted: false,
                isAllDay: false
            )
        ],
        inboxItems: [
            WidgetTaskItem(
                id: UUID(),
                title: "Pick up coffee beans",
                iconName: "cup.and.saucer.fill",
                colorToken: "peach",
                startMinute: nil,
                durationMinutes: 15,
                isCompleted: false,
                isAllDay: false
            ),
            WidgetTaskItem(
                id: UUID(),
                title: "Reply to Alex",
                iconName: "envelope.fill",
                colorToken: "sky",
                startMinute: nil,
                durationMinutes: 15,
                isCompleted: false,
                isAllDay: false
            )
        ],
        dailyEnergyUsed: 45,
        dailyEnergyLimit: 100,
        updatedAt: Date()
    )
}

extension WidgetDaySnapshot {
    /// The tasks not done and not over at `date`, in order of time. Nothing if the list is for
    /// another day.
    nonisolated func upcoming(at date: Date, calendar: Calendar = .current) -> [WidgetTaskItem] {
        if let day, !calendar.isDate(day, inSameDayAs: date) { return [] }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return upcomingBlocks
            .filter { !$0.isCompleted && ($0.startMinute ?? 0) + max($0.durationMinutes, 1) > minute }
            .sorted { ($0.startMinute ?? 0, $0.durationMinutes) < ($1.startMinute ?? 0, $1.durationMinutes) }
    }

    /// When what `upcoming(at:)` says next changes after `date`: each task's start and end on the
    /// list's day, and the midnight that ends it. For a widget's timeline.
    nonisolated func changeTimes(after date: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: day ?? date)
        guard let midnight = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let minutes = upcomingBlocks.flatMap { item -> [Int] in
            guard let begin = item.startMinute else { return [] }
            return [begin, begin + max(item.durationMinutes, 1)]
        }
        let times = Set(minutes).compactMap { calendar.date(byAdding: .minute, value: $0, to: start) }
        return (times + [midnight]).filter { $0 > date && $0 <= midnight }.sorted()
    }

    /// Whether the list is for the day `date` falls on.
    nonisolated func isFor(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard let day else { return true }
        return calendar.isDate(day, inSameDayAs: date)
    }

    /// The task under way at `date`, the one ending soonest, if it isn't done.
    nonisolated func running(at date: Date, calendar: Calendar = .current) -> WidgetTaskItem? {
        let minute = Self.minute(of: date, calendar: calendar)
        return upcoming(at: date, calendar: calendar)
            .filter { ($0.startMinute ?? 0) <= minute }
            .min { ($0.startMinute ?? 0) + $0.durationMinutes < ($1.startMinute ?? 0) + $1.durationMinutes }
    }

    /// The next task to start after `date`, not done.
    nonisolated func next(at date: Date, calendar: Calendar = .current) -> WidgetTaskItem? {
        let minute = Self.minute(of: date, calendar: calendar)
        return upcoming(at: date, calendar: calendar).first { ($0.startMinute ?? 0) > minute }
    }

    /// The tasks not over at `date`, done or not, in order: a ticked one stays, ticked, until it
    /// ends, so a tick on a widget can be seen and taken back (MIN-13.5).
    nonisolated func notOver(at date: Date, calendar: Calendar = .current) -> [WidgetTaskItem] {
        guard isFor(date, calendar: calendar) else { return [] }
        let minute = Self.minute(of: date, calendar: calendar)
        return upcomingBlocks
            .filter { ($0.startMinute ?? 0) + max($0.durationMinutes, 1) > minute }
            .sorted { ($0.startMinute ?? 0, $0.durationMinutes) < ($1.startMinute ?? 0, $1.durationMinutes) }
    }

    nonisolated static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    nonisolated func hasSameContent(as other: WidgetDaySnapshot) -> Bool {
        day == other.day
            && bookends == other.bookends
            && upcomingBlocks == other.upcomingBlocks
            && inboxItems == other.inboxItems
            && dailyEnergyUsed == other.dailyEnergyUsed
            && dailyEnergyLimit == other.dailyEnergyLimit
    }
}

nonisolated struct PendingWidgetCompletionToggle: Codable, Equatable, Sendable {
    let taskID: UUID
    let isCompleted: Bool
    let dayKey: String
}

nonisolated enum WidgetSnapshotStore {
    private static let fileName = "widget_snapshot.json"
    private static let defaultsKey = "planner.widget.snapshot.v1"
    private static let pendingTogglesKey = "planner.widget.pendingToggles.v1"

    /// The widgets that draw from the snapshot (not the Control Center controls).
    static let snapshotWidgetKinds = ["PlannerTimelineWidget", "PlannerSingleTaskWidget", "PlannerInboxWidget"]

    /// Writes the snapshot and asks the widgets to redraw, unless it says the same as the one already
    /// stored (its timestamp aside). Returns whether anything was written.
    @discardableResult
    nonisolated static func save(_ snapshot: WidgetDaySnapshot) -> Bool {
        if let stored = loadLive(), stored.hasSameContent(as: snapshot) { return false }
        guard let data = try? JSONEncoder().encode(snapshot) else { return false }
        if let groupURL = SharedContainer.appGroupContainerURL() {
            let url = groupURL.appendingPathComponent(fileName)
            try? data.write(to: url, options: [.atomic])
        }
        SharedContainer.sharedDefaults.set(data, forKey: defaultsKey)
        for kind in snapshotWidgetKinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        return true
    }

    /// Shows a task done on the widgets at once, when it was ticked off away from them (the Live
    /// Activity's Done), before the app next writes the day.
    nonisolated static func markCompleted(_ id: UUID) {
        guard var snapshot = loadLive() else { return }
        snapshot.upcomingBlocks = snapshot.upcomingBlocks.map { item in
            guard item.id == id else { return item }
            return WidgetTaskItem(
                id: item.id, title: item.title, iconName: item.iconName, colorToken: item.colorToken,
                startMinute: item.startMinute, durationMinutes: item.durationMinutes,
                isCompleted: true, isAllDay: item.isAllDay
            )
        }
        save(snapshot)
    }

    nonisolated static func load() -> WidgetDaySnapshot {
        loadLive() ?? .preview
    }

    nonisolated static func loadLive() -> WidgetDaySnapshot? {
        if let groupURL = SharedContainer.appGroupContainerURL() {
            let url = groupURL.appendingPathComponent(fileName)
            if let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode(WidgetDaySnapshot.self, from: data) {
                return decoded
            }
        }
        if let data = SharedContainer.sharedDefaults.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(WidgetDaySnapshot.self, from: data) {
            return decoded
        }
        return nil
    }

    nonisolated static func recordPendingToggle(taskID: UUID, isCompleted: Bool, dayKey: String) {
        var existing = loadPendingToggles()
        existing.removeAll { $0.taskID == taskID && $0.dayKey == dayKey }
        existing.append(PendingWidgetCompletionToggle(taskID: taskID, isCompleted: isCompleted, dayKey: dayKey))
        if let data = try? JSONEncoder().encode(existing) {
            SharedContainer.sharedDefaults.set(data, forKey: pendingTogglesKey)
        }
    }

    nonisolated static func consumePendingToggles() -> [PendingWidgetCompletionToggle] {
        let toggles = loadPendingToggles()
        if !toggles.isEmpty {
            SharedContainer.sharedDefaults.removeObject(forKey: pendingTogglesKey)
        }
        return toggles
    }

    private nonisolated static func loadPendingToggles() -> [PendingWidgetCompletionToggle] {
        guard let data = SharedContainer.sharedDefaults.data(forKey: pendingTogglesKey),
              let decoded = try? JSONDecoder().decode([PendingWidgetCompletionToggle].self, from: data) else {
            return []
        }
        return decoded
    }
}
