import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct PlannerBackupPayload: Codable, Sendable {
    struct SubtaskDTO: Codable, Sendable {
        let id: UUID
        let title: String
        let isCompleted: Bool
        let sortOrder: Int
        let startMinuteOfDay: Int?
    }

    struct TaskDTO: Codable, Sendable {
        let id: UUID
        let title: String
        let notes: String
        let iconName: String
        let colorToken: String
        let dayKey: String?
        let startMinuteOfDay: Int?
        let durationMinutes: Int
        let isCompleted: Bool
        let isAllDay: Bool
        let isBookendAnchor: Bool
        let recurrenceRaw: String
        let energyImpactRaw: String
        let alertOffsets: [Int]
        let alertAtEnd: Bool
        let subtasks: [SubtaskDTO]
        // Added after the first backups were written, so they are optional: an older file still
        // restores, with these left at their defaults.
        var recurrenceEndDayKey: String? = nil
        var excludedDayKeys: [String]? = nil
        var completedDayKeys: [String]? = nil
        var allDayOrder: Int? = nil
        var inboxOrder: Int? = nil
        var customSoundName: String? = nil
        var createdAt: Date? = nil
        var categoryRaw: String? = nil
        var recurrenceWeekdays: [Int]? = nil
        var allDayAlertOn: Bool? = nil
        var allDayAlertMinute: Int? = nil
        var location: String? = nil
    }

    let exportedAt: Date
    let appVersion: String
    let tasks: [TaskDTO]
}

struct PlannerBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

enum BackupExportService {
    @MainActor
    static func makeExportData(from tasks: [PlannerTask]) throws -> Data {
        let dtos = tasks.filter { !$0.isExternal }.map { task in
            PlannerBackupPayload.TaskDTO(
                id: task.id,
                title: task.title,
                notes: task.notes,
                iconName: task.iconName,
                colorToken: task.colorToken,
                dayKey: task.dayKey,
                startMinuteOfDay: task.startMinuteOfDay,
                durationMinutes: task.durationMinutes,
                isCompleted: task.isCompleted,
                isAllDay: task.isAllDay,
                isBookendAnchor: task.isBookendAnchor,
                recurrenceRaw: task.recurrenceRaw,
                energyImpactRaw: task.energyImpactRaw,
                alertOffsets: task.alertOffsets,
                alertAtEnd: task.alertAtEnd,
                subtasks: task.sortedSubtasks.map {
                    PlannerBackupPayload.SubtaskDTO(
                        id: $0.id,
                        title: $0.title,
                        isCompleted: $0.isCompleted,
                        sortOrder: $0.sortOrder,
                        startMinuteOfDay: $0.startMinuteOfDay
                    )
                },
                recurrenceEndDayKey: task.recurrenceEndDayKey,
                excludedDayKeys: task.excludedDayKeys,
                completedDayKeys: task.completedDayKeys,
                allDayOrder: task.allDayOrder,
                inboxOrder: task.inboxOrder,
                customSoundName: task.customSoundName,
                createdAt: task.createdAt,
                categoryRaw: task.categoryRaw,
                recurrenceWeekdays: task.recurrenceWeekdays,
                allDayAlertOn: task.allDayAlertOn,
                allDayAlertMinute: task.allDayAlertMinute,
                location: task.location
            )
        }
        let payload = PlannerBackupPayload(exportedAt: Date(), appVersion: "1.0", tasks: dtos)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    nonisolated static let dailyBackupPrefix = "planner-backup-"
    nonisolated static let preRestorePrefix = "planner-pre-restore-"
    nonisolated static let preDeletePrefix = "planner-pre-delete-"
    /// Names written before the rename (B25), still read so older backups keep their labels.
    private nonisolated static let legacyDailyPrefix = "struct" + "-backup-"
    private nonisolated static let legacyPreRestorePrefix = "struct" + "-pre-restore-"

    nonisolated static var backupsDirectory: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Backups", isDirectory: true)
    }

    @MainActor
    static func writeDailyBackupIfNeeded(tasks: [PlannerTask], retentionCount: Int = 7) {
        guard let backupsDir = backupsDirectory else { return }
        try? FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)

        let fileName = "\(dailyBackupPrefix)\(DayKeyFormatter.string(from: Date())).json"
        let targetURL = backupsDir.appendingPathComponent(fileName)
        guard !FileManager.default.fileExists(atPath: targetURL.path) else { return }

        if let data = try? makeExportData(from: tasks) {
            try? data.write(to: targetURL, options: [.atomic])
            pruneOldBackups(in: backupsDir, retentionCount: retentionCount)
        }
    }

    /// Writes a snapshot of `tasks` under `name` (without extension) and returns its URL.
    /// Unlike the daily backup, this always writes, so it is safe to call right before a destructive restore.
    @MainActor
    @discardableResult
    static func writeSnapshot(tasks: [PlannerTask], name: String, in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let targetURL = directory.appendingPathComponent(name).appendingPathExtension("json")
        let data = try makeExportData(from: tasks)
        try data.write(to: targetURL, options: [.atomic])
        return targetURL
    }

    /// Saves a pre-restore snapshot of the current tasks, then restores `url`.
    /// If the snapshot cannot be written, nothing is restored and the error is thrown.
    @MainActor
    @discardableResult
    static func restoreBackupSafely(
        from url: URL,
        into context: ModelContext,
        snapshotDirectory: URL? = backupsDirectory,
        now: Date = Date(),
        retentionCount: Int = 7
    ) throws -> URL {
        guard let directory = snapshotDirectory else {
            throw CocoaError(.fileNoSuchFile)
        }
        let currentTasks = try context.fetch(FetchDescriptor<PlannerTask>())
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let snapshotURL = try writeSnapshot(
            tasks: currentTasks,
            name: "\(preRestorePrefix)\(formatter.string(from: now))",
            in: directory
        )
        try restoreBackup(from: url, into: context)
        pruneOldBackups(in: directory, retentionCount: retentionCount, keeping: [snapshotURL, url])
        return snapshotURL
    }

    /// Delete Everything: every task, Inbox and repeating ones included, after saving them to a
    /// copy that the backups list can restore. Wake Up and Bedtime stay, as the ends of every day.
    /// Calendar and Reminders are not touched; their items are copied in again at the next read.
    @discardableResult
    static func deleteEverythingSafely(
        in context: ModelContext,
        snapshotDirectory: URL? = backupsDirectory,
        now: Date = Date()
    ) throws -> URL {
        guard let directory = snapshotDirectory else {
            throw CocoaError(.fileNoSuchFile)
        }
        let tasks = try context.fetch(FetchDescriptor<PlannerTask>())
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let snapshotURL = try writeSnapshot(
            tasks: tasks,
            name: "\(preDeletePrefix)\(formatter.string(from: now))",
            in: directory
        )
        for task in tasks where !task.isBookendAnchor {
            context.delete(task)
        }
        try context.save()
        return snapshotURL
    }

    static func listLocalBackups(in directory: URL? = backupsDirectory) -> [URL] {
        guard let directory else { return [] }
        return sortedNewestFirst(jsonFiles(in: directory))
    }

    /// Human-readable label for a backup file, e.g. "Backup from 16 Dec 2026"
    /// or "Saved before restore · 16 Dec 2026 at 14:30". Falls back to the file name.
    static func displayName(for url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")

        if let prefix = [preRestorePrefix, legacyPreRestorePrefix].first(where: name.hasPrefix) {
            let stamp = String(name.dropFirst(prefix.count))
            for format in ["yyyy-MM-dd-HHmmss", "yyyy-MM-dd-HHmm"] {
                parser.dateFormat = format
                if let date = parser.date(from: stamp) {
                    return "Saved before restore, \(date.formatted(date: .abbreviated, time: .shortened))"
                }
            }
        } else if name.hasPrefix(preDeletePrefix) {
            parser.dateFormat = "yyyy-MM-dd-HHmmss"
            if let date = parser.date(from: String(name.dropFirst(preDeletePrefix.count))) {
                return "Saved before Delete Everything, \(date.formatted(date: .abbreviated, time: .shortened))"
            }
        } else if let prefix = [dailyBackupPrefix, legacyDailyPrefix].first(where: name.hasPrefix) {
            let stamp = String(name.dropFirst(prefix.count))
            if let date = DayKeyFormatter.date(from: stamp) {
                return "Backup from \(date.formatted(date: .abbreviated, time: .omitted))"
            }
        }
        return url.lastPathComponent
    }

    @MainActor
    static func restoreBackup(from url: URL, into context: ModelContext) throws {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(PlannerBackupPayload.self, from: data)

        let existing = (try? context.fetch(FetchDescriptor<PlannerTask>())) ?? []
        for task in existing where !task.isExternal {
            context.delete(task)
        }

        for dto in payload.tasks {
            let restored = PlannerTask(
                id: dto.id,
                title: dto.title,
                notes: dto.notes,
                iconName: dto.iconName,
                // Older backups have no category: the title chooses one, as for older tasks.
                category: dto.categoryRaw.flatMap(TaskCategory.init(rawValue:)),
                dayKey: dto.dayKey,
                startMinuteOfDay: dto.startMinuteOfDay,
                durationMinutes: dto.durationMinutes,
                isCompleted: dto.isCompleted,
                isAllDay: dto.isAllDay,
                isBookendAnchor: dto.isBookendAnchor,
                recurrence: RecurrenceFrequency(rawValue: dto.recurrenceRaw) ?? .none,
                energyImpact: EnergyImpact(rawValue: dto.energyImpactRaw) ?? .neutral,
                alertOffsets: dto.alertOffsets,
                alertAtEnd: dto.alertAtEnd
            )
            // A repeating task is more than its frequency: when it ends, the days it skips and the
            // days it was done on. Without these a restored series loses its history.
            restored.recurrenceEndDayKey = dto.recurrenceEndDayKey
            restored.excludedDayKeys = dto.excludedDayKeys ?? []
            restored.completedDayKeys = dto.completedDayKeys ?? []
            restored.allDayOrder = dto.allDayOrder ?? 0
            restored.inboxOrder = dto.inboxOrder ?? 0
            restored.recurrenceWeekdays = dto.recurrenceWeekdays ?? []
            restored.allDayAlertOn = dto.allDayAlertOn ?? false
            restored.allDayAlertMinute = dto.allDayAlertMinute
            restored.location = dto.location
            if let sound = dto.customSoundName { restored.customSoundName = sound }
            if let createdAt = dto.createdAt { restored.createdAt = createdAt }
            for sub in dto.subtasks {
                let s = TaskSubtask(
                    id: sub.id,
                    title: sub.title,
                    isCompleted: sub.isCompleted,
                    sortOrder: sub.sortOrder,
                    startMinuteOfDay: sub.startMinuteOfDay
                )
                restored.subtasks.append(s)
            }
            context.insert(restored)
        }
        try context.save()
    }

    private static func pruneOldBackups(in directory: URL, retentionCount: Int, keeping protected: [URL] = []) {
        let protectedPaths = Set(protected.map { $0.standardizedFileURL.path })
        let files = sortedNewestFirst(jsonFiles(in: directory))
        guard files.count > retentionCount else { return }
        for file in files.dropFirst(retentionCount) where !protectedPaths.contains(file.standardizedFileURL.path) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func jsonFiles(in directory: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        return files.filter { $0.pathExtension == "json" }
    }

    /// Daily backups and pre-restore snapshots have different name prefixes,
    /// so order by modification date rather than by file name.
    private static func sortedNewestFirst(_ files: [URL]) -> [URL] {
        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return files.sorted { lhs, rhs in
            let l = modified(lhs), r = modified(rhs)
            return l != r ? l > r : lhs.lastPathComponent > rhs.lastPathComponent
        }
    }
}
