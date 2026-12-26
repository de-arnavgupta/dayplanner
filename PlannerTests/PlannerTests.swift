import CoreGraphics
import Foundation
import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import Planner

@Suite("Planner Domain Logic & Timeline Engine")
struct PlannerDomainTests {

    @Test("Gap detection inserts free time only when >= 15 minutes")
    func timelineGapDetection() {
        let b1 = TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: "Morning", notes: "",
            iconName: "sun.max.fill", colorToken: "butter",
            startMinute: 480, durationMinutes: 30,
            isCompleted: false, isBookendAnchor: false, isExternal: false,
            energyImpact: .neutral, subtaskCount: 0, completedSubtaskCount: 0,
            height: TimelineLayoutEngine.cardHeight(durationMinutes: 30, visibleSubtasksCount: 0)
        )
        let b2 = TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: "Short Break", notes: "",
            iconName: "cup.and.saucer.fill", colorToken: "peach",
            startMinute: 520, durationMinutes: 15, // only 10m gap after b1
            isCompleted: false, isBookendAnchor: false, isExternal: false,
            energyImpact: .rechargingLow, subtaskCount: 0, completedSubtaskCount: 0,
            height: TimelineLayoutEngine.cardHeight(durationMinutes: 15, visibleSubtasksCount: 0)
        )
        let b3 = TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: "Deep Work", notes: "",
            iconName: "laptopcomputer", colorToken: "coral",
            startMinute: 600, durationMinutes: 90, // 65m gap after b2
            isCompleted: false, isBookendAnchor: false, isExternal: false,
            energyImpact: .drainingHigh, subtaskCount: 2, completedSubtaskCount: 1,
            height: TimelineLayoutEngine.cardHeight(durationMinutes: 90, visibleSubtasksCount: 2)
        )

        let slots = TimelineLayoutEngine.buildSlots(blocks: [b3, b1, b2], includeGaps: true)
        #expect(slots.count == 4) // b1, b2, gap(535->600), b3
        if case .gap(let gap) = slots[2] {
            #expect(gap.startMinute == 535)
            #expect(gap.durationMinutes == 65)
        } else {
            Issue.record("Expected free time gap at index 2")
        }

        let minimalSlots = TimelineLayoutEngine.buildSlots(blocks: [b1, b2, b3], includeGaps: false)
        #expect(minimalSlots.count == 3)
    }

    @Test("Card height clamps cleanly across 5m to 300m durations")
    func cardHeightClamping() {
        let shortH = TimelineLayoutEngine.cardHeight(durationMinutes: 5, visibleSubtasksCount: 0)
        let medH = TimelineLayoutEngine.cardHeight(durationMinutes: 60, visibleSubtasksCount: 0)
        let longH = TimelineLayoutEngine.cardHeight(durationMinutes: 300, visibleSubtasksCount: 0)
        let withSubtasks = TimelineLayoutEngine.cardHeight(durationMinutes: 60, visibleSubtasksCount: 3)

        #expect(shortH >= 66)
        #expect(medH > shortH)
        #expect(longH <= 220)
        #expect(withSubtasks > medH)
    }

    @Test("Y-offset maps back to snapped 15-minute slots")
    func coordinateSnapping() {
        let b1 = TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: "Work", notes: "",
            iconName: "laptopcomputer", colorToken: "coral",
            startMinute: 540, durationMinutes: 60,
            isCompleted: false, isBookendAnchor: false, isExternal: false,
            energyImpact: .neutral, subtaskCount: 0, completedSubtaskCount: 0,
            height: 100
        )
        let slots = TimelineLayoutEngine.buildSlots(blocks: [b1], includeGaps: true)
        let midY = TimelineLayoutEngine.yOffset(forMinute: 570, in: slots)
        #expect(midY != nil)
        let snapped = TimelineLayoutEngine.snappedMinuteOfDay(forLocalY: midY ?? 50, in: slots, stepMinutes: 15)
        #expect(snapped == 570)
    }

    @Test("Energy Monitor computes net load and overload correctly")
    func energyCalculations() {
        let draining = TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: "Deep Work", notes: "",
            iconName: "laptopcomputer", colorToken: "coral",
            startMinute: 540, durationMinutes: 120,
            isCompleted: false, isBookendAnchor: false, isExternal: false,
            energyImpact: .drainingHigh, subtaskCount: 0, completedSubtaskCount: 0, height: 120
        )
        let recharging = TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: "Walk", notes: "",
            iconName: "figure.walk", colorToken: "sage",
            startMinute: 720, durationMinutes: 60,
            isCompleted: false, isBookendAnchor: false, isExternal: false,
            energyImpact: .rechargingHigh, subtaskCount: 0, completedSubtaskCount: 0, height: 80
        )

        let summary = TimelineLayoutEngine.computeEnergySummary(forTimedBlocks: [draining, recharging], dailyLimit: 35)
        #expect(summary.drainedPoints == 60)
        #expect(summary.rechargedPoints == 20)
        #expect(summary.netUsedPoints == 40)
        #expect(summary.isOverloaded == true)
    }

    @Test("IconSuggestionEngine matches task titles semantically")
    func iconMatching() {
        #expect(IconSuggestionEngine.suggestSymbol(for: "Morning gym workout") == "dumbbell.fill")
        #expect(IconSuggestionEngine.suggestSymbol(for: "Buy groceries") == "cart.fill")
        #expect(IconSuggestionEngine.suggestSymbol(for: "Wind down and sleep") == "moon.stars.fill")
        #expect(IconSuggestionEngine.suggestSymbol(for: "Team video meeting") == "video.fill")
    }

    @Test("Add takes times read from a new task's title unless dismissed")
    func parseAutoApply() {
        let parse = TaskTitleParser.parse("gym 6pm 1h tomorrow")
        #expect(parse?.startMinute == 18 * 60)
        #expect(TaskTitleParser.shouldAutoApply(parse: parse, isDismissed: false, isEditing: false))
        #expect(!TaskTitleParser.shouldAutoApply(parse: parse, isDismissed: true, isEditing: false))
        #expect(!TaskTitleParser.shouldAutoApply(parse: parse, isDismissed: false, isEditing: true))
        #expect(!TaskTitleParser.shouldAutoApply(parse: TaskTitleParser.parse("gym"), isDismissed: false, isEditing: false))
    }

    @Test("A plain call is a phone call, and ties go to what the task is about")
    func iconCallsAndTies() {
        #expect(IconSuggestionEngine.suggestSymbol(for: "call mom") == "phone.fill")
        #expect(IconSuggestionEngine.suggestSymbol(for: "Call the bank") == "dollarsign.circle.fill")
        #expect(IconSuggestionEngine.suggestSymbol(for: "Call the dentist") == "pills.fill")
        #expect(IconSuggestionEngine.suggestSymbol(for: "zoom video call with team") == "video.fill")
        #expect(IconSuggestionEngine.suggestSymbol(for: "FaceTime grandma") == "video.fill")
    }

    @Test("Recurring tasks track per-day completion and exclusions independently")
    @MainActor
    func recurringTaskLifecycle() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext

        let calendar = Calendar(identifier: .gregorian)
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))!
        let tuesday = calendar.date(byAdding: .day, value: 1, to: monday)!
        let saturday = calendar.date(byAdding: .day, value: 5, to: monday)!

        let weekdayStandup = PlannerTask(
            title: "Standup",
            dayKey: DayKeyFormatter.string(from: monday, calendar: calendar),
            startMinuteOfDay: 570,
            durationMinutes: 15,
            recurrence: .weekdays
        )
        context.insert(weekdayStandup)

        #expect(weekdayStandup.occurs(on: monday, calendar: calendar) == true)
        #expect(weekdayStandup.occurs(on: tuesday, calendar: calendar) == true)
        #expect(weekdayStandup.occurs(on: saturday, calendar: calendar) == false)

        let mondayKey = DayKeyFormatter.string(from: monday, calendar: calendar)
        let tuesdayKey = DayKeyFormatter.string(from: tuesday, calendar: calendar)

        weekdayStandup.toggleCompleted(on: mondayKey)
        #expect(weekdayStandup.isCompleted(on: mondayKey) == true)
        #expect(weekdayStandup.isCompleted(on: tuesdayKey) == false)

        weekdayStandup.excludedDayKeys.append(tuesdayKey)
        #expect(weekdayStandup.occurs(on: tuesday, calendar: calendar) == false)
    }

    @Test("JSON backup export and restore round-trips tasks and subtasks")
    @MainActor
    func jsonBackupRoundTrip() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext

        let task = PlannerTask(
            title: "Prepare Demo",
            notes: "Check slides",
            iconName: "laptopcomputer",
            category: .leisure,
            dayKey: "2026-12-10",
            startMinuteOfDay: 600,
            durationMinutes: 45,
            energyImpact: .drainingMedium
        )
        task.subtasks.append(TaskSubtask(title: "Export screenshots", isCompleted: true, sortOrder: 0))
        context.insert(task)
        try context.save()

        let data = try BackupExportService.makeExportData(from: [task])
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("planner-test-backup.json")
        try data.write(to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let restoreContainer = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let restoreContext = restoreContainer.mainContext
        try BackupExportService.restoreBackup(from: tempURL, into: restoreContext)

        let restored = try restoreContext.fetch(FetchDescriptor<PlannerTask>())
        #expect(restored.count == 1)
        #expect(restored.first?.title == "Prepare Demo")
        // A category chosen by hand, not the one the title suggests, comes back with its colour.
        #expect(restored.first?.category == .leisure)
        #expect(restored.first?.colorToken == TaskPaletteColor.plum.rawValue)
        #expect(restored.first?.subtasks.count == 1)
        #expect(restored.first?.subtasks.first?.isCompleted == true)
    }

    @Test("Safe restore snapshots current tasks first, replaces native tasks, and keeps external ones")
    @MainActor
    func safeRestoreSnapshotsAndKeepsExternal() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("struct-restore-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }

        // Backup containing a single task.
        let sourceContainer = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let backed = PlannerTask(title: "From Backup", dayKey: "2026-12-10", startMinuteOfDay: 540, durationMinutes: 30)
        sourceContainer.mainContext.insert(backed)
        let backupURL = try BackupExportService.writeSnapshot(tasks: [backed], name: "struct-backup-2026-12-10", in: dir)

        // Current state: one native task and one imported calendar event.
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        context.insert(PlannerTask(title: "Current Native", dayKey: "2026-12-16", startMinuteOfDay: 600))
        context.insert(PlannerTask(
            title: "Calendar Event",
            dayKey: "2026-12-16",
            startMinuteOfDay: 660,
            externalSource: .appleCalendar,
            externalIdentifier: "cal-1"
        ))
        try context.save()

        let snapshotURL = try BackupExportService.restoreBackupSafely(
            from: backupURL,
            into: context,
            snapshotDirectory: dir,
            now: Date(timeIntervalSince1970: 0)
        )

        let titles = Set(try context.fetch(FetchDescriptor<PlannerTask>()).map(\.title))
        #expect(titles == ["From Backup", "Calendar Event"])

        // The pre-restore snapshot holds the replaced native task (external items are never backed up).
        #expect(fm.fileExists(atPath: snapshotURL.path))
        #expect(snapshotURL.lastPathComponent.hasPrefix(BackupExportService.preRestorePrefix))
        let snapshot = try JSONDecoder.iso8601.decode(PlannerBackupPayload.self, from: Data(contentsOf: snapshotURL))
        #expect(snapshot.tasks.map(\.title) == ["Current Native"])

        #expect(BackupExportService.displayName(for: backupURL).hasPrefix("Backup from"))
        #expect(BackupExportService.displayName(for: snapshotURL).hasPrefix("Saved before restore"))
    }

    @Test("Safe restore leaves tasks untouched when the backup file is unreadable")
    @MainActor
    func safeRestoreFailureLeavesTasksUntouched() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("struct-restore-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let badURL = dir.appendingPathComponent("struct-backup-2026-12-01.json")
        try Data("not json".utf8).write(to: badURL)

        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        context.insert(PlannerTask(title: "Keep Me", dayKey: "2026-12-16", startMinuteOfDay: 600))
        try context.save()

        #expect(throws: (any Error).self) {
            try BackupExportService.restoreBackupSafely(from: badURL, into: context, snapshotDirectory: dir)
        }
        #expect(try context.fetch(FetchDescriptor<PlannerTask>()).map(\.title) == ["Keep Me"])
    }

    @Test("AppPreferences emits observation notifications for stored flags")
    @MainActor
    func preferencesObservationTracking() {
        let prefs = AppPreferences.shared
        let initialOnboarding = prefs.hasCompletedOnboarding
        let initialSleep = prefs.sleepMinuteOfDay
        defer {
            prefs.hasCompletedOnboarding = initialOnboarding
            prefs.sleepMinuteOfDay = initialSleep
        }

        var didChangeOnboarding = false
        withObservationTracking {
            _ = prefs.hasCompletedOnboarding
        } onChange: {
            didChangeOnboarding = true
        }
        prefs.hasCompletedOnboarding = !initialOnboarding
        #expect(didChangeOnboarding == true)

        var didChangeSleep = false
        withObservationTracking {
            _ = prefs.sleepMinuteOfDay
        } onChange: {
            didChangeSleep = true
        }
        prefs.sleepMinuteOfDay = initialSleep == 1380 ? 1350 : 1380
        #expect(didChangeSleep == true)
    }

    @Test("WidgetSnapshotStore persists and reloads timeline and inbox snapshots")
    func widgetSnapshotRoundTrip() {
        let taskID = UUID()
        let inboxID = UUID()
        let snapshot = WidgetDaySnapshot(
            upcomingBlocks: [
                WidgetTaskItem(
                    id: taskID,
                    title: "Architecture Spec",
                    iconName: "doc.text.fill",
                    colorToken: "coral",
                    startMinute: 570,
                    durationMinutes: 45,
                    isCompleted: false,
                    isAllDay: false
                )
            ],
            inboxItems: [
                WidgetTaskItem(
                    id: inboxID,
                    title: "Order adapters",
                    iconName: "shippingbox.fill",
                    colorToken: "sage",
                    startMinute: nil,
                    durationMinutes: 15,
                    isCompleted: false,
                    isAllDay: false
                )
            ],
            dailyEnergyUsed: 35,
            dailyEnergyLimit: 100,
            updatedAt: Date(timeIntervalSince1970: 1_765_000_000)
        )

        WidgetSnapshotStore.save(snapshot)
        let loaded = WidgetSnapshotStore.load()

        #expect(loaded.upcomingBlocks.first?.id == taskID)
        #expect(loaded.upcomingBlocks.first?.title == "Architecture Spec")
        #expect(loaded.inboxItems.first?.id == inboxID)
        #expect(loaded.dailyEnergyUsed == 35)

        // The same content with only a new timestamp isn't written again (no widget reload);
        // a real change is.
        var sameContent = snapshot
        sameContent.updatedAt = Date(timeIntervalSince1970: 1_765_000_900)
        #expect(!WidgetSnapshotStore.save(sameContent))
        var changed = snapshot
        changed.dailyEnergyUsed = 40
        #expect(WidgetSnapshotStore.save(changed))
    }

    @Test("PendingIntentActionStore consumes queued intent deep links once")
    @MainActor
    func pendingIntentActionConsumeOnce() {
        let store = PendingIntentActionStore.shared
        _ = store.consume()

        let targetID = UUID()
        store.pendingAction = .openTask(targetID)
        #expect(store.consume() == .openTask(targetID))
        #expect(store.consume() == nil)
    }

    @Test("Timeline progress fraction interpolates accurately across today, past, future, and completed tasks")
    func timelineProgressFraction() {
        // 09:00 (540m) for 60 minutes -> 09:00..10:00 (32400s..36000s)
        let before = TimelineLayoutEngine.progressFraction(
            startMinute: 540, durationMinutes: 60, isCompleted: false, dayRelation: .today, secondOfDay: 30_000
        )
        #expect(before == 0.0)

        let halfway = TimelineLayoutEngine.progressFraction(
            startMinute: 540, durationMinutes: 60, isCompleted: false, dayRelation: .today, secondOfDay: 34_200
        )
        #expect(abs(halfway - 0.5) < 0.0001)

        let quarter = TimelineLayoutEngine.progressFraction(
            startMinute: 540, durationMinutes: 60, isCompleted: false, dayRelation: .today, secondOfDay: 33_300
        )
        #expect(abs(quarter - 0.25) < 0.0001)

        let after = TimelineLayoutEngine.progressFraction(
            startMinute: 540, durationMinutes: 60, isCompleted: false, dayRelation: .today, secondOfDay: 38_000
        )
        #expect(after == 1.0)

        let future = TimelineLayoutEngine.progressFraction(
            startMinute: 540, durationMinutes: 60, isCompleted: false, dayRelation: .future, secondOfDay: 34_200
        )
        #expect(future == 0.0)

        let completedFuture = TimelineLayoutEngine.progressFraction(
            startMinute: 540, durationMinutes: 60, isCompleted: true, dayRelation: .future, secondOfDay: 0
        )
        #expect(completedFuture == 1.0)

        let pastIncomplete = TimelineLayoutEngine.progressFraction(
            startMinute: 540, durationMinutes: 60, isCompleted: false, dayRelation: .past, secondOfDay: 0
        )
        #expect(pastIncomplete == 1.0)
    }

    @Test("DayRelation classifies yesterday, today, and tomorrow correctly")
    func dayRelationClassification() {
        let cal = Calendar(identifier: .gregorian)
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!

        #expect(TimelineLayoutEngine.dayRelation(for: yesterday, relativeTo: today, calendar: cal) == .past)
        #expect(TimelineLayoutEngine.dayRelation(for: today, relativeTo: today, calendar: cal) == .today)
        #expect(TimelineLayoutEngine.dayRelation(for: tomorrow, relativeTo: today, calendar: cal) == .future)
    }

    @Test("Overlap detection flags colliding intervals without flagging back-to-back blocks")
    func overlapDetection() {
        let blockA = TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: "Standup", notes: "",
            iconName: "person.2.fill", colorToken: "coral",
            startMinute: 540, durationMinutes: 60, // 09:00-10:00
            isCompleted: false, isBookendAnchor: false, isExternal: false,
            energyImpact: .neutral, subtaskCount: 0, completedSubtaskCount: 0,
            height: 99
        )
        let blockB = TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: "Sync Call", notes: "",
            iconName: "video.fill", colorToken: "sky",
            startMinute: 570, durationMinutes: 45, // 09:30-10:15 (overlaps A)
            isCompleted: false, isBookendAnchor: false, isExternal: true,
            energyImpact: .neutral, subtaskCount: 0, completedSubtaskCount: 0,
            height: 86
        )
        let blockC = TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: "Lunch", notes: "",
            iconName: "fork.knife", colorToken: "sage",
            startMinute: 615, durationMinutes: 45, // 10:15-11:00 (back-to-back with B)
            isCompleted: false, isBookendAnchor: false, isExternal: false,
            energyImpact: .rechargingLow, subtaskCount: 0, completedSubtaskCount: 0,
            height: 86
        )

        let marked = TimelineLayoutEngine.markOverlaps(in: [blockA, blockB, blockC])
        #expect(marked[0].isOverlapping == true)
        #expect(marked[1].isOverlapping == true)
        #expect(marked[2].isOverlapping == false)

        // Only the later task of a pair carries the join: which task it runs into, for how long,
        // and when that one ends.
        #expect(marked[0].overlap == nil)
        #expect(marked[1].overlap == TimelineOverlap(taskID: blockA.taskID, title: "Standup", minutes: 30, endMinute: 600))
        #expect(marked[2].overlap == nil)
        #expect(TimelineLayoutEngine.startAfterOverlap(marked[1].overlap!, durationMinutes: 45) == 600)
        // No room left in the day after the earlier task: no move is offered.
        let late = TimelineOverlap(taskID: UUID(), title: "Late", minutes: 10, endMinute: 1430)
        #expect(TimelineLayoutEngine.startAfterOverlap(late, durationMinutes: 30) == nil)
    }

    @Test("An overlap names the task above: the longer one at the same start, never a finished task or a day marker")
    func overlapPartner() {
        func block(_ title: String, _ start: Int, _ duration: Int, done: Bool = false, marker: Bool = false) -> TimelineRenderBlock {
            TimelineRenderBlock(
                id: UUID(), taskID: UUID(), title: title, notes: "",
                iconName: "circle", colorToken: "coral",
                startMinute: start, durationMinutes: duration,
                isCompleted: done, isBookendAnchor: marker, isExternal: false,
                energyImpact: .neutral, subtaskCount: 0, completedSubtaskCount: 0,
                height: 80
            )
        }
        // A short task inside a long one overlaps it for its whole length.
        let inside = TimelineLayoutEngine.markOverlaps(in: [block("Long", 540, 180), block("Short", 600, 30)])
        #expect(inside[1].overlap?.title == "Long")
        #expect(inside[1].overlap?.minutes == 30)
        #expect(inside[1].overlap?.endMinute == 720)

        // Same start: the day lists the shorter first, so the longer one carries the join.
        let sameStart = TimelineLayoutEngine.markOverlaps(in: [block("Hour", 540, 60), block("Quarter", 540, 15)])
        #expect(sameStart[0].overlap?.title == "Quarter")
        #expect(sameStart[0].overlap?.minutes == 15)
        #expect(sameStart[1].overlap == nil)

        // Of two earlier tasks, the one sharing more time is named.
        let two = TimelineLayoutEngine.markOverlaps(in: [block("A", 540, 70), block("B", 570, 120), block("C", 600, 60)])
        #expect(two[2].overlap?.title == "B")
        #expect(two[2].overlap?.minutes == 60)

        // A finished task or a marker of the day's edge leaves nothing to resolve.
        let done = TimelineLayoutEngine.markOverlaps(in: [block("Done", 540, 60, done: true), block("Next", 570, 60)])
        #expect(done[1].isOverlapping)
        #expect(done[1].overlap == nil)
        let marker = TimelineLayoutEngine.markOverlaps(in: [block("Rise", 420, 30, marker: true), block("Run", 430, 30)])
        #expect(marker[1].overlap == nil)
    }

    @Test("Default icon suggestion uses checklist when title is empty or unmatched")
    func defaultChecklistIcon() {
        #expect(IconSuggestionEngine.suggestSymbol(for: "") == "checklist")
    }

    @Test("Pending widget completion toggles deduplicate and clear on consume")
    func widgetPendingCompletionToggles() {
        _ = WidgetSnapshotStore.consumePendingToggles()
        let taskID = UUID()

        WidgetSnapshotStore.recordPendingToggle(taskID: taskID, isCompleted: true, dayKey: "2026-12-11")
        WidgetSnapshotStore.recordPendingToggle(taskID: taskID, isCompleted: false, dayKey: "2026-12-11")

        let consumed = WidgetSnapshotStore.consumePendingToggles()
        #expect(consumed.count == 1)
        #expect(consumed.first?.taskID == taskID)
        #expect(consumed.first?.isCompleted == false)
        #expect(WidgetSnapshotStore.consumePendingToggles().isEmpty)
    }

    @Test("Subtasks sort chronologically by startMinuteOfDay ahead of untimed subtasks")
    @MainActor
    func chronologicalSubtaskSorting() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext

        let parent = PlannerTask(
            title: "Academy",
            dayKey: "2026-12-14",
            startMinuteOfDay: 540,
            durationMinutes: 240
        )
        parent.subtasks.append(TaskSubtask(title: "11:00 · Workshop", sortOrder: 0, startMinuteOfDay: 660))
        parent.subtasks.append(TaskSubtask(title: "Bring notebook", sortOrder: 1, startMinuteOfDay: nil))
        parent.subtasks.append(TaskSubtask(title: "09:00 · Morning Lecture", sortOrder: 2, startMinuteOfDay: 540))
        parent.subtasks.append(TaskSubtask(title: "09:30 · Lab Check-in", sortOrder: 3, startMinuteOfDay: 570))
        context.insert(parent)

        let titles = parent.sortedSubtasks.map(\.title)
        #expect(titles == [
            "09:00 · Morning Lecture",
            "09:30 · Lab Check-in",
            "11:00 · Workshop",
            "Bring notebook"
        ])
    }

    @Test func taskTitleParserExtracts12HourTimeDurationAndTomorrow() {
        let parsed = TaskTitleParser.parse("Gym tomorrow at 6pm for 45m")
        #expect(parsed?.cleanedTitle == "Gym")
        #expect(parsed?.dayOffset == 1)
        #expect(parsed?.startMinute == 18 * 60)
        #expect(parsed?.durationMinutes == 45)
    }

    @Test func taskTitleParserExtracts24HourTimeAndCombinedDuration() {
        let parsed = TaskTitleParser.parse("Deep work 14:30 1h 30m")
        #expect(parsed?.cleanedTitle == "Deep work")
        #expect(parsed?.dayOffset == nil)
        #expect(parsed?.startMinute == 14 * 60 + 30)
        #expect(parsed?.durationMinutes == 90)
    }

    @Test("A place after at or @ is read only when asked for, and only as a name")
    func titleParserReadsPlaces() {
        let gym = TaskTitleParser.parse("Gym with Sam at 18:00 for 1h at Pure Gym", readsPlace: true)
        #expect(gym?.cleanedTitle == "Gym with Sam")
        #expect(gym?.startMinute == 18 * 60)
        #expect(gym?.durationMinutes == 60)
        #expect(gym?.place == "Pure Gym")

        let lunch = TaskTitleParser.parse("Lunch at Café Nero with Sam", readsPlace: true)
        #expect(lunch?.place == "Café Nero")
        #expect(lunch?.cleanedTitle == "Lunch with Sam")

        #expect(TaskTitleParser.parse("Call mum @ home", readsPlace: true)?.place == "home")
        // "at" before a word in lower case is not a place, and nothing is read without asking.
        #expect(TaskTitleParser.parse("Look at the report", readsPlace: true) == nil)
        #expect(TaskTitleParser.parse("Gym at Pure Gym")?.place == nil)
    }

    @Test func taskTitleParserReturnsNilWhenNoScheduleTokensPresent() {
        #expect(TaskTitleParser.parse("Buy oat milk") == nil)
    }

    @Test("The audit's typed titles are read whole, and words that only look like times are left alone (B4)")
    func typedTitlesAreReadWhole() {
        let gym = TaskTitleParser.parse("Gym 6pm 1h")
        #expect(gym?.cleanedTitle == "Gym")
        #expect(gym?.startMinute == 18 * 60)
        #expect(gym?.durationMinutes == 60)
        #expect(gym?.matchedText == [.time: "6pm", .length: "1h"])

        let standup = TaskTitleParser.parse("Standup 9:15am 15 min")
        #expect(standup?.cleanedTitle == "Standup")
        #expect(standup?.startMinute == 9 * 60 + 15)
        #expect(standup?.durationMinutes == 15)

        let lunch = TaskTitleParser.parse("Lunch with Sam at 12:30")
        #expect(lunch?.cleanedTitle == "Lunch with Sam")
        #expect(lunch?.startMinute == 12 * 60 + 30)

        let dinner = TaskTitleParser.parse("Dinner at 7.30pm for 1h30")
        #expect(dinner?.cleanedTitle == "Dinner")
        #expect(dinner?.startMinute == 19 * 60 + 30)
        #expect(dinner?.durationMinutes == 90)

        #expect(TaskTitleParser.parse("Room 101 cleanup") == nil)
        #expect(TaskTitleParser.parse("Pay 2 bills") == nil)
        #expect(TaskTitleParser.parse("Sun cream") == nil)
    }

    @Test("A weekday typed is the next one, or today if it is today")
    func typedWeekdayIsTheNextOne() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // A Friday.
        let friday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9)))
        #expect(TaskTitleParser.parse("Plan sunday", now: friday, calendar: calendar)?.dayOffset == 2)
        #expect(TaskTitleParser.parse("Gym on fri 7am", now: friday, calendar: calendar)?.dayOffset == 0)
        #expect(TaskTitleParser.parse("Dentist Thursday 9:30", now: friday, calendar: calendar)?.dayOffset == 6)
        #expect(TaskTitleParser.parse("Dentist Thursday 9:30", now: friday, calendar: calendar)?.cleanedTitle == "Dentist")
    }

    @Test("Waving away what was understood puts its words back in the title")
    func ignoredReadingsStayInTheTitle() {
        let parsed = TaskTitleParser.parse("Read 2 chapters tomorrow 30 min", ignoring: [.length])
        #expect(parsed?.cleanedTitle == "Read 2 chapters 30 min")
        #expect(parsed?.dayOffset == 1)
        #expect(parsed?.durationMinutes == nil)
        #expect(TaskTitleParser.parse("Gym 6pm", ignoring: [.time]) == nil)
    }

    @Test("Timeline drop time is read at the lifted drag ghost, not under the fingertip")
    @MainActor
    func timelineDropUsesGhostPosition() {
        let coordinator = SpatialDragCoordinator()
        coordinator.timelineViewportFrame = CGRect(x: 0, y: 100, width: 393, height: 600)
        coordinator.timelineScrollOffsetY = 0
        coordinator.currentSlots = []
        let task = PlannerTask(title: "Dentist", dayKey: nil, startMinuteOfDay: nil, durationMinutes: 30)

        // Ghost sits `ghostLift` above the finger; aim it at local y = 200 on the timeline.
        let ghostContentY: CGFloat = 200 + coordinator.timelineContentTopPadding
        let fingerY = 100 + ghostContentY + SpatialDragCoordinator.ghostLift
        coordinator.beginTaskDrag(task: task, at: CGPoint(x: 200, y: fingerY))

        // An Inbox task doesn't land on the timeline until the Timeline tab has opened it.
        #expect(coordinator.isDraggingFromInbox)
        #expect(coordinator.currentTarget == .none)

        coordinator.isTimelineRevealedForInboxDrag = true
        coordinator.updateDrag(to: CGPoint(x: 200, y: fingerY), onSwitchDay: { _ in }, onOpenInbox: {})

        let expected = TimelineLayoutEngine.snappedMinuteOfDay(forLocalY: 200, in: [], stepMinutes: 5)
        #expect(coordinator.currentTarget == .timeline(minuteOfDay: expected))
        coordinator.cancelDrag()
    }

    @Test("A timeline task goes to the Inbox only after resting on the Inbox tab has opened it")
    @MainActor
    func timelineTaskToInboxViaTab() {
        let coordinator = SpatialDragCoordinator()
        coordinator.timelineViewportFrame = CGRect(x: 0, y: 100, width: 393, height: 600)
        coordinator.inboxTabFrame = CGRect(x: 20, y: 780, width: 90, height: 54)
        let task = PlannerTask(title: "Reading", dayKey: "2026-12-16", startMinuteOfDay: 1200, durationMinutes: 60)
        coordinator.beginTaskDrag(task: task, at: CGPoint(x: 200, y: 400))
        #expect(!coordinator.isDraggingFromInbox)

        // Over the tab: it's being held, not dropped there.
        coordinator.updateDrag(to: CGPoint(x: 60, y: 800), onSwitchDay: { _ in }, onOpenInbox: {})
        #expect(coordinator.isHoveringInboxTab)
        #expect(coordinator.currentTarget == .none)

        // Once the Inbox is open, anywhere over it is a drop into the Inbox.
        coordinator.isInboxRevealedForTimelineDrag = true
        coordinator.updateDrag(to: CGPoint(x: 200, y: 400), onSwitchDay: { _ in }, onOpenInbox: {})
        #expect(coordinator.currentTarget == .inbox)

        coordinator.cancelDrag()
        #expect(!coordinator.isInboxRevealedForTimelineDrag)
        #expect(!coordinator.isHoveringInboxTab)
    }

    @Test("The week's dates stay short across a new year, in the order of the person's region")
    func weekRangeText() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Rome"))
        calendar.firstWeekday = 2
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31)))
        let days = WeekCirclesView.days(of: date, calendar: calendar)
        #expect(WeekCirclesView.rangeText(days, calendar: calendar, locale: Locale(identifier: "en_GB")) == "28 Dec – 3 Jan")
        #expect(WeekCirclesView.rangeText(days, calendar: calendar, locale: Locale(identifier: "en_US")) == "Dec 28 – Jan 3")
    }

    @Test("A week day's caption counts its tasks, all-day ones too, and how many are done")
    func weekDayCaption() {
        func day(_ tasks: Int, _ done: Int) -> WeekCirclesView.DaySummary {
            .init(day: .now, entries: (0..<tasks).map {
                .init(id: UUID(), title: "Task", symbol: "checklist", colorToken: "blue", isDone: $0 < done)
            })
        }
        #expect(WeekCirclesView.caption(day(0, 0)) == "Nothing planned")
        #expect(WeekCirclesView.caption(day(1, 0)) == "1 task")
        #expect(WeekCirclesView.caption(day(5, 0)) == "5 tasks")
        #expect(WeekCirclesView.caption(day(5, 3)) == "3 of 5 done")
        #expect(WeekCirclesView.caption(day(3, 0), isPast: true) == "3 not done")
        #expect(WeekCirclesView.caption(day(3, 1), isPast: true) == "1 of 3 done")
        #expect(WeekCirclesView.caption(day(0, 0), isPast: true) == "Nothing planned")
        #expect(WeekCirclesView.weekTotal([day(0, 0), day(0, 0)]) == "Nothing planned this week")
        #expect(WeekCirclesView.weekTotal([day(1, 0)]) == "1 task this week, 0 done")
        #expect(WeekCirclesView.weekTotal([day(5, 3), day(4, 1)]) == "9 tasks this week, 4 done")
    }

    @Test("A week day's start is its earliest timed task, and all-day ones have none")
    func weekDayStart() {
        func day(_ minutes: [Int?]) -> WeekCirclesView.DaySummary {
            .init(day: .now, entries: minutes.map {
                .init(id: UUID(), title: "Task", symbol: "checklist", colorToken: "blue", isDone: false, startMinute: $0)
            })
        }
        let nine = DayKeyFormatter.formatTime(minuteOfDay: 540)
        #expect(WeekCirclesView.startText(day([nil, 720, 540])) == "From \(nine)")
        #expect(WeekCirclesView.startText(day([540])) == "At \(nine)")
        #expect(WeekCirclesView.startText(day([nil])) == "All day")
    }

    @Test("A calendar event on the circle is drawn like a task: done when ticked, missed if its time passed unticked")
    func calendarEventPillState() {
        func block(external: Bool) -> TimelineRenderBlock {
            TimelineRenderBlock(
                id: UUID(), taskID: UUID(), title: "Lecture", notes: "",
                iconName: "graduationcap.fill", colorToken: "sky",
                startMinute: 540, durationMinutes: 60,
                isCompleted: false, isBookendAnchor: false, isExternal: external,
                energyImpact: .neutral, subtaskCount: 0, completedSubtaskCount: 0,
                height: 80
            )
        }
        let event = block(external: true)
        #expect(DayDialDayView.state(of: event, relation: .today, nowSecond: 500 * 60) == .upcoming)
        #expect(DayDialDayView.state(of: event, relation: .today, nowSecond: 570 * 60) == .running(fraction: 0.5))
        for external in [true, false] {
            #expect(DayDialDayView.state(of: block(external: external), relation: .today, nowSecond: 700 * 60) == .missed)
            #expect(DayDialDayView.state(of: block(external: external), relation: .past, nowSecond: 0) == .missed)
        }
    }

    @Test("A repeating task opened on a later day shows that day, and saving keeps the series' start")
    func editorActsOnTheOpenedDay() {
        let task = PlannerTask(title: "Stretch", dayKey: "2026-12-17", startMinuteOfDay: 480, durationMinutes: 15, recurrence: .daily)
        #expect(DayKeyFormatter.string(from: TaskEditorSheet.shownDate(of: task, openedOn: "2026-12-25")) == "2026-12-25")
        // A day it doesn't happen on, or no day given: its own first day.
        #expect(DayKeyFormatter.string(from: TaskEditorSheet.shownDate(of: task, openedOn: "2026-12-10")) == "2026-12-17")
        #expect(DayKeyFormatter.string(from: TaskEditorSheet.shownDate(of: task, openedOn: nil)) == "2026-12-17")

        let opened = (dayKey: "2026-12-25", seriesStartKey: "2026-12-17")
        // Saved without touching the date: the series still starts on the 17th.
        #expect(TaskEditorSheet.seriesDayKey(for: "2026-12-25", openedOccurrence: opened, keepsRepeating: true) == "2026-12-17")
        // Date moved a day later: the series moves a day later.
        #expect(TaskEditorSheet.seriesDayKey(for: "2026-12-26", openedOccurrence: opened, keepsRepeating: true) == "2026-12-18")
        // Made a one-off: it becomes the day shown.
        #expect(TaskEditorSheet.seriesDayKey(for: "2026-12-25", openedOccurrence: opened, keepsRepeating: false) == "2026-12-25")
        // Moved to the Inbox: no day.
        #expect(TaskEditorSheet.seriesDayKey(for: nil, openedOccurrence: opened, keepsRepeating: true) == nil)
    }

    @Test("Widgets and Shortcuts read today's tasks in order of time, without the markers, and only what is still ahead")
    func widgetFeedIsSortedAndCurrent() {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: Date())
        let key = DayKeyFormatter.string(from: day)
        // Made in the wrong order on purpose: Bedtime first, then a late task, then an early one.
        let tasks = [
            PlannerTask(title: "Bedtime", dayKey: key, startMinuteOfDay: 1380, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
            PlannerTask(title: "Call mom", dayKey: key, startMinuteOfDay: 1080, durationMinutes: 30),
            PlannerTask(title: "Write report", dayKey: key, startMinuteOfDay: 540, durationMinutes: 120)
        ]
        let blocks = WidgetDaySnapshot.todayItems(from: TimelineLayoutEngine.dayBlocks(from: tasks, on: day))
        #expect(blocks.map(\.title) == ["Write report", "Call mom"])

        let items = blocks.map {
            WidgetTaskItem(id: $0.taskID, title: $0.title, iconName: "", colorToken: "sage",
                           startMinute: $0.startMinute, durationMinutes: $0.durationMinutes, isCompleted: false, isAllDay: false)
        }
        let snapshot = WidgetDaySnapshot(upcomingBlocks: items.reversed(), inboxItems: [], dailyEnergyUsed: 0,
                                         dailyEnergyLimit: 100, updatedAt: day, day: day)
        func at(_ minute: Int) -> Date { calendar.date(byAdding: .minute, value: minute, to: day)! }
        #expect(snapshot.upcoming(at: at(480)).map(\.title) == ["Write report", "Call mom"])
        // Under way still counts; over does not.
        #expect(snapshot.upcoming(at: at(600)).map(\.title) == ["Write report", "Call mom"])
        #expect(snapshot.upcoming(at: at(700)).map(\.title) == ["Call mom"])
        // The next day, yesterday's list shows nothing.
        #expect(snapshot.upcoming(at: at(1440 + 480)).isEmpty)
        // The widget redraws at each start and end still to come, and at midnight.
        #expect(snapshot.changeTimes(after: at(600)) == [at(660), at(1080), at(1110), at(1440)])
    }

    @Test("Free time is the first quarter hour that fits, clear of every task, inside the given hours")
    func freeTimeFindsTheFirstGap() {
        let busy = [(start: 540, end: 600), (start: 615, end: 720), (start: 600, end: 610)]
        // Nothing in the way: the first quarter hour from the start.
        #expect(FreeTime.firstStart(length: 30, busy: [], notBefore: 482, notAfter: 1380) == 495)
        // 9:00-10:00, 10:00-10:10 and 10:15-12:00 taken: 30 minutes fits only at 12:00.
        #expect(FreeTime.firstStart(length: 30, busy: busy, notBefore: 540, notAfter: 1380) == 720)
        // A task that ends off the quarter hour pushes to the next one, never on top of it.
        #expect(FreeTime.firstStart(length: 5, busy: [(start: 540, end: 547)], notBefore: 540, notAfter: 1380) == 555)
        // No room before the end: nothing.
        #expect(FreeTime.firstStart(length: 120, busy: [(start: 1300, end: 1380)], notBefore: 1260, notAfter: 1380) == nil)
    }

    @Test("A task planned for today lands in free time after now, not on another task")
    @MainActor
    func planningLandsInFreeTime() {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: Date())
        let key = DayKeyFormatter.string(from: day)
        let tasks = [
            PlannerTask(title: "Wake Up", dayKey: key, startMinuteOfDay: 420, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
            PlannerTask(title: "Bedtime", dayKey: key, startMinuteOfDay: 1380, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
            PlannerTask(title: "Meeting", dayKey: key, startMinuteOfDay: 600, durationMinutes: 60)
        ]
        let errand = PlannerTask(title: "Errand", durationMinutes: 30)
        func at(_ minute: Int) -> Date { calendar.date(byAdding: .minute, value: minute, to: day)! }
        // At 9:50 the meeting at 10:00 is in the way: after it, at 11:00.
        #expect(FreeTime.start(for: errand, on: day, among: tasks, now: at(590)) == 660)
        // At 6:00, before Wake Up: from Wake Up.
        #expect(FreeTime.start(for: errand, on: day, among: tasks, now: at(360)) == 420)
        // Another day: from that day's Wake Up, whatever the time now.
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: day)!
        #expect(FreeTime.start(for: errand, on: tomorrow, among: tasks, now: at(900)) == 420)
    }

    @Test("Alerts cover a week, only a start is Time Sensitive, and the evening reminder counts today's unfinished tasks")
    @MainActor
    func alertsCoverAWeek() {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: Date())
        let key = DayKeyFormatter.string(from: day)
        func at(_ minute: Int) -> Date { calendar.date(byAdding: .minute, value: minute, to: day)! }
        let walk = PlannerTask(title: "Walk", dayKey: key, startMinuteOfDay: 600, durationMinutes: 30, recurrence: .daily)
        walk.alertOffsets = [0, -5]
        walk.alertAtEnd = true
        let tasks = [
            PlannerTask(title: "Wake Up", dayKey: key, startMinuteOfDay: 420, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
            PlannerTask(title: "Bedtime", dayKey: key, startMinuteOfDay: 1320, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
            walk
        ]
        let alerts = NotificationScheduler.taskAlerts(for: tasks, now: at(480))
        // Three a day (5 minutes before, at the start, at the end) for seven days, not two.
        #expect(alerts.count == 21)
        #expect(alerts.filter(\.isStart).count == 7)
        #expect(alerts.first?.title == "Walk" && alerts.first?.body == "Starts in 5 min")
        #expect(alerts.contains { $0.title == "Time's up: Walk" })
        // The limit keeps room for the other reminders.
        #expect(NotificationScheduler.taskAlerts(for: tasks, now: at(480), limit: 4).count == 4)

        // At 9:00 the walk is still ahead, but it will be over and not done by 21:00, an hour
        // before Bedtime: the reminder counts it then.
        let reminder = NotificationScheduler.unfinishedReminder(for: tasks, now: at(540), fallbackBedtime: 1380)
        #expect(reminder?.title == "1 task from today is not done")
        #expect(reminder?.when.hour == 21 && reminder?.when.minute == 0)
        // After 21:00, nothing.
        #expect(NotificationScheduler.unfinishedReminder(for: tasks, now: at(1270), fallbackBedtime: 1380) == nil)
        // Done: nothing to remind about.
        walk.toggleCompleted(on: key)
        #expect(NotificationScheduler.unfinishedReminder(for: tasks, now: at(540), fallbackBedtime: 1380) == nil)
    }

    @Test("A start alert says until when and what's next, tasks starting together come as one, and each morning says what the day holds")
    @MainActor
    func alertWordsGroupsAndMornings() {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: Date())
        let key = DayKeyFormatter.string(from: day)
        func at(_ minute: Int) -> Date { calendar.date(byAdding: .minute, value: minute, to: day)! }
        let report = PlannerTask(title: "Report", dayKey: key, startMinuteOfDay: 1020, durationMinutes: 90)
        let call = PlannerTask(title: "Call", dayKey: key, startMinuteOfDay: 1080, durationMinutes: 15)
        let stretch = PlannerTask(title: "Stretch", dayKey: key, startMinuteOfDay: 1080, durationMinutes: 10)
        let gym = PlannerTask(title: "Gym", dayKey: key, startMinuteOfDay: 1140, durationMinutes: 60)
        let tasks = [
            PlannerTask(title: "Wake Up", dayKey: key, startMinuteOfDay: 420, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily),
            report, call, stretch, gym
        ]
        let alerts = NotificationScheduler.taskAlerts(for: tasks, now: at(600))
        let reportStart = alerts.first { $0.taskID == report.id && $0.isStart }
        #expect(reportStart?.body == "\(DayKeyFormatter.formatTime(minuteOfDay: 1020)) to \(DayKeyFormatter.formatTime(minuteOfDay: 1110)). Next: Call at \(DayKeyFormatter.formatTime(minuteOfDay: 1080)).")
        #expect(reportStart?.category == TaskAlertActions.startCategory)
        #expect(reportStart?.dayKey == key)
        // Call and Stretch start together: one alert, no task, opens Today.
        let together = alerts.filter { $0.isStart && $0.when.hour == 18 && $0.when.minute == 0 }
        #expect(together.count == 1)
        #expect(together.first?.taskID == nil)
        #expect(together.first?.category == TaskAlertActions.groupCategory)
        #expect(together.first?.body == "Both start now.")
        // The last task has no next.
        #expect(alerts.first { $0.taskID == gym.id && $0.isStart }?.body.contains("Next") == false)

        // Mornings: today's Wake Up has passed at 10:00, so six are left, the first tomorrow.
        let mornings = NotificationScheduler.morningReminders(for: tasks, now: at(600), fallbackWake: 420)
        #expect(mornings.count == 6)
        #expect(mornings.first?.when.hour == 7)
        #expect(mornings.first?.body == "Nothing planned yet.")
        // Before Wake Up, today's counts its four tasks.
        let early = NotificationScheduler.morningReminders(for: tasks, now: at(300), fallbackWake: 420)
        #expect(early.first?.dayKey == key && early.first?.body == "You have 4 tasks today.")
    }

    @Test("Siri adds a task where the words say, marks the one under way as done, and says what's now and next")
    @MainActor
    func siriAddsMarksAndAnswers() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        let calendar = Calendar.current
        // Ten in the morning, so the 16:30 call below is still ahead whenever the tests run.
        let now = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: Date())!
        let today = calendar.startOfDay(for: now)
        let tomorrowKey = DayKeyFormatter.string(from: calendar.date(byAdding: .day, value: 1, to: today)!)

        // A time: on that day. Siri writes "p.m." and bare hours after "at".
        let dentist = AddTaskIntent.add("dentist tomorrow at 3 for 30 minutes", in: context, now: now)
        #expect(dentist.title == "Dentist")
        #expect(dentist.sentence == "Added Dentist, tomorrow at \(DayKeyFormatter.formatTime(minuteOfDay: 900)), for 30 min.")
        let spokenPM = AddTaskIntent.add("Call the bank at 4:30 p.m.", in: context, now: now)
        #expect(spokenPM.title == "Call the bank")
        // A day alone: all day. Nothing: the Inbox.
        let plants = AddTaskIntent.add("water plants tomorrow", in: context, now: now)
        #expect(plants.whereLine == "Tomorrow, all day")
        let mum = AddTaskIntent.add("call mum", in: context, now: now)
        #expect(mum.sentence == "Added Call mum to the Inbox.")

        let saved = try context.fetch(FetchDescriptor<PlannerTask>())
        let dentistTask = try #require(saved.first { $0.title == "Dentist" })
        #expect(dentistTask.dayKey == tomorrowKey && dentistTask.startMinuteOfDay == 900 && dentistTask.durationMinutes == 30)
        #expect(saved.first { $0.title == "Call the bank" }?.startMinuteOfDay == 990)
        #expect(saved.first { $0.title == "Call mum" }?.isInbox == true)
        #expect(TaskWhen.describe(dentistTask, now: now) == "Tomorrow, \(DayKeyFormatter.formatTime(minuteOfDay: 900))")

        // Nothing under way: said plainly.
        let nothing = MarkTaskDoneIntent.markDone(nil, in: context, now: now)
        #expect(nothing == "Nothing is under way right now.")

        // A task under way now: "Mark it done" ticks it.
        let minute = DayKeyFormatter.minuteOfDay(from: now)
        let start = min(max(0, minute - 5), 1440 - 30)
        let key = DayKeyFormatter.string(from: now)
        let laundry = PlannerTask(title: "Laundry", dayKey: key, startMinuteOfDay: start, durationMinutes: 30)
        context.insert(laundry)
        try context.save()
        let snapshot = DaySnapshot.make(in: context, now: now)
        #expect(NowAndNextIntent.sentence(for: snapshot, at: now).hasPrefix("Now: Laundry, until "))
        let done = MarkTaskDoneIntent.markDone(nil, in: context, now: now)
        // With what comes next: the bank call added above for 16:30 today.
        #expect(done == "Done: Laundry. Next: Call the bank at \(DayKeyFormatter.formatTime(minuteOfDay: 990)).")
        #expect(laundry.isCompleted(on: key))
        // By name, again: already done.
        let again = MarkTaskDoneIntent.markDone(laundry.id, in: context, now: now)
        #expect(again == "Laundry was already done.")
        // Today's list for Siri leaves out what is done, and ends with the Inbox.
        let names = TaskEntityQuery.today(in: context, now: now).map(\.title)
        #expect(!names.contains("Laundry") && names.last == "Call mum")
    }

    @Test("A copy changed here is written to Calendar, unless it is kept apart, deleted, in the Inbox or never read")
    @MainActor
    func copiesChangedHereGoToCalendar() throws {
        // Keys: an event, one time of a repeating event, and a key that is not an event.
        #expect(CalendarSync.eventReference(from: "cal-AB12:CD-34")?.id == "AB12:CD-34")
        #expect(CalendarSync.eventReference(from: "cal-AB12:CD-34")?.day == nil)
        #expect(CalendarSync.eventReference(from: "cal-AB12-2026-12-20")?.id == "AB12")
        #expect(CalendarSync.eventReference(from: "cal-AB12-2026-12-20")?.day == "2026-12-20")
        #expect(CalendarSync.eventReference(from: "rem-AB12") == nil)

        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        func copy(_ title: String) -> PlannerTask {
            let task = PlannerTask(title: title, dayKey: "2026-12-20", startMinuteOfDay: 600, durationMinutes: 60,
                                   externalSource: .appleCalendar, externalIdentifier: "cal-\(title)")
            task.externalFingerprint = CalendarSync.fingerprint(of: task)
            context.insert(task)
            return task
        }
        let moved = copy("Moved")
        moved.startMinuteOfDay = 660
        let renamed = copy("Renamed")
        renamed.title = "Renamed again"
        let untouched = copy("Untouched")
        let apart = copy("Apart")
        apart.durationMinutes = 30
        let hidden = copy("Hidden")
        hidden.startMinuteOfDay = 700
        hidden.isHiddenLocally = true
        let inbox = copy("Inbox")
        inbox.dayKey = nil
        let neverRead = copy("Never read")
        neverRead.externalFingerprint = nil
        let mine = PlannerTask(title: "Mine", dayKey: "2026-12-20", startMinuteOfDay: 600)
        context.insert(mine)

        let changed = CalendarSync.changedHere([moved, renamed, untouched, apart, hidden, inbox, neverRead, mine],
                                               keptApart: [apart.id.uuidString])
        #expect(Set(changed.map(\.title)) == ["Moved", "Renamed again"])
        _ = untouched
    }

    @Test("A calendar change reaches its copy unless it was changed here; a deleted event takes its copy unless ticked")
    @MainActor
    func calendarChangesReachCopies() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        func all() -> [PlannerTask] { (try? context.fetch(FetchDescriptor<PlannerTask>())) ?? [] }
        func event(_ key: String, _ title: String, day: String = "2026-12-20", at start: Int? = 600, legacy: [String] = []) -> CalendarSync.Event {
            CalendarSync.Event(key: key, legacyKeys: legacy, title: title, notes: "", dayKey: day, startMinute: start, durationMinutes: 60, isAllDay: start == nil)
        }
        let window = "2026-12-18"..."2027-01-02"
        func sync(_ events: [CalendarSync.Event], removes: Bool = true) {
            CalendarSync.apply(events, window: window, removesMissing: removes, to: all(), in: context)
            try? context.save()
        }

        // Copied in once.
        sync([event("cal-a", "Standup"), event("cal-b", "Lunch"), event("cal-c", "Review"), event("cal-d", "Gym")])
        #expect(all().count == 4)
        sync([event("cal-a", "Standup"), event("cal-b", "Lunch"), event("cal-c", "Review"), event("cal-d", "Gym")])
        #expect(all().count == 4)
        func copy(_ title: String) -> PlannerTask? { all().first { $0.title == title } }

        // Moved in Calendar, untouched here: the copy follows.
        sync([event("cal-a", "Standup", day: "2026-12-21", at: 540), event("cal-b", "Lunch"), event("cal-c", "Review"), event("cal-d", "Gym")])
        #expect(copy("Standup")?.dayKey == "2026-12-21" && copy("Standup")?.startMinuteOfDay == 540)

        // Moved here first: Calendar's later change leaves it where the user put it.
        copy("Lunch")?.startMinuteOfDay = 780
        try context.save()
        sync([event("cal-a", "Standup", day: "2026-12-21", at: 540), event("cal-b", "Lunch break", at: 720), event("cal-c", "Review"), event("cal-d", "Gym")])
        #expect(copy("Lunch")?.startMinuteOfDay == 780)
        #expect(copy("Lunch break") == nil)

        // Deleted in Calendar: gone, unless ticked.
        copy("Review")?.toggleCompleted(on: "2026-12-20")
        try context.save()
        sync([event("cal-a", "Standup", day: "2026-12-21", at: 540), event("cal-b", "Lunch break", at: 720)], removes: false)
        #expect(all().count == 4)
        sync([event("cal-a", "Standup", day: "2026-12-21", at: 540), event("cal-b", "Lunch break", at: 720)])
        #expect(copy("Gym") == nil)
        #expect(copy("Review") != nil)

        // A copy from before: found by its old key, renamed, and kept as it is the first time.
        let old = PlannerTask(title: "Dentist", dayKey: "2026-12-22", startMinuteOfDay: 900, durationMinutes: 60, externalSource: .appleCalendar, externalIdentifier: "cal-e-2026-12-22")
        context.insert(old)
        try context.save()
        // One that already differs from Calendar may have been moved here, so it stays.
        let moved = PlannerTask(title: "Physio", dayKey: "2026-12-22", startMinuteOfDay: 600, durationMinutes: 60, externalSource: .appleCalendar, externalIdentifier: "cal-g-2026-12-22")
        context.insert(moved)
        try context.save()
        let before = [event("cal-a", "Standup", day: "2026-12-21", at: 540), event("cal-b", "Lunch break", at: 720)]
        sync(before + [
            event("cal-e", "Dentist", day: "2026-12-22", at: 900, legacy: ["cal-e-2026-12-22"]),
            event("cal-g", "Physio", day: "2026-12-22", at: 660, legacy: ["cal-g-2026-12-22"])
        ])
        #expect(old.externalIdentifier == "cal-e" && old.startMinuteOfDay == 900)
        #expect(moved.externalIdentifier == "cal-g" && moved.startMinuteOfDay == 600)
        // Afterwards a matching one follows Calendar like the rest.
        sync(before + [
            event("cal-e", "Dentist", day: "2026-12-22", at: 1000, legacy: ["cal-e-2026-12-22"]),
            event("cal-g", "Physio", day: "2026-12-22", at: 660, legacy: ["cal-g-2026-12-22"])
        ])
        #expect(old.startMinuteOfDay == 1000)

        // Outside the days read, nothing is taken for deleted.
        let far = PlannerTask(title: "Trip", dayKey: "2027-03-01", startMinuteOfDay: 600, durationMinutes: 60, externalSource: .appleCalendar, externalIdentifier: "cal-f-2027-03-01")
        context.insert(far)
        try context.save()
        sync([])
        #expect(copy("Trip") != nil && copy("Review") != nil)
        #expect(copy("Standup") == nil)
    }

    @Test("Focus is offered only for a task under way or starting within the half hour, and its label follows the timer")
    func focusOnlyWhenItCanStart() {
        // An 18:00-19:00 task.
        func focusable(_ nowMinute: Int, today: Bool = true) -> Bool {
            FocusTimerView.isFocusable(startMinute: 1080, durationMinutes: 60, isToday: today, nowSecond: nowMinute * 60)
        }
        #expect(focusable(1050))          // 17:30, starting in half an hour
        #expect(!focusable(1040))         // 17:20, too early
        #expect(focusable(1100))          // under way
        #expect(!focusable(1140))         // over
        #expect(!focusable(1100, today: false))
        #expect(FocusTimerView.phaseLabel(remaining: 300, isRunning: true, isBreak: false) == "Focusing")
        #expect(FocusTimerView.phaseLabel(remaining: 300, isRunning: false, isBreak: false) == "Paused")
        #expect(FocusTimerView.phaseLabel(remaining: 300, isRunning: true, isBreak: true) == "Break")
        #expect(FocusTimerView.phaseLabel(remaining: 0, isRunning: false, isBreak: false) == "Time's Up")
    }

    @Test("Duplicate cleanup keeps the oldest bookend and imported item, and leaves ordinary tasks alone")
    @MainActor
    func duplicateCleanupRemovesRepeatedAnchorsAndImports() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext

        let original = PlannerTask(title: "Bedtime", iconName: "moon.stars.fill", dayKey: "2026-12-01",
                                   startMinuteOfDay: 1380, isBookendAnchor: true, recurrence: .daily)
        original.createdAt = Date(timeIntervalSince1970: 1_000)
        let copy = PlannerTask(title: "Bedtime", iconName: "moon.stars.fill", dayKey: "2026-12-10",
                               startMinuteOfDay: 1350, isBookendAnchor: true, recurrence: .daily)
        copy.createdAt = Date(timeIntervalSince1970: 2_000)
        let morning = PlannerTask(title: "Wake Up", iconName: "sun.max.fill", dayKey: "2026-12-01",
                                  startMinuteOfDay: 450, isBookendAnchor: true, recurrence: .daily)
        let eventA = PlannerTask(title: "Sleep", dayKey: "2026-12-16", startMinuteOfDay: 1380,
                                 externalSource: .appleCalendar, externalIdentifier: "cal-1-2026-12-16")
        let eventB = PlannerTask(title: "Sleep", dayKey: "2026-12-16", startMinuteOfDay: 1380,
                                 externalSource: .appleCalendar, externalIdentifier: "cal-1-2026-12-16")
        eventB.createdAt = eventA.createdAt.addingTimeInterval(5)
        let twinA = PlannerTask(title: "Read", dayKey: "2026-12-16", startMinuteOfDay: 1300)
        let twinB = PlannerTask(title: "Read", dayKey: "2026-12-16", startMinuteOfDay: 1300)
        for task in [original, copy, morning, eventA, eventB, twinA, twinB] { context.insert(task) }
        try context.save()

        let removed = TaskDeduplicator.removeDuplicates(in: context)
        let remaining = try context.fetch(FetchDescriptor<PlannerTask>())

        #expect(removed == 2)
        #expect(remaining.contains { $0.id == original.id })
        #expect(!remaining.contains { $0.id == copy.id })
        #expect(remaining.contains { $0.id == morning.id })
        #expect(remaining.filter { $0.externalIdentifier == "cal-1-2026-12-16" }.count == 1)
        // User-created look-alikes are intentional and must survive.
        #expect(remaining.filter { $0.title == "Read" }.count == 2)
    }

    @Test("Wake-up and bedtime are a soft boundary: drops land anywhere in the day and are flagged")
    func dayWindowIsSoft() {
        // Wake 07:30, bed 23:00.
        let inside = SpatialDragCoordinator.placeInDay(minute: 600, durationMinutes: 60, wakeMinute: 450, sleepMinute: 1380)
        #expect(inside.minute == 600 && inside.edge == nil)

        // Before wake-up: allowed where it was dropped, and flagged.
        let early = SpatialDragCoordinator.placeInDay(minute: 300, durationMinutes: 30, wakeMinute: 450, sleepMinute: 1380)
        #expect(early.minute == 300 && early.edge == .wake)

        // A 60m task at 22:30 ends after bedtime: allowed, and flagged.
        let late = SpatialDragCoordinator.placeInDay(minute: 1350, durationMinutes: 60, wakeMinute: 450, sleepMinute: 1380)
        #expect(late.minute == 1350 && late.edge == .sleep)

        let exactlyFits = SpatialDragCoordinator.placeInDay(minute: 1320, durationMinutes: 60, wakeMinute: 450, sleepMinute: 1380)
        #expect(exactlyFits.minute == 1320 && exactlyFits.edge == nil)

        // The calendar day is still a hard edge: a task cannot run past midnight.
        let pastMidnight = SpatialDragCoordinator.placeInDay(minute: 1430, durationMinutes: 60, wakeMinute: 450, sleepMinute: 1380)
        #expect(pastMidnight.minute == 1380 && pastMidnight.edge == .sleep)

        // A bedtime after midnight (0:30) counts as the end of the day.
        let lateNight = SpatialDragCoordinator.placeInDay(minute: 1410, durationMinutes: 30, wakeMinute: 420, sleepMinute: 30)
        #expect(lateNight.minute == 1410 && lateNight.edge == nil)
        let beforeWake = SpatialDragCoordinator.placeInDay(minute: 120, durationMinutes: 30, wakeMinute: 420, sleepMinute: 30)
        #expect(beforeWake.minute == 120 && beforeWake.edge == .wake)

        // Onboarding keeps a bedtime after midnight as chosen, and Bedtime closes the day.
        #expect(DayWindow.normalizedSleepMinute(wake: 420, sleep: 30) == 30)
        #expect(DayWindow.normalizedSleepMinute(wake: 420, sleep: 480) == 540)
        #expect(DayWindow.windDownStartMinute(wake: 420, sleep: 30) == 1410)
        #expect(DayWindow.windDownStartMinute(wake: 420, sleep: 1380) == 1380)
    }

    @Test("A drop flags the task whose time it would overlap, ignoring the dragged task")
    func occupiedSlotDetection() {
        func block(_ start: Int, _ duration: Int) -> TimelineRenderBlock {
            TimelineRenderBlock(
                id: UUID(), taskID: UUID(), title: "T", notes: "",
                iconName: "circle", colorToken: "sage",
                startMinute: start, durationMinutes: duration,
                isCompleted: false, isBookendAnchor: false, isExternal: false,
                energyImpact: .neutral, subtaskCount: 0, completedSubtaskCount: 0,
                height: TimelineLayoutEngine.cardHeight(durationMinutes: duration, visibleSubtasksCount: 0)
            )
        }
        let walk = block(720, 45)   // 12:00–12:45
        let dragged = block(600, 60) // 10:00–11:00
        let slots = TimelineLayoutEngine.buildSlots(blocks: [walk, dragged], includeGaps: true)

        // 11:50 for 30m runs into the walk.
        #expect(SpatialDragCoordinator.occupiedTaskID(startMinute: 710, durationMinutes: 30, in: slots, excluding: dragged.taskID) == walk.taskID)
        // Ending exactly at 12:00, or starting exactly at 12:45, doesn't overlap.
        #expect(SpatialDragCoordinator.occupiedTaskID(startMinute: 690, durationMinutes: 30, in: slots, excluding: dragged.taskID) == nil)
        #expect(SpatialDragCoordinator.occupiedTaskID(startMinute: 765, durationMinutes: 30, in: slots, excluding: dragged.taskID) == nil)
        // Hovering over its own old slot isn't flagged.
        #expect(SpatialDragCoordinator.occupiedTaskID(startMinute: 610, durationMinutes: 60, in: slots, excluding: dragged.taskID) == nil)
    }

    @Test("A task picked up and put down without moving keeps its own time, even off the 5-minute grid")
    @MainActor
    func dropAtOriginalTime() {
        let coordinator = SpatialDragCoordinator()
        coordinator.timelineViewportFrame = CGRect(x: 0, y: 100, width: 393, height: 700)
        coordinator.timelineScrollOffsetY = 0
        let task = PlannerTask(title: "Reading", dayKey: "2026-12-16", startMinuteOfDay: 1262, durationMinutes: 60) // 21:02
        let block = TimelineRenderBlock(
            id: UUID(), taskID: task.id, title: task.title, notes: "",
            iconName: "book.fill", colorToken: "sky",
            startMinute: 1262, durationMinutes: 60,
            isCompleted: false, isBookendAnchor: false, isExternal: false,
            energyImpact: .neutral, subtaskCount: 0, completedSubtaskCount: 0,
            height: TimelineLayoutEngine.cardHeight(durationMinutes: 60, visibleSubtasksCount: 0)
        )
        coordinator.currentSlots = TimelineLayoutEngine.buildSlots(blocks: [block], includeGaps: true)

        // Grab it 30pt below its start and hold still.
        let startY = TimelineLayoutEngine.yOffset(forStartMinute: 1262, in: coordinator.currentSlots)!
        let fingerY = 100 + coordinator.timelineContentTopPadding + startY + 30
        coordinator.beginTaskDrag(task: task, at: CGPoint(x: 200, y: fingerY))
        #expect(coordinator.currentTarget == .timeline(minuteOfDay: 1262))
        coordinator.cancelDrag()

        #expect(SpatialDragCoordinator.dropMinute(rawMinute: 1264, originalStartMinute: 1262) == 1262)
        #expect(SpatialDragCoordinator.dropMinute(rawMinute: 1260, originalStartMinute: 1262) == 1262)
        #expect(SpatialDragCoordinator.dropMinute(rawMinute: 1266, originalStartMinute: 1262) == 1265)
        #expect(SpatialDragCoordinator.dropMinute(rawMinute: 1263, originalStartMinute: nil) == 1265)
    }

    @Test("Free time opens to about a minute per point while dragging")
    func gapsExpandForDrag() {
        #expect(TimelineLayoutEngine.gapHeight(durationMinutes: 600) == 116)
        #expect(TimelineLayoutEngine.gapHeight(durationMinutes: 600, expandedForDrag: true) == 600)
        #expect(TimelineLayoutEngine.gapHeight(durationMinutes: 20, expandedForDrag: true) == 46)
        #expect(TimelineLayoutEngine.gapHeight(durationMinutes: 1000, expandedForDrag: true) == TimelineLayoutEngine.dragGapMaxHeight)

        func block(_ start: Int, _ duration: Int) -> TimelineRenderBlock {
            TimelineRenderBlock(
                id: UUID(), taskID: UUID(), title: "t", notes: "",
                iconName: "book.fill", colorToken: "sky",
                startMinute: start, durationMinutes: duration,
                isCompleted: false, isBookendAnchor: false, isExternal: false,
                energyImpact: .neutral, subtaskCount: 0, completedSubtaskCount: 0,
                height: TimelineLayoutEngine.cardHeight(durationMinutes: duration, visibleSubtasksCount: 0)
            )
        }
        // 9:00-10:00, then free until 20:00: ten hours.
        let blocks = [block(540, 60), block(1200, 60)]
        let open = TimelineLayoutEngine.buildSlots(blocks: blocks, expandedForDrag: true)
        let gapTop = TimelineLayoutEngine.yOffset(forStartMinute: 600, in: open)!
        // Ten points into the open gap is ten minutes in, not ~50.
        let minute = TimelineLayoutEngine.snappedMinuteOfDay(forLocalY: gapTop + 10, in: open, stepMinutes: 1)
        #expect(abs(minute - 610) <= 1)
    }

    @Test("The focus countdown keeps time from its deadline, through pauses and time away")
    func focusCountdownKeepsDeadline() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
        var countdown = FocusCountdown(seconds: 900, startingAt: start)
        #expect(countdown.remainingSeconds(at: start) == 900)
        // Half a second in still reads 15:00, and 30s away in the background counts.
        #expect(countdown.remainingSeconds(at: start + 0.5) == 900)
        #expect(countdown.remainingSeconds(at: start + 30) == 870)

        countdown.pause(at: start + 30)
        #expect(!countdown.isRunning)
        #expect(countdown.remainingSeconds(at: start + 500) == 870)

        countdown.resume(at: start + 500)
        #expect(countdown.remainingSeconds(at: start + 510) == 860)
        #expect(!countdown.isFinished(at: start + 1369))
        #expect(countdown.isFinished(at: start + 1370))
        #expect(countdown.remainingSeconds(at: start + 2000) == 0)
    }

    @Test("A full focus block runs to the block's end once it's under way")
    func fullBlockUsesTimeLeft() {
        // 18:00-19:00, focusing at 18:20.
        #expect(FocusTimerView.fullBlockSeconds(startMinute: 1080, durationMinutes: 60, isToday: true, nowSecond: 1100 * 60) == 40 * 60)
        // Before it starts, or on another day: the whole block.
        #expect(FocusTimerView.fullBlockSeconds(startMinute: 1080, durationMinutes: 60, isToday: true, nowSecond: 1000 * 60) == 3600)
        #expect(FocusTimerView.fullBlockSeconds(startMinute: 1080, durationMinutes: 60, isToday: false, nowSecond: 1100 * 60) == 3600)
        // Never less than a minute in its last moments.
        #expect(FocusTimerView.fullBlockSeconds(startMinute: 1080, durationMinutes: 60, isToday: true, nowSecond: 1139 * 60 + 50) == 60)
    }

    @Test("Focus measures one timer against the task, through rounds, breaks and time away")
    func focusSessionRoundsAndBreaks() {
        let t0 = Date(timeIntervalSinceReferenceDate: 2_000_000)
        // A 60-minute task, 20 minutes in: 40 minutes of work left, the arch a third full.
        var session = FocusSession(taskID: UUID(), dayKey: "2026-12-19", taskSeconds: 3600, secondsLeft: 2400, mode: .twentyFive, now: t0)
        #expect(abs(session.taskFraction(at: t0) - 1.0 / 3) < 0.001)
        #expect(session.shown.remainingSeconds(at: t0) == 1500)
        #expect(session.label(at: t0) == "Focusing")
        // The round ends 25 minutes on, at 45 of 60: the notch.
        #expect(abs((session.roundEndFraction(at: t0) ?? 0) - 0.75) < 0.001)

        // Away for 27 minutes: the round ended at 25 and a 5-minute break began then.
        let rang1 = session.advance(to: t0 + 27 * 60)
        #expect(rang1)
        #expect(session.isBreak)
        #expect(session.label(at: t0 + 27 * 60) == "Break")
        #expect(session.shown.remainingSeconds(at: t0 + 27 * 60) == 180)
        // The task doesn't count down through the break.
        #expect(session.task.remainingSeconds(at: t0 + 27 * 60) == 900)
        #expect(session.roundEndFraction(at: t0 + 27 * 60) == nil)

        // The break ends at 30; the next round is only the 15 minutes the task has left.
        let rang2 = session.advance(to: t0 + 31 * 60)
        #expect(rang2)
        #expect(!session.isBreak)
        #expect(session.shown.remainingSeconds(at: t0 + 31 * 60) == 840)
        // Nothing more is due yet: no bell.
        let rang3 = session.advance(to: t0 + 32 * 60)
        #expect(!rang3)

        // Paused, nothing moves; the label says so.
        session.pause(at: t0 + 32 * 60)
        #expect(session.label(at: t0 + 50 * 60) == "Paused")
        #expect(session.shown.remainingSeconds(at: t0 + 50 * 60) == 780)
        session.resume(at: t0 + 50 * 60)

        // The task's time runs out: Time's Up, and everything stops.
        let rang4 = session.advance(to: t0 + 70 * 60)
        #expect(rang4)
        #expect(session.isTimeUp(at: t0 + 70 * 60))
        #expect(session.label(at: t0 + 70 * 60) == "Time's Up")
        #expect(!session.isRunning)
        let rang5 = session.advance(to: t0 + 80 * 60)
        #expect(!rang5)

        // Ten more minutes: running again, and the arch measures the longer task.
        session.addTime(minutes: 10, at: t0 + 80 * 60)
        #expect(session.shown.remainingSeconds(at: t0 + 80 * 60) == 600)
        #expect(session.taskSeconds == 4200)
    }

    @Test("Changing the Focus mode starts a fresh round from the work left, paused or not")
    func focusSessionModeChange() {
        let t0 = Date(timeIntervalSinceReferenceDate: 3_000_000)
        var session = FocusSession(taskID: UUID(), dayKey: "2026-12-19", taskSeconds: 5400, secondsLeft: 5400, mode: .untilEnd, now: t0)
        #expect(session.phase == nil)
        #expect(session.label(at: t0) == "Focusing")
        session.setMode(.fifty, at: t0 + 600)
        #expect(session.shown.remainingSeconds(at: t0 + 600) == 3000)
        session.pause(at: t0 + 700)
        session.setMode(.twentyFive, at: t0 + 800)
        #expect(!session.isRunning)
        #expect(session.shown.remainingSeconds(at: t0 + 900) == 1500)
        // A round never runs past the task: 9 minutes left gives a 9-minute round (B15).
        let short = FocusSession(taskID: UUID(), dayKey: "2026-12-19", taskSeconds: 1800, secondsLeft: 540, mode: .twentyFive, now: t0)
        #expect(short.shown.remainingSeconds(at: t0) == 540)
        // Without seconds: minutes, rounded up.
        #expect(FocusTimerView.formatted(3725, hideSeconds: false) == "1:02:05")
        #expect(FocusTimerView.formatted(125, hideSeconds: true) == "3 min")
        #expect(FocusTimerView.formatted(3725, hideSeconds: true) == "1 h 3 min")
    }

    @Test("The Live Activity's Pause and Done act on the session and the saved task")
    @MainActor
    func focusActivityButtons() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        let now = Date()
        let task = PlannerTask(
            title: "Write report",
            iconName: "pencil",
            dayKey: DayKeyFormatter.string(from: now),
            // Started now, or earlier if that would run past midnight.
            startMinuteOfDay: min(DayKeyFormatter.minuteOfDay(from: now), 1440 - 30),
            durationMinutes: 30
        )
        context.insert(task)
        try context.save()

        let suite = "focusActivityButtons-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FocusSessionStore(defaults: defaults)
        store.open(task, present: false, now: now)
        #expect(store.session?.isRunning == true)

        store.perform(.togglePause, in: context, now: now.addingTimeInterval(60))
        #expect(store.session?.isRunning == false)
        store.perform(.togglePause, in: context, now: now.addingTimeInterval(90))
        #expect(store.session?.isRunning == true)

        // The arch the Lock Screen draws fills by itself: the task's length, ending when the
        // work left runs out.
        let session = try #require(store.session)
        let (state, stale) = FocusLiveActivityManager.contentState(for: session, now: now.addingTimeInterval(90))
        let span = try #require(state.taskInterval)
        #expect(abs(span.upperBound.timeIntervalSince(span.lowerBound) - 1800) < 1)
        #expect(stale == session.task.endDate)
        #expect(!state.isPaused && !state.isTimeUp)

        store.perform(.complete, in: context, now: now.addingTimeInterval(120))
        #expect(task.isCompleted(on: DayKeyFormatter.string(from: now)))
        #expect(store.session == nil)
    }

    @Test("A widget reads what is on now, what is next and what is still to come; old saved days load")
    func widgetNowNextAndLeft() throws {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: Date())
        func item(_ title: String, _ start: Int, _ length: Int, done: Bool = false) -> WidgetTaskItem {
            WidgetTaskItem(id: UUID(), title: title, iconName: "circle", colorToken: "sage",
                           startMinute: start, durationMinutes: length, isCompleted: done, isAllDay: false)
        }
        let long = item("Long", 540, 120)       // 9:00 to 11:00
        let short = item("Short", 600, 30)      // 10:00 to 10:30, inside Long
        let ticked = item("Ticked", 615, 30, done: true)
        let later = item("Later", 720, 60)
        let snapshot = WidgetDaySnapshot(
            upcomingBlocks: [later, ticked, long, short], inboxItems: [],
            dailyEnergyUsed: 0, dailyEnergyLimit: 100, updatedAt: day, day: day
        )
        let tenFifteen = try #require(calendar.date(byAdding: .minute, value: 620, to: day))

        // Of two under way, the one ending soonest; a ticked one is never "now".
        #expect(snapshot.running(at: tenFifteen)?.title == "Short")
        #expect(snapshot.next(at: tenFifteen)?.title == "Later")
        // A ticked task stays listed, ticked, until it ends, so the tick can be taken back.
        #expect(snapshot.notOver(at: tenFifteen).map(\.title) == ["Long", "Short", "Ticked", "Later"])
        // Another day's list shows nothing.
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: tenFifteen))
        #expect(snapshot.notOver(at: tomorrow).isEmpty)
        #expect(snapshot.running(at: tomorrow) == nil)

        // A day saved before Wake Up and Bedtime were kept still loads, without them.
        let data = try JSONEncoder().encode(snapshot)
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "bookends")
        let old = try JSONDecoder().decode(WidgetDaySnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.bookends == nil)
        #expect(old.upcomingBlocks.count == 4)
    }

    @Test("Deleting a repeating task removes one day, the days after it, or the series")
    @MainActor
    func recurringDeleteScopes() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))!
        let wednesday = calendar.date(byAdding: .day, value: 2, to: monday)!
        let thursday = calendar.date(byAdding: .day, value: 3, to: monday)!

        let task = PlannerTask(title: "Stretch", dayKey: DayKeyFormatter.string(from: monday, calendar: calendar), startMinuteOfDay: 480, durationMinutes: 15, recurrence: .daily)
        context.insert(task)

        task.deleteRecurring(.thisOccurrence, on: wednesday, in: context, calendar: calendar)
        #expect(!task.occurs(on: wednesday, calendar: calendar))
        #expect(task.occurs(on: thursday, calendar: calendar))

        task.deleteRecurring(.futureOccurrences, on: thursday, in: context, calendar: calendar)
        #expect(task.occurs(on: monday, calendar: calendar))
        #expect(!task.occurs(on: thursday, calendar: calendar))

        task.deleteRecurring(.entireSeries, on: monday, in: context, calendar: calendar)
        #expect(try context.fetch(FetchDescriptor<PlannerTask>()).isEmpty)
    }

    @Test("Undo puts a moved task back, and brings a deleted one back with its subtasks")
    @MainActor
    func undoRestoresMovesAndDeletes() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        let task = PlannerTask(title: "gym", dayKey: "2026-12-16", startMinuteOfDay: 1080, recurrence: .daily)
        task.excludedDayKeys = ["2026-12-20"]
        task.subtasks.append(TaskSubtask(title: "stretch", sortOrder: 0))
        context.insert(task)
        try context.save()
        let center = UndoCenter()

        center.record("Moved to 08:00", before: [task])
        task.startMinuteOfDay = 480
        task.dayKey = "2026-12-17"
        try context.save()
        center.undo(in: context)
        #expect(task.startMinuteOfDay == 1080)
        #expect(task.dayKey == "2026-12-16")
        #expect(center.entry == nil)

        let id = task.id
        center.record("Deleted gym", before: [task])
        context.delete(task)
        try context.save()
        center.undo(in: context)
        let restored = try context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.id == id }))
        #expect(restored.count == 1)
        #expect(restored.first?.startMinuteOfDay == 1080)
        #expect(restored.first?.recurrence == .daily)
        #expect(restored.first?.excludedDayKeys == ["2026-12-20"])
        #expect(restored.first?.subtasks.map(\.title) == ["stretch"])
    }

    @Test("Calendar dots show each day's task colours once, leaving out bookends")
    func dotColorTokensPerDay() {
        let calendar = Calendar(identifier: .gregorian)
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12))!
        let tuesday = calendar.date(byAdding: .day, value: 1, to: monday)!
        let mondayKey = DayKeyFormatter.string(from: monday, calendar: calendar)
        let tuesdayKey = DayKeyFormatter.string(from: tuesday, calendar: calendar)

        let tasks = [
            PlannerTask(title: "a", category: .social, dayKey: mondayKey, startMinuteOfDay: 540),
            PlannerTask(title: "b", category: .social, dayKey: mondayKey, startMinuteOfDay: 600),
            PlannerTask(title: "c", category: .productivity, dayKey: tuesdayKey, startMinuteOfDay: 600),
            PlannerTask(title: "daily", category: .health, dayKey: mondayKey, startMinuteOfDay: 480, recurrence: .daily),
            PlannerTask(title: "wake", dayKey: mondayKey, startMinuteOfDay: 420, isBookendAnchor: true, recurrence: .daily)
        ]
        let dots = TimelineLayoutEngine.dotColorTokens(for: [monday, tuesday], tasks: tasks, calendar: calendar)
        #expect(dots[mondayKey] == ["peach", "sage"])
        #expect(dots[tuesdayKey] == ["sky", "sage"])
    }

    @Test("The week strip's small rings show each day's timed tasks at their times, in order")
    func ringSegmentsPerDay() {
        let calendar = Calendar(identifier: .gregorian)
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12))!
        let tuesday = calendar.date(byAdding: .day, value: 1, to: monday)!
        let mondayKey = DayKeyFormatter.string(from: monday, calendar: calendar)
        let tuesdayKey = DayKeyFormatter.string(from: tuesday, calendar: calendar)

        let tasks = [
            PlannerTask(title: "late", category: .social, dayKey: mondayKey, startMinuteOfDay: 1380, durationMinutes: 120),
            PlannerTask(title: "a", category: .productivity, dayKey: mondayKey, startMinuteOfDay: 600, durationMinutes: 30),
            PlannerTask(title: "untimed", category: .leisure, dayKey: mondayKey, startMinuteOfDay: nil),
            PlannerTask(title: "daily", category: .health, dayKey: mondayKey, startMinuteOfDay: 480, durationMinutes: 15, recurrence: .daily),
            PlannerTask(title: "wake", dayKey: mondayKey, startMinuteOfDay: 420, isBookendAnchor: true, recurrence: .daily)
        ]
        let rings = TimelineLayoutEngine.ringSegments(for: [monday, tuesday], tasks: tasks, calendar: calendar)
        #expect(rings[mondayKey] == [
            DayRingSegment(startMinute: 480, endMinute: 495, colorToken: "sage"),
            DayRingSegment(startMinute: 600, endMinute: 630, colorToken: "sky"),
            // A task running past midnight stops at the end of its day.
            DayRingSegment(startMinute: 1380, endMinute: 1440, colorToken: "peach")
        ])
        #expect(rings[tuesdayKey] == [DayRingSegment(startMinute: 480, endMinute: 495, colorToken: "sage")])
    }

    @Test("New tasks default to the next quarter hour, never a time already past")
    func nextStartMinuteRoundsUp() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func at(_ h: Int, _ m: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: h, minute: m))!
        }
        #expect(TimelineLayoutEngine.nextStartMinute(after: at(16, 21), calendar: calendar) == 16 * 60 + 30)
        #expect(TimelineLayoutEngine.nextStartMinute(after: at(16, 30), calendar: calendar) == 16 * 60 + 30)
        #expect(TimelineLayoutEngine.nextStartMinute(after: at(16, 31), calendar: calendar) == 16 * 60 + 45)
        #expect(TimelineLayoutEngine.nextStartMinute(after: at(23, 55), calendar: calendar) == 1425)
    }
}

private extension JSONDecoder {
    static var iso8601: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

@Test("Readable accents reach 4.5:1 on the canvas in both appearances, and white reads on deepened fills")
func readableAccentsMeetContrast() {
    let light = UITraitCollection(userInterfaceStyle: .light)
    let dark = UITraitCollection(userInterfaceStyle: .dark)
    for palette in TaskPaletteColor.allCases {
        let accent = TaskColorStyle(token: palette.rawValue).badgeColor
        for traits in [light, dark] {
            let text = UIColor(accent.readable()).resolvedColor(with: traits)
            let canvas = UIColor(PlannerTheme.paperCanvas).resolvedColor(with: traits)
            #expect(text.contrastRatio(with: canvas) >= 4.5, "\(palette) text in \(traits.userInterfaceStyle == .dark ? "dark" : "light")")
        }
        let fill = UIColor(palette.baseColor.readable(against: .white)).resolvedColor(with: light)
        #expect(fill.contrastRatio(with: .white) >= 4.5, "white on \(palette)")
    }
}

@Test("Times follow the locale's 12- or 24-hour clock")
func timesFollowLocaleClock() {
    let text = DayKeyFormatter.formatTime(minuteOfDay: 23 * 60 + 30)
    // Whichever clock the device uses, the formatter must follow it rather than hard-code one.
    let uses12Hour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") == true
    #expect(text.contains("11") == uses12Hour, "\(text)")
    #expect(text.contains("23") == !uses12Hour, "\(text)")
    // The same as the phone's own time pickers, leading zero included, in the app and its widgets.
    let phone = DateFormatter.localizedString(from: ClockTime.date(450), dateStyle: .none, timeStyle: .short)
    #expect(DayKeyFormatter.formatTime(minuteOfDay: 450) == phone)
    #expect(WidgetTheme.formatTime(minute: 450) == phone)
}

@Test("Every task has a category from its title, and its colour is always the category's")
@MainActor
func tasksTakeTheirCategoryColour() {
    #expect(TaskCategory.guess(title: "gym") == .health)
    #expect(TaskCategory.guess(title: "call mom") == .social)
    #expect(TaskCategory.guess(title: "Lecture on design") == .productivity)
    #expect(TaskCategory.guess(title: "Design the Timeline") == .productivity)
    #expect(TaskCategory.guess(title: "paint") == .leisure)
    #expect(TaskCategory.guess(title: "Workshop") == .productivity)
    #expect(TaskCategory.guess(title: "Team meetings") == .productivity)
    #expect(TaskCategory.guess(title: "qzxv") == .misc)
    #expect(TaskCategory.guess(title: "Bedtime", isBookendAnchor: true) == .routines)
    // Seven different colours, none of them an app colour choice made only for tasks.
    #expect(Set(TaskCategory.allCases.map(\.palette)).count == 7)
    #expect(!TaskPaletteColor.appColorChoices.contains(.slate))

    let gym = PlannerTask(title: "gym")
    #expect(gym.category == .health && gym.colorToken == TaskPaletteColor.sage.rawValue)
    gym.category = .leisure
    #expect(gym.colorToken == TaskPaletteColor.plum.rawValue)
    #expect(PlannerTask(title: "anything", category: .home).colorToken == TaskPaletteColor.clay.rawValue)

    let preferences = AppPreferences.shared
    #expect(preferences.colorToken(forNewTaskTitled: "   ") == preferences.defaultColorToken)
    #expect(preferences.colorToken(forNewTaskTitled: "gym") == TaskPaletteColor.sage.rawValue)
}

@Test("A task only goes inside a different, longer task that isn't a wake-up or bedtime anchor")
func nestingRules() {
    let a = UUID(), b = UUID()
    #expect(TaskNesting.canNest(childID: a, childDuration: 15, parentID: b, parentDuration: 60, parentIsBookend: false))
    #expect(!TaskNesting.canNest(childID: a, childDuration: 60, parentID: b, parentDuration: 60, parentIsBookend: false))
    #expect(!TaskNesting.canNest(childID: a, childDuration: 15, parentID: a, parentDuration: 60, parentIsBookend: false))
    #expect(!TaskNesting.canNest(childID: a, childDuration: 15, parentID: b, parentDuration: 60, parentIsBookend: true))
}

@Test("Subtasks made by the old drag show their title without the time typed into it")
func subtaskDisplayTitleDropsLegacyTime() {
    let time = DayKeyFormatter.formatTime(minuteOfDay: 360)
    #expect(TaskSubtask.displayTitle("\(time) · walk", startMinuteOfDay: 360) == "walk")
    // Those made before times were written as the phone writes them.
    let old = ClockTime.date(360).formatted(date: .omitted, time: .shortened)
    #expect(TaskSubtask.displayTitle("\(old) · walk", startMinuteOfDay: 360) == "walk")
    #expect(TaskSubtask.displayTitle("walk", startMinuteOfDay: 360) == "walk")
    #expect(TaskSubtask.displayTitle("\(time) · walk", startMinuteOfDay: nil) == "\(time) · walk")
}

@MainActor
@Test("Nesting a repeating task gives up only that day's occurrence")
func nestingRepeatingTaskKeepsSeries() throws {
    let container = try ModelContainer(
        for: PlannerTask.self, TaskSubtask.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let context = container.mainContext
    let parent = PlannerTask(title: "stretch", dayKey: "2026-12-16", startMinuteOfDay: 420, durationMinutes: 60)
    let child = PlannerTask(title: "walk", dayKey: "2026-12-16", startMinuteOfDay: 360, durationMinutes: 15)
    child.recurrenceRaw = RecurrenceFrequency.daily.rawValue
    context.insert(parent)
    context.insert(child)
    TaskNesting.nest(child, into: parent, on: "2026-12-16", in: context)
    #expect(parent.subtasks.map(\.title) == ["walk"])
    #expect(parent.subtasks.first?.startMinuteOfDay == 360)
    #expect(child.excludedDayKeys == ["2026-12-16"])
    #expect(try context.fetch(FetchDescriptor<PlannerTask>()).count == 2)
}

@MainActor
@Test("A day's drop limits follow its own Wake Up and Bedtime, and the anchors move freely")
func dayWindowFollowsAnchors() {
    func block(_ title: String, start: Int, bookend: Bool) -> TimelineRenderBlock {
        TimelineLayoutEngine.dayBlocks(
            from: [PlannerTask(title: title, dayKey: "2026-12-16", startMinuteOfDay: start, durationMinutes: 30, isBookendAnchor: bookend)],
            on: DayKeyFormatter.date(from: "2026-12-16")!
        )[0]
    }
    let rise = block("Wake Up", start: 390, bookend: true)
    let wind = block("Bedtime", start: 1380, bookend: true)
    let slots: [TimelineSlot] = [.task(rise), .task(wind)]

    let window = SpatialDragCoordinator.dayWindow(in: slots, draggedTaskID: nil, fallbackWake: 450, fallbackSleep: 1350)
    #expect(window.wake == 390)
    #expect(window.sleep == 1380)

    let none = SpatialDragCoordinator.dayWindow(in: [], draggedTaskID: nil, fallbackWake: 450, fallbackSleep: 1350)
    #expect(none.wake == 450 && none.sleep == 1350)

    let draggingAnchor = SpatialDragCoordinator.dayWindow(in: slots, draggedTaskID: rise.taskID, fallbackWake: 450, fallbackSleep: 1350)
    #expect(draggingAnchor.wake == 0 && draggingAnchor.sleep == 1440)
}

@Test("Swim gets a swimming icon")
func swimIcon() {
    #expect(IconSuggestionEngine.suggestSymbol(for: "swim") == "figure.pool.swim")
}

@Test("A new task's type gives it a starting energy level; unknown titles stay neutral")
func energyFollowsType() {
    #expect(IconSuggestionEngine.suggestEnergyImpact(for: "gym") == .rechargingLow)
    #expect(IconSuggestionEngine.suggestEnergyImpact(for: "team standup") == .drainingMedium)
    #expect(IconSuggestionEngine.suggestEnergyImpact(for: "qwertyuiop") == .neutral)
    #expect(IconSuggestionEngine.suggestEnergyImpact(for: "") == .neutral)
}

@MainActor
@Test("Tasks made before categories get the one their title suggests, and a chosen one is kept")
func olderTasksGetCategories() throws {
    let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
    let context = container.mainContext
    let old = PlannerTask(title: "gym", dayKey: "2026-12-16", startMinuteOfDay: 480)
    old.categoryRaw = ""
    old.colorToken = TaskPaletteColor.coral.rawValue
    let chosen = PlannerTask(title: "gym", category: .leisure)
    let event = PlannerTask(title: "Lecture", externalSource: .appleCalendar)
    event.categoryRaw = ""
    event.colorToken = TaskPaletteColor.sky.rawValue
    [old, chosen, event].forEach(context.insert)

    #expect(TaskCategorizing.needingCategory(in: [old, chosen, event]).count == 2)
    #expect(TaskCategorizing.assignMissing([old, chosen, event], in: context) == 2)
    #expect(old.category == .health && old.colorToken == TaskPaletteColor.sage.rawValue)
    #expect(chosen.category == .leisure)
    #expect(event.categoryRaw == TaskCategory.productivity.rawValue)
    #expect(TaskCategorizing.needingCategory(in: [old, chosen, event]).isEmpty)
}

@Test("A line typed in the Inbox goes where its day and time say, or waits in the Inbox")
func inboxCaptureLanding() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 21, minute: 30))!
    let today = calendar.startOfDay(for: now)
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!

    let milk = TaskTitleParser.parse("Buy milk tomorrow 5pm", now: now, calendar: calendar)
    #expect(milk?.cleanedTitle == "Buy milk")
    #expect(InboxActions.landing(for: milk, now: now, calendar: calendar) == .timed(day: tomorrow, minute: 17 * 60))

    // 18 December 2026 is a Friday, so Saturday is the next day.
    let gym = TaskTitleParser.parse("Gym saturday 9am", now: now, calendar: calendar)
    #expect(InboxActions.landing(for: gym, now: now, calendar: calendar) == .timed(day: tomorrow, minute: 9 * 60))

    let call = TaskTitleParser.parse("Call the bank tomorrow", now: now, calendar: calendar)
    #expect(InboxActions.landing(for: call, now: now, calendar: calendar) == .allDay(tomorrow))

    // A length alone keeps it in the Inbox, with that length.
    let read = TaskTitleParser.parse("Read chapter 30 min", now: now, calendar: calendar)
    #expect(read?.durationMinutes == 30)
    #expect(InboxActions.landing(for: read, now: now, calendar: calendar) == .inbox)

    #expect(InboxActions.landing(for: TaskTitleParser.parse("Plan the trip", now: now, calendar: calendar), now: now, calendar: calendar) == .inbox)
}

@MainActor
@Test("A backup keeps a repeating task's end day, skipped days and done days")
func backupKeepsRecurrence() throws {
    // The container has to outlive its context.
    let contextContainer1 = try ModelContainerFactory.makeModelContainer(inMemory: true)
    let context = contextContainer1.mainContext
    let task = PlannerTask(
        title: "gym", dayKey: "2026-12-01", startMinuteOfDay: 480, durationMinutes: 60,
        recurrence: .daily, recurrenceEndDayKey: "2026-12-31"
    )
    task.excludedDayKeys = ["2026-12-05"]
    task.completedDayKeys = ["2026-12-02", "2026-12-03"]
    task.inboxOrder = 4
    task.allDayOrder = 2
    context.insert(task)
    try context.save()

    let url = FileManager.default.temporaryDirectory.appendingPathComponent("struct-recurrence-\(UUID().uuidString).json")
    try BackupExportService.makeExportData(from: [task]).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    // The container has to outlive its context.
    let restoreContextContainer1 = try ModelContainerFactory.makeModelContainer(inMemory: true)
    let restoreContext = restoreContextContainer1.mainContext
    try BackupExportService.restoreBackup(from: url, into: restoreContext)
    let restored = try #require(try restoreContext.fetch(FetchDescriptor<PlannerTask>()).first)
    #expect(restored.recurrence == .daily)
    #expect(restored.recurrenceEndDayKey == "2026-12-31")
    #expect(restored.excludedDayKeys == ["2026-12-05"])
    #expect(restored.completedDayKeys == ["2026-12-02", "2026-12-03"])
    #expect(restored.inboxOrder == 4)
    #expect(restored.allDayOrder == 2)
    #expect(abs(restored.createdAt.timeIntervalSince(task.createdAt)) < 1)
}

@MainActor
@Test("A backup written before the repeat fields existed still restores")
func oldBackupStillRestores() throws {
    let json = """
    {"appVersion":"1.0","exportedAt":"2026-12-01T08:00:00Z","tasks":[{"id":"\(UUID().uuidString)","title":"old","notes":"","iconName":"checklist","colorToken":"coral","dayKey":"2026-12-01","startMinuteOfDay":480,"durationMinutes":30,"isCompleted":false,"isAllDay":false,"isBookendAnchor":false,"recurrenceRaw":"none","energyImpactRaw":"neutral","alertOffsets":[0],"alertAtEnd":true,"subtasks":[]}]}
    """
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("struct-old-\(UUID().uuidString).json")
    try Data(json.utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    // The container has to outlive its context.
    let contextContainer2 = try ModelContainerFactory.makeModelContainer(inMemory: true)
    let context = contextContainer2.mainContext
    try BackupExportService.restoreBackup(from: url, into: context)
    let restored = try #require(try context.fetch(FetchDescriptor<PlannerTask>()).first)
    #expect(restored.title == "old")
    #expect(restored.excludedDayKeys.isEmpty)
    #expect(restored.completedDayKeys.isEmpty)
}

@Test("While dragging, free time opens just far enough for the day to fill the screen")
func dragOpensToFitTheScreen() {
    func block(_ start: Int, _ duration: Int) -> TimelineRenderBlock {
        TimelineLayoutEngine.dayBlocks(
            from: [PlannerTask(title: "t\(start)", dayKey: "2026-12-16", startMinuteOfDay: start, durationMinutes: duration)],
            on: DayKeyFormatter.date(from: "2026-12-16")!
        )[0]
    }
    // A quiet day: 14 hours free between two tasks.
    let quiet = [block(420, 60), block(1320, 30)]
    let rate = TimelineLayoutEngine.dragPointsPerMinute(blocks: quiet, availableHeight: 700)
    #expect(rate >= TimelineLayoutEngine.dragGapMinPointsPerMinute)
    #expect(rate < 1)
    let open = TimelineLayoutEngine.buildSlots(blocks: quiet, expandedForDrag: true, dragPointsPerMinute: rate)
    let total = open.reduce(CGFloat(0)) { $0 + $1.height } + TimelineLayoutEngine.slotSpacing * CGFloat(open.count - 1)
    #expect(total <= 701)

    // A very tall screen never opens past one point per minute; an unknown height keeps full scale.
    #expect(TimelineLayoutEngine.dragPointsPerMinute(blocks: quiet, availableHeight: 5000) == 1)
    #expect(TimelineLayoutEngine.dragPointsPerMinute(blocks: quiet, availableHeight: 0) == 1)
    // A screen too short for the day keeps the minimum, so 5 minutes can still be aimed at.
    #expect(TimelineLayoutEngine.dragPointsPerMinute(blocks: quiet, availableHeight: 200) == TimelineLayoutEngine.dragGapMinPointsPerMinute)
}

@Test("The edge scroll starts slow, speeds up toward the edge, and rests in the middle")
func edgeScrollSpeedGrowsTowardTheEdge() {
    func speed(_ y: CGFloat) -> CGFloat {
        SpatialDragCoordinator.edgeScrollSpeed(fingerY: y, viewportMinY: 100, viewportMaxY: 900)
    }
    #expect(speed(500) == 0)
    #expect(speed(810) > 0)
    #expect(speed(810) < speed(860))
    #expect(speed(860) < speed(900))
    #expect(speed(900) == speed(950))
    #expect(speed(150) < 0)
    #expect(speed(150) == -speed(850))
}

@MainActor
@Test("A new task carried back onto the + is cancelled instead of dropped on the day")
func newTaskBackOnPlusCancels() {
    let drag = SpatialDragCoordinator()
    drag.timelineViewportFrame = CGRect(x: 0, y: 100, width: 400, height: 800)
    drag.fabTrashFrame = CGRect(x: 320, y: 800, width: 62, height: 62)
    drag.beginFABDrag(at: CGPoint(x: 350, y: 815))
    // Still on the + where it started: nothing to cancel yet.
    #expect(drag.isHoveringPlusHome == false)
    #expect(drag.currentTarget == .none)

    drag.updateDrag(to: CGPoint(x: 200, y: 500), onSwitchDay: { _ in }, onOpenInbox: {})
    if case .timeline = drag.currentTarget {} else { Issue.record("Expected a timeline drop target") }

    drag.updateDrag(to: CGPoint(x: 350, y: 830), onSwitchDay: { _ in }, onOpenInbox: {})
    #expect(drag.isHoveringPlusHome)
    #expect(drag.currentTarget == .none)
    #expect(drag.autoScrollVelocity == 0)
    let result = drag.endDrag()
    #expect(result?.1 == DragDropTarget.none)
    #expect(drag.isHoveringPlusHome == false)
}

@MainActor
@Test("A drag let go over nothing is remembered, so the day can scroll back to where it was")
func dragWithoutDropIsRemembered() {
    let drag = SpatialDragCoordinator()
    drag.timelineViewportFrame = CGRect(x: 0, y: 100, width: 400, height: 800)
    drag.fabTrashFrame = CGRect(x: 320, y: 800, width: 62, height: 62)
    drag.beginFABDrag(at: CGPoint(x: 350, y: 815))
    drag.updateDrag(to: CGPoint(x: 200, y: 500), onSwitchDay: { _ in }, onOpenInbox: {})
    _ = drag.endDrag()
    #expect(drag.lastDragEndedWithoutDrop == false)

    drag.beginFABDrag(at: CGPoint(x: 350, y: 815))
    drag.updateDrag(to: CGPoint(x: 200, y: 500), onSwitchDay: { _ in }, onOpenInbox: {})
    drag.updateDrag(to: CGPoint(x: 350, y: 830), onSwitchDay: { _ in }, onOpenInbox: {})
    _ = drag.endDrag()
    #expect(drag.lastDragEndedWithoutDrop)
}

@MainActor
@Test("A new task dragged off the + on the Inbox screen can only go to the Inbox")
func plusDragInInboxStaysInInbox() {
    let drag = SpatialDragCoordinator()
    // The timeline's frame is still remembered from when it was last on screen.
    drag.timelineViewportFrame = CGRect(x: 0, y: 100, width: 400, height: 800)
    drag.fabTrashFrame = CGRect(x: 320, y: 800, width: 62, height: 62)
    drag.beginFABDrag(at: CGPoint(x: 350, y: 815), inboxOnly: true)
    drag.updateDrag(to: CGPoint(x: 200, y: 500), onSwitchDay: { _ in }, onOpenInbox: {})
    #expect(drag.currentTarget == .inbox)
    drag.updateDrag(to: CGPoint(x: 200, y: 880), onSwitchDay: { _ in }, onOpenInbox: {})
    #expect(drag.currentTarget == .inbox)
    #expect(drag.autoScrollVelocity == 0)
    // Back on the + still cancels.
    drag.updateDrag(to: CGPoint(x: 350, y: 830), onSwitchDay: { _ in }, onOpenInbox: {})
    #expect(drag.currentTarget == .none)
}

@MainActor
@Test("A finger held just below the timeline, over the tab bar, still scrolls the day down")
func dragBelowTimelineStillScrolls() {
    let drag = SpatialDragCoordinator()
    drag.timelineViewportFrame = CGRect(x: 0, y: 100, width: 400, height: 800)
    drag.fabTrashFrame = CGRect(x: 320, y: 880, width: 62, height: 62)
    drag.beginFABDrag(at: CGPoint(x: 350, y: 900))
    drag.updateDrag(to: CGPoint(x: 150, y: 600), onSwitchDay: { _ in }, onOpenInbox: {})
    #expect(drag.autoScrollVelocity == 0)
    // 40 points under the timeline's bottom edge.
    drag.updateDrag(to: CGPoint(x: 150, y: 940), onSwitchDay: { _ in }, onOpenInbox: {})
    if case .timeline = drag.currentTarget {} else { Issue.record("Expected a timeline drop target") }
    #expect(drag.autoScrollVelocity == 1)
    #expect(drag.autoScrollSpeed > 500)
    // Far below it is no longer the timeline.
    drag.updateDrag(to: CGPoint(x: 150, y: 1100), onSwitchDay: { _ in }, onOpenInbox: {})
    #expect(drag.currentTarget == .none)
}

@Test("Wake Up and Bedtime are on every day; a repeating task moved on one day changes on that day only")
@MainActor
func dayMarkersAreOnEveryDay() throws {
    let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
    let context = container.mainContext
    let calendar = Calendar(identifier: .gregorian)
    let thursday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
    let monday = calendar.date(byAdding: .day, value: -3, to: thursday)!
    let nextMonday = calendar.date(byAdding: .day, value: 4, to: thursday)!
    let key = { DayKeyFormatter.string(from: $0, calendar: calendar) }

    // Set up on Thursday: the days before it have their markers too.
    let wakeUp = PlannerTask(
        title: "Wake Up", dayKey: key(thursday), startMinuteOfDay: 450, durationMinutes: 30,
        isBookendAnchor: true, recurrence: .daily
    )
    context.insert(wakeUp)
    #expect(wakeUp.occurs(on: monday, calendar: calendar))
    #expect(wakeUp.occurs(on: thursday, calendar: calendar))
    #expect(wakeUp.occurs(on: nextMonday, calendar: calendar))
    #expect(TimelineLayoutEngine.dayBlocks(from: [wakeUp], on: monday, calendar: calendar).count == 1)

    // A marker removed from one day stays removed from that day.
    wakeUp.deleteRecurring(.thisOccurrence, on: monday, in: context, calendar: calendar)
    #expect(!wakeUp.occurs(on: monday, calendar: calendar))

    // An ordinary repeating task still starts on its first day.
    let stretch = PlannerTask(
        title: "Stretch", dayKey: key(thursday), startMinuteOfDay: 480, durationMinutes: 15, recurrence: .daily
    )
    context.insert(stretch)
    #expect(!stretch.occurs(on: monday, calendar: calendar))


    // Moved on one day (glided on the circle, or dropped), it changes on that day only: a one-off
    // copy stands in for the day and the series keeps its time everywhere else.
    TaskQuickActions.change(stretch, on: key(nextMonday), message: "Moved", in: context) {
        $0.startMinuteOfDay = 600
    }
    #expect(stretch.startMinuteOfDay == 480)
    #expect(stretch.dayKey == key(thursday))
    #expect(!stretch.occurs(on: nextMonday, calendar: calendar))
    let moved = TimelineLayoutEngine.dayBlocks(
        from: try context.fetch(FetchDescriptor<PlannerTask>()), on: nextMonday, calendar: calendar
    ).filter { $0.title == "Stretch" }
    #expect(moved.map(\.startMinute) == [600])

    // A one-off task simply changes.
    let errand = PlannerTask(title: "Errand", dayKey: key(thursday), startMinuteOfDay: 600, durationMinutes: 30)
    context.insert(errand)
    TaskQuickActions.change(errand, on: key(thursday), message: "Moved", in: context) { $0.dayKey = key(nextMonday) }
    #expect(errand.dayKey == key(nextMonday))
}

/// The dial's layout, tried on both faces, on every made-up day and on hundreds of days dealt at
/// random: every task is drawn, each at its own time, and no two in the same place.
@MainActor
struct DayDialLayoutTests {
    private typealias Task = DayDialLayout.Task

    /// A day dealt from a seed, so that a day that fails can be dealt again.
    private struct Dealer {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func pick(_ count: Int) -> Int { Int(next() % UInt64(count)) }

        mutating func day() -> [Task] {
            let lengths = [1, 5, 10, 15, 15, 30, 30, 45, 60, 90, 120, 240, 600]
            // Some days are spread out, and some crowd round a few hours so that tasks share time.
            let crowded = pick(3) == 0
            let count = pick(crowded ? 14 : 34)
            var tasks: [Task] = []
            for index in 0..<count {
                let start = crowded ? 540 + pick(48) * 5 : pick(288) * 5
                let length = lengths[pick(lengths.count)]
                tasks.append(Task(id: "t\(index)", start: Double(start), end: Double(min(1440, start + length))))
            }
            return tasks
        }
    }

    private func overlap(_ first: Task, _ second: Task) -> Bool {
        first.start < second.end && second.start < first.end
    }

    /// Everything that must be true of a day on a face, at rest or with one task held.
    private func check(_ tasks: [Task], face: DialFace, without held: String?, _ name: String) {
        let layout = DayDialLayout(tasks: tasks, face: face)
        let scale = layout.resting()
        let pieces = layout.pieces(on: scale, without: held)
        let shown = tasks.filter { $0.id != held }
        // Where each task is drawn: its own time, or a circle's worth round its middle.
        let drawn = Dictionary(layout.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let truth = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Every task is drawn, in one piece or across noon in two.
        #expect(Set(pieces.map(\.id)) == Set(shown.map(\.id)), "\(name): a task is missing")
        #expect(Set(pieces.map(\.key)).count == pieces.count, "\(name): two pieces share a key")
        for piece in pieces {
            guard let task = drawn[piece.id], let real = truth[piece.id] else { continue }
            let turn = Double(piece.ring) * 360
            #expect(piece.from >= -0.001 && piece.to <= 360.001, "\(name): \(piece.id) is off its ring")
            #expect(piece.to > piece.from, "\(name): \(piece.id) has no length")
            #expect((0..<3).contains(piece.lane), "\(name): \(piece.id) is on no lane")
            #expect(face == .twelve || piece.ring == 0, "\(name): \(piece.id) is on a ring a 24-hour face has not got")
            if !piece.sharesLane {
                // Within the stretch it is drawn over, which holds the task's own time.
                #expect(piece.from + turn >= scale.angle(at: task.start) - 0.000_001, "\(name): \(piece.id) starts early")
                #expect(piece.to + turn <= scale.angle(at: task.end) + 0.000_001, "\(name): \(piece.id) ends late")
                #expect(task.start <= real.start + 0.001 || task.start == 0, "\(name): \(piece.id) is drawn after it starts")
                #expect(task.end >= min(real.end, 1440) - 0.001 || task.end == 1440 || task.end == 720, "\(name): \(piece.id) is drawn ending before it ends")
            }
        }

        // No two in the same place: on one ring and one lane, pieces never share a stretch, and
        // tasks drawn over the same time are on different lanes unless they stand side by side.
        for first in pieces.indices {
            for second in pieces.indices where second > first {
                let a = pieces[first]
                let b = pieces[second]
                guard a.id != b.id else { continue }
                if a.lane == b.lane, a.ring == b.ring {
                    let apart = a.to <= b.from + 0.000_001 || b.to <= a.from + 0.000_001
                    #expect(apart, "\(name): \(a.id) and \(b.id) are drawn over each other")
                }
                if let x = drawn[a.id], let y = drawn[b.id], overlap(x, y), !a.sharesLane, !b.sharesLane {
                    #expect(a.lane != b.lane, "\(name): \(a.id) and \(b.id) are drawn over the same time on one lane")
                }
            }
        }
    }

    private func checkAll(_ tasks: [Task], _ name: String) {
        for face in DialFace.allCases {
            check(tasks, face: face, without: nil, "\(name), \(face.rawValue)")
            for task in tasks.prefix(4) {
                check(tasks, face: face, without: task.id, "\(name), \(face.rawValue), holding \(task.id)")
            }
        }
    }

    @Test func everyMadeUpDayIsLaidOutTruthfully() {
        #expect(DayDialScenario.all.count >= 30)
        for scenario in DayDialScenario.all {
            checkAll(scenario.layoutTasks, scenario.name)
        }
    }

    @Test func fourHundredDaysDealtAtRandomAreLaidOutTruthfully() {
        var dealer = Dealer(state: 20_261_217)
        for day in 0..<400 {
            checkAll(dealer.day(), "day \(day)")
        }
    }

    @Test func theSameDayIsLaidOutTheSameWayWhateverOrderItComesIn() {
        var dealer = Dealer(state: 7)
        for _ in 0..<40 {
            let tasks = dealer.day()
            for face in DialFace.allCases {
                let first = DayDialLayout(tasks: tasks, face: face)
                let second = DayDialLayout(tasks: Array(tasks.reversed()), face: face)
                #expect(first.pieces(on: first.resting()) == second.pieces(on: second.resting()))
            }
        }
    }

    @Test func aFourthTaskAtTheSameTimeStandsBesideTheSecondAndAllAreDrawn() {
        let tasks = (0..<6).map { Task(id: "t\($0)", start: 600, end: 630) }
        let layout = DayDialLayout(tasks: tasks, face: .day24)
        let pieces = layout.pieces(on: layout.resting())
        #expect(pieces.count == 6)
        #expect(pieces.filter { $0.lane == DayDialLayout.line }.count == 1)
        #expect(pieces.filter { $0.lane == DayDialLayout.inner }.count == 1)
        // Four share the outer lane: side by side, in the stretch they are drawn over.
        let outer = pieces.filter { $0.lane == DayDialLayout.outer }.sorted { $0.from < $1.from }
        #expect(outer.count == 4 && outer.allSatisfy(\.sharesLane))
        for (earlier, later) in zip(outer, outer.dropFirst()) {
            #expect(abs(earlier.to - later.from) < 0.000_001)
        }
    }

    @Test func tasksFarApartAllStayOnTheLine() {
        let tasks = [Task(id: "a", start: 540, end: 600), Task(id: "b", start: 700, end: 730), Task(id: "c", start: 900, end: 905)]
        for face in DialFace.allCases {
            let layout = DayDialLayout(tasks: tasks, face: face)
            #expect(layout.pieces(on: layout.resting()).allSatisfy { $0.lane == DayDialLayout.line })
        }
    }

    @Test func ofTasksThatStartTogetherTheLongestKeepsTheLine() {
        // All three are drawn as the same circle at midnight; the hour-long one keeps the line and
        // the others go beside it, the longer of them first.
        let tasks = [Task(id: "brief", start: 0, end: 15), Task(id: "long", start: 0, end: 60), Task(id: "later", start: 10, end: 30)]
        let layout = DayDialLayout(tasks: tasks, face: .day24)
        #expect(layout.lanes["long"] == DayDialLayout.line)
        #expect(layout.lanes["later"] == DayDialLayout.outer)
        #expect(layout.lanes["brief"] == DayDialLayout.inner)
    }

    @Test func longTasksThatOnlyMeetShareTheLine() {
        let tasks = [Task(id: "a", start: 480, end: 600), Task(id: "b", start: 600, end: 720)]
        let layout = DayDialLayout(tasks: tasks, face: .day24)
        #expect(layout.lanes["a"] == 0 && layout.lanes["b"] == 0)
    }
}

@MainActor
@Test("Every task colour reads as text and under a white label, in light, dark and Increase Contrast")
func paletteMeetsContrast() {
    let light = UITraitCollection(userInterfaceStyle: .light)
    let dark = UITraitCollection(userInterfaceStyle: .dark)
    let high = UITraitCollection(accessibilityContrast: .high)
    let cases: [(UITraitCollection, CGFloat)] = [
        (light, 4.5), (dark, 4.5),
        (UITraitCollection(traitsFrom: [light, high]), 7),
        (UITraitCollection(traitsFrom: [dark, high]), 7),
    ]
    for (traits, floor) in cases {
        let canvas = UIColor(PlannerTheme.paperCanvas).resolvedColor(with: traits)
        #expect(UIColor(PlannerTheme.inkSecondary).resolvedColor(with: traits).contrastRatio(with: canvas) >= min(floor, 5))
        for palette in TaskPaletteColor.allCases {
            let color = TaskColorStyle(token: palette.rawValue).badgeColor
            let text = UIColor(color.readable()).resolvedColor(with: traits)
            let fill = UIColor(color.fillUnderWhite).resolvedColor(with: traits)
            #expect(text.contrastRatio(with: canvas) >= floor - 0.01, "\(palette) as text")
            #expect(fill.contrastRatio(with: .white) >= floor - 0.01, "\(palette) under white")
        }
    }
}

@Test("Lengths are written by the system, and dates show the year only when it is another year")
func lengthsAndDatesReadPlainly() {
    // Whatever the phone's language, the system's own words: never the app's "1h 30m".
    let expected = Duration.seconds(90 * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    #expect(DayKeyFormatter.formatDuration(minutes: 90) == expected)
    #expect(DayKeyFormatter.formatDuration(minutes: 0) == Duration.seconds(60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
    let sameYear = calendar.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 12))!
    let lastYear = calendar.date(from: DateComponents(year: 2025, month: 3, day: 4, hour: 12))!
    #expect(!DayKeyFormatter.shortDate(sameYear, now: now, calendar: calendar).contains("2026"))
    #expect(DayKeyFormatter.shortDate(lastYear, now: now, calendar: calendar).contains("2025"))
}

@Test("Line Up moves a calendar event like any task, since events are the user's to move once copied in")
@MainActor
func lineUpMovesCalendarEvents() throws {
    let container = try ModelContainer(for: PlannerTask.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = container.mainContext
    let key = "2026-12-18"
    let task = PlannerTask(title: "Write", dayKey: key, startMinuteOfDay: 540, durationMinutes: 60)
    let event = PlannerTask(title: "Team call", dayKey: key, startMinuteOfDay: 570, durationMinutes: 30,
                            externalSource: .appleCalendar, externalIdentifier: "cal-x-\(key)")
    context.insert(task)
    context.insert(event)
    TaskQuickActions.lineUp([task, event], on: key, in: context)
    #expect(task.startMinuteOfDay == 540)
    #expect(event.startMinuteOfDay == 600)
}

@Test("The guide finds a time on its sample day's circle and back, so the + lands where it was let go")
@MainActor func guideDialTimesRoundTrip() {
    let pills = [GuideSample.breakfast(.dark), GuideSample.walk(.dark), GuideSample.reading(.dark)]
    for minute in stride(from: 0.0, through: 1435.0, by: 35.0) {
        let degrees = DayDialPill.degrees(atMinute: minute, among: pills)
        #expect(degrees >= 0 && degrees <= 360)
        #expect(abs(DayDialPill.minute(atDegrees: degrees, among: pills) - minute) < 1)
    }
    // The walk's middle is where the guide shows the glide from.
    let walk = DayDialPill.degrees(of: "walk", among: pills)
    #expect(walk.from < walk.middle && walk.middle < walk.to)
    #expect(abs(DayDialPill.minute(atDegrees: walk.middle, among: pills) - 870) < 1)
}

@Test("At first launch the guide's circle is the person's own day: their Wake Up and Bedtime, and what is already on it")
@MainActor func guideDrawsTheOwnDay() {
    let event = OnboardingDayPreview.Item(id: "call", title: "Team call", symbol: "phone.fill", colorToken: "sky", start: 1430, length: 60, isEvent: true)
    let pills = GuideOwnDay(wakeMinute: 390, sleepMinute: 1380, items: [event]).pills(.light)
    #expect(pills.map(\.id) == ["wake", "bed", "call"])
    #expect(pills[0].startMinute == 390)
    #expect(pills[1].startMinute == DayWindow.windDownStartMinute(wake: 390, sleep: 1380))
    // An event running past midnight stops at the end of the circle.
    #expect(pills[2].endMinute == 1440)
    #expect(GuideDirector(ownDay: nil).keepsAddedTask == false)
}

@Test("The task sheet says its alerts in words and finds each web link in the notes once")
@MainActor func taskSheetWords() {
    #expect(TaskReadSheet.alertWords(offsets: [0], atEnd: false) == "At start")
    #expect(TaskReadSheet.alertWords(offsets: [0], atEnd: true) == "At start, At end")
    #expect(TaskReadSheet.alertWords(offsets: [], atEnd: false) == "None")
    // The form stores alerts before the start as negative minutes.
    let before = TaskReadSheet.alertWords(offsets: [0, -15, -5], atEnd: false)
    #expect(before.hasSuffix("before, At start"))
    #expect(!before.contains("-"))
    #expect(before.hasPrefix("15"))
    let links = TaskReadSheet.links(in: "See https://example.com/a and https://example.com/a again, then www.apple.com, not mailto:me@example.com")
    // A bare "www." address gets http before iOS 27.2 and https from it: either is a link.
    #expect(links.map { $0.host() } == ["example.com", "www.apple.com"])
    #expect(links.first?.absoluteString == "https://example.com/a")
}

@Test("Repeats fall on chosen weekdays, every other week and once a year, an end date stops them, and the first day always counts")
func repeatChoices() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = 2
    // Tuesday 8 December 2026.
    let tuesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 12))!
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: tuesday)! }
    let key = DayKeyFormatter.string(from: tuesday, calendar: calendar)

    // Every week on Monday and Wednesday, starting on a Tuesday: the Tuesday counts, other Tuesdays do not.
    let gym = PlannerTask(title: "Gym", dayKey: key, startMinuteOfDay: 1080, recurrence: .weekly)
    gym.recurrenceWeekdays = [2, 4]
    #expect(gym.occurs(on: day(0), calendar: calendar))
    #expect(gym.occurs(on: day(1), calendar: calendar))
    #expect(!gym.occurs(on: day(7), calendar: calendar))
    #expect(gym.occurs(on: day(6), calendar: calendar))
    #expect(gym.repeatWords(calendar: calendar).hasPrefix("Every Week on Mon, Wed"))

    // Every 2 weeks on its own weekday: this week and the week after next, not next week.
    let bins = PlannerTask(title: "Bins", dayKey: key, startMinuteOfDay: 420, recurrence: .everyTwoWeeks)
    #expect(!bins.occurs(on: day(7), calendar: calendar))
    #expect(bins.occurs(on: day(14), calendar: calendar))
    #expect(!bins.occurs(on: day(21), calendar: calendar))
    #expect(bins.occurs(on: day(28), calendar: calendar))

    // Every year on the same date.
    let birthday = PlannerTask(title: "Birthday", dayKey: key, isAllDay: true, recurrence: .yearly)
    let nextYear = calendar.date(from: DateComponents(year: 2027, month: 12, day: 8, hour: 12))!
    #expect(birthday.occurs(on: nextYear, calendar: calendar))
    #expect(!birthday.occurs(on: day(30), calendar: calendar))

    // An end date stops it after that day.
    let daily = PlannerTask(title: "Stretch", dayKey: key, startMinuteOfDay: 480, recurrence: .daily)
    daily.recurrenceEndDayKey = DayKeyFormatter.string(from: day(2), calendar: calendar)
    #expect(daily.occurs(on: day(2), calendar: calendar))
    #expect(!daily.occurs(on: day(3), calendar: calendar))
}

@Test("An all-day task alerts once a day at Wake Up, or at its own time, and not when it is done or switched off")
@MainActor
func allDayAlerts() {
    let calendar = Calendar.current
    let day = calendar.startOfDay(for: Date())
    let key = DayKeyFormatter.string(from: day)
    func at(_ minute: Int) -> Date { calendar.date(byAdding: .minute, value: minute, to: day)! }
    let wake = PlannerTask(title: "Wake Up", dayKey: key, startMinuteOfDay: 420, durationMinutes: 30, isBookendAnchor: true, recurrence: .daily)
    let plants = PlannerTask(title: "Water Plants", dayKey: key, isAllDay: true, recurrence: .daily)
    plants.allDayAlertOn = true
    let rent = PlannerTask(title: "Pay Rent", dayKey: key, isAllDay: true)
    rent.allDayAlertOn = true
    rent.allDayAlertMinute = 600
    let quiet = PlannerTask(title: "Quiet", dayKey: key, isAllDay: true)

    let alerts = NotificationScheduler.taskAlerts(for: [wake, plants, rent, quiet], now: at(360))
    let today = alerts.filter { $0.id.contains(key) }
    #expect(today.contains { $0.title == "Water Plants" && $0.when.hour == 7 && $0.when.minute == 0 })
    #expect(today.contains { $0.title == "Pay Rent" && $0.when.hour == 10 })
    #expect(!alerts.contains { $0.title == "Quiet" })
    // Seven days of plants, one rent.
    #expect(alerts.filter { $0.title == "Water Plants" }.count == 7)
    #expect(alerts.filter { $0.title == "Pay Rent" }.count == 1)

    // Done today: no alert today; past Wake Up: none today either.
    plants.toggleCompleted(on: key)
    #expect(!NotificationScheduler.taskAlerts(for: [wake, plants], now: at(360)).contains { $0.id.contains(key) })
    plants.toggleCompleted(on: key)
    #expect(!NotificationScheduler.taskAlerts(for: [wake, plants], now: at(480)).contains { $0.id.contains(key) })
}

@Test("Late tasks: one-off tasks left on earlier days, and a repeating task only when its last time was missed")
func lateTasksFromEarlierDays() {
    let calendar = Calendar(identifier: .gregorian)
    // Friday 18 December 2026, midday.
    let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
    func key(_ offset: Int) -> String {
        DayKeyFormatter.string(from: calendar.date(byAdding: .day, value: offset, to: today)!, calendar: calendar)
    }

    let report = PlannerTask(title: "Write report", dayKey: key(-1), startMinuteOfDay: 540, durationMinutes: 240)
    let done = PlannerTask(title: "Emails", dayKey: key(-2), startMinuteOfDay: 540, durationMinutes: 30, isCompleted: true)
    let todays = PlannerTask(title: "Walk", dayKey: key(0), startMinuteOfDay: 480, durationMinutes: 30)
    let inbox = PlannerTask(title: "Someday", durationMinutes: 30)
    let wake = PlannerTask(title: "Wake Up", dayKey: key(-10), startMinuteOfDay: 450, isBookendAnchor: true, recurrence: .daily)

    // Every day since a week ago, missed yesterday: shown once, for yesterday.
    let stretch = PlannerTask(title: "Stretch", dayKey: key(-7), startMinuteOfDay: 420, durationMinutes: 15, recurrence: .daily)
    // Ticked yesterday, missed the day before: its last time was done, so it is not late.
    let pills = PlannerTask(title: "Vitamins", dayKey: key(-7), startMinuteOfDay: 480, durationMinutes: 5, recurrence: .daily)
    pills.toggleCompleted(on: key(-1))
    // Yesterday was taken out of the series (moved or deleted on that day): not late either.
    let journal = PlannerTask(title: "Journal", dayKey: key(-7), startMinuteOfDay: 1260, durationMinutes: 20, recurrence: .daily)
    journal.excludedDayKeys.append(key(-1))
    // Starts today: no earlier time to miss.
    let fresh = PlannerTask(title: "Read", dayKey: key(0), startMinuteOfDay: 1200, recurrence: .daily)

    let late = LateTasks.earlier(from: [report, done, todays, inbox, wake, stretch, pills, journal, fresh], before: today, calendar: calendar)
    #expect(late.map(\.task.title) == ["Stretch", "Write report"])
    #expect(late.allSatisfy { $0.dayKey == key(-1) })
}

@Test("Free time for a late task: the first gap that fits, from a given time, and none when the day is full")
func lateTaskFreeTime() {
    let busy: [(start: Int, end: Int)] = [(1260, 1290), (1350, 1380)]
    // After 21:30 with 21:00–21:30 taken: 21:30 fits 30 minutes.
    #expect(FreeTime.firstStart(length: 30, busy: busy, notBefore: 1290, notAfter: 1440) == 1290)
    // From 18:00, the evening's first gap.
    #expect(FreeTime.firstStart(length: 60, busy: busy, notBefore: 1080, notAfter: 1440) == 1080)
    // Four hours from 21:30 do not fit before midnight.
    #expect(FreeTime.firstStart(length: 240, busy: busy, notBefore: 1290, notAfter: 1440) == nil)
}

@Test("A category given another's colour swaps with it, and every task follows; the standard colours come back")
@MainActor
func categoryColorsSwap() throws {
    CategoryStyle.reset()
    defer { CategoryStyle.reset() }
    let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
    let context = container.mainContext
    let run = PlannerTask(title: "Run", category: .health)
    let report = PlannerTask(title: "Write report", category: .productivity)
    context.insert(run)
    context.insert(report)

    CategoryStyle.setColor(.sky, for: .health)
    #expect(TaskCategory.health.palette == .sky)
    #expect(TaskCategory.productivity.palette == .sage)
    TaskCategorizing.assignMissing([run, report], in: context)
    #expect(run.colorToken == TaskPaletteColor.sky.rawValue)
    #expect(report.colorToken == TaskPaletteColor.sage.rawValue)

    // Back to its own colour: the other gets its own back too.
    CategoryStyle.setColor(.sage, for: .health)
    #expect(!CategoryStyle.isChanged)

    CategoryStyle.setSymbol("dumbbell.fill", for: .health)
    #expect(TaskCategory.health.symbol == "dumbbell.fill")
    CategoryStyle.reset()
    #expect(TaskCategory.health.symbol == TaskCategory.health.standardSymbol)
    #expect(TaskCategory.health.palette == .sage)
}

@Test("Delete Everything keeps Wake Up and Bedtime, saves a copy first, and the copy restores")
@MainActor
func deleteEverythingKeepsACopy() throws {
    let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
    let context = container.mainContext
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    context.insert(PlannerTask(title: "Wake Up", dayKey: "2026-12-19", startMinuteOfDay: 450, isBookendAnchor: true, recurrence: .daily))
    context.insert(PlannerTask(title: "Gym", dayKey: "2026-12-19", startMinuteOfDay: 1080, durationMinutes: 60))
    context.insert(PlannerTask(title: "Someday", durationMinutes: 30))
    try context.save()

    let copy = try BackupExportService.deleteEverythingSafely(in: context, snapshotDirectory: directory)
    let left = try context.fetch(FetchDescriptor<PlannerTask>())
    #expect(left.map(\.title) == ["Wake Up"])
    #expect(BackupExportService.displayName(for: copy).hasPrefix("Saved before Delete Everything"))

    try BackupExportService.restoreBackup(from: copy, into: context)
    let back = try context.fetch(FetchDescriptor<PlannerTask>()).map(\.title).sorted()
    #expect(back.contains("Gym") && back.contains("Someday"))
}

@Test("Energy in words: tiring and restful hours, the longest tiring stretch, and the limit")
func energyInWords() {
    func block(_ title: String, _ start: Int, _ minutes: Int, _ impact: EnergyImpact, anchor: Bool = false) -> TimelineRenderBlock {
        TimelineRenderBlock(
            id: UUID(), taskID: UUID(), title: title, notes: "", iconName: "circle", colorToken: "sky",
            startMinute: start, durationMinutes: minutes, isCompleted: false, isBookendAnchor: anchor,
            isExternal: false, energyImpact: impact, subtaskCount: 0, completedSubtaskCount: 0, height: 0
        )
    }
    // Light effort reads as neutral; the two heavier levels as tiring.
    #expect(EnergyImpact.drainingLow.feel == .neutral)
    #expect(EnergyImpact.drainingHigh.feel == .tiring)
    #expect(EnergyImpact.rechargingHigh.feel == .restful)

    let day = EnergyDay.make(blocks: [
        block("Wake Up", 420, 30, .rechargingHigh, anchor: true),
        block("Report", 840, 90, .drainingHigh),
        block("Review", 940, 90, .drainingMedium),   // 10 minutes after: the same stretch
        block("Walk", 1050, 30, .rechargingLow),
        block("Chores", 1100, 60, .drainingLow),
    ], limitHours: 2)
    #expect(day.tiringMinutes == 180)
    #expect(day.restfulMinutes == 30)
    #expect(day.longestTiring == EnergyDay.Stretch(start: 840, minutes: 190))
    #expect(day.plannedSentence == "3 hours tiring, ½ hour restful.")
    #expect(day.isOver)
    #expect(day.notice == "3 tiring hours, over your limit of 2")
    #expect(day.stretchSentence == "3 tiring hours in a row from \(DayKeyFormatter.formatTime(minuteOfDay: 840)).")

    let calm = EnergyDay.make(blocks: [block("Read", 1200, 45, .rechargingHigh)], limitHours: 4)
    #expect(calm.notice == nil)
    #expect(calm.plannedSentence == "Nothing tiring, 1 hour restful.")
    #expect(EnergyDay.hours(150) == "2½ hours")

    // A guess from the words, never from a type that covers both.
    #expect(EnergyFeel.suggested(forTitle: "Gym") == .tiring)
    #expect(EnergyFeel.suggested(forTitle: "Yoga class") == .restful)
    #expect(EnergyFeel.suggested(forTitle: "Lunch walk") == .restful)
    #expect(EnergyFeel.suggested(forTitle: "Buy milk") == nil)
}

/// The two faces there is a choice of in Settings: a true clock of 24 hours, and a 12-hour clock
/// face with the afternoon and evening on an inner ring.
struct DialFaceTests {
    private typealias Task = DayDialLayout.Task

    @Test func dayClockIsTrue() {
        let scale = DayDialScale.clock(.day24)
        #expect(scale.angle(at: 0) == 0)
        #expect(scale.angle(at: 360) == 90)
        #expect(scale.angle(at: 720) == 180)
        #expect(scale.minute(at: 270) == 1080)
    }

    @Test func shortTaskIsACircleOnItsOwnTime() {
        let layout = DayDialLayout(tasks: [Task(id: "call", start: 600, end: 615)], face: .day24)
        let piece = try! #require(layout.pieces(on: layout.resting()).first)
        // 16 degrees, round the middle of the call at 10:07:30.
        #expect(abs((piece.to - piece.from) - 16) < 0.001)
        #expect(abs((piece.from + piece.to) / 2 - 607.5 / 4) < 0.001)
    }

    @Test func circlesThatWouldTouchTakeTheNextLane() {
        let tasks = [Task(id: "design", start: 540, end: 630), Task(id: "review", start: 630, end: 660)]
        // They only meet, but the review's circle reaches back over the design, so it goes beside it.
        #expect(DayDialLayout(tasks: tasks, face: .day24).lanes["review"] == DayDialLayout.outer)
        // Two hours apart, both stay on the line.
        let apart = [Task(id: "a", start: 540, end: 555), Task(id: "b", start: 660, end: 675)]
        #expect(DayDialLayout(tasks: apart, face: .day24).lanes.values.allSatisfy { $0 == DayDialLayout.line })
    }

    @Test func twelveHourFaceHasTheAfternoonInside() {
        let layout = DayDialLayout(tasks: [Task(id: "gym", start: 1080, end: 1140)], face: .twelve)
        let piece = try! #require(layout.pieces(on: layout.resting()).first)
        // 18:00 to 19:00 is 6 to 7 on the inner ring.
        #expect(piece.ring == 1)
        #expect(abs(piece.from - 180) < 0.001 && abs(piece.to - 210) < 0.001)
    }

    @Test func taskAcrossNoonIsInTwoParts() {
        let layout = DayDialLayout(tasks: [Task(id: "lunch", start: 690, end: 750)], face: .twelve)
        let pieces = layout.pieces(on: layout.resting())
        #expect(pieces.count == 2)
        #expect(pieces[0].ring == 0 && abs(pieces[0].from - 345) < 0.001 && pieces[0].to == 360)
        #expect(pieces[1].ring == 1 && pieces[1].from == 0 && abs(pieces[1].to - 15) < 0.001)
        #expect(pieces[0].key != pieces[1].key)
    }

    @Test func shortTaskBeforeNoonStaysOnItsRing() {
        let layout = DayDialLayout(tasks: [Task(id: "tea", start: 710, end: 715)], face: .twelve)
        let pieces = layout.pieces(on: layout.resting())
        #expect(pieces.count == 1)
        #expect(pieces[0].ring == 0 && pieces[0].to == 360)
    }

    @Test func fingerNearTheMiddleIsOnTheInnerRing() {
        let scale = DayDialScale.clock(.twelve)
        // At 3 o'clock: 3:00 on the outer ring, 15:00 on the inner one.
        #expect(scale.minute(atDegrees: 90, distanceShare: 0.8) == 180)
        #expect(scale.minute(atDegrees: 90, distanceShare: 0.55) == 900)
        // A one-ring dial has no inner ring.
        #expect(DayDialScale.clock(.day24).minute(atDegrees: 90, distanceShare: 0.55) == 360)
    }
}

@Test("Decimals, ranges and words that only look like times are read right or left in the name")
func typedTitlesAreReadRightOrLeftAlone() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    // Thursday 24 December 2026, 15:00.
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15))!
    func read(_ text: String) -> ParsedTaskDetails? {
        TaskTitleParser.parse(text, readsPlace: true, now: now, calendar: calendar)
    }

    let walk = read("Walk 1.5h")
    #expect(walk?.cleanedTitle == "Walk" && walk?.durationMinutes == 90)

    let ranges: [(String, Int, Int)] = [
        ("Gym 6-7pm", 18 * 60, 60),
        ("Gym 6pm to 7pm", 18 * 60, 60),
        ("Gym 18:00-19:30", 18 * 60, 90),
        ("Gym from 11 to 1pm", 11 * 60, 120),
        ("Gym 10pm-1am", 22 * 60, 180)
    ]
    for (text, start, length) in ranges {
        let parsed = read(text)
        #expect(parsed?.cleanedTitle == "Gym" && parsed?.startMinute == start && parsed?.durationMinutes == length, "\(text)")
    }

    for text in ["Read pages 6-7", "Dentist next Friday", "Gym every Monday", "Report by Friday", "Plan Friday party",
                 "Sunday roast", "Buy Today newspaper", "Water every 2 hours", "Call in 30 min", "100m sprint",
                 "50m swim", "Review 9:16 crop", "Email bob@acme.com", "Look at Figma file", "Run 2.5-3.5 km"] {
        #expect(read(text) == nil, "\(text)")
    }
    let monday = read("Gym every Monday at 6pm")
    #expect(monday?.cleanedTitle == "Gym every Monday" && monday?.dayOffset == nil && monday?.startMinute == 18 * 60)
    #expect(read("Friday call Sam")?.dayOffset == 1)
    #expect(read("Gym this Friday")?.cleanedTitle == "Gym")
}

@Test("Words kept in the name stay kept while the rest of it changes")
func keptWordsStayKept() {
    let kept = TaskTitleParser.parse("Haircut 7am")?.matchedText ?? [:]
    #expect(TaskTitleParser.parse("Haircut 7am", keeping: kept) == nil)
    #expect(TaskTitleParser.parse("Haircut 7am Sam", keeping: kept) == nil)
    let later = TaskTitleParser.parse("Haircut 7am tomorrow", keeping: kept)
    #expect(later?.cleanedTitle == "Haircut 7am" && later?.dayOffset == 1 && later?.startMinute == nil)
    #expect(TaskTitleParser.parse("Haircut 8am", keeping: kept)?.startMinute == 8 * 60)
}

@MainActor
@Test("A task typed in the Inbox takes its length and alerts from Settings, and keeps its place")
func inboxTasksFollowSettings() {
    let preferences = AppPreferences.shared
    let task = InboxActions.newTask(titled: "Gym", reading: InboxActions.reading(of: "Gym at Pure Gym"))
    #expect(task.durationMinutes == preferences.defaultTaskMinutes)
    #expect(task.alertOffsets == preferences.defaultAlertOffsets.sorted())
    #expect(task.alertAtEnd == preferences.defaultAlertAtEnd)
    #expect(task.location == "Pure Gym")
}

@MainActor
@Test("A weekly repeat moves with the task's day, unless its days were picked by hand")
func weeklyRepeatMovesWithTheDay() {
    let calendar = Calendar.current
    let thursday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24))!
    let saturday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26))!
    #expect(TaskEditorSheet.weekdays([5], movedFrom: thursday, to: saturday) == [7])
    #expect(TaskEditorSheet.weekdays([2, 5], movedFrom: thursday, to: saturday) == [2, 5])
    #expect(TaskEditorSheet.weekdays([], movedFrom: thursday, to: saturday) == [])
}

@MainActor
@Test("Pasting a day copies places, starts everything undone and has one Undo")
func pastingADayCanBeUndone() throws {
    let schema = Schema([PlannerTask.self, TaskSubtask.self])
    let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    let context = container.mainContext
    let gym = PlannerTask(title: "Gym", dayKey: "2026-12-24", startMinuteOfDay: 600, isCompleted: true)
    gym.location = "Pure Gym"
    let plants = PlannerTask(title: "Water plants", dayKey: "2026-12-24", isAllDay: true)
    plants.allDayAlertOn = true
    context.insert(gym)
    context.insert(plants)

    TaskQuickActions.paste([gym, plants], from: "2026-12-24", onto: "2026-12-26", in: context)
    let pasted = try context.fetch(FetchDescriptor<PlannerTask>()).filter { $0.dayKey == "2026-12-26" }
    #expect(pasted.count == 2)
    #expect(pasted.first { $0.title == "Gym" }?.location == "Pure Gym")
    #expect(pasted.allSatisfy { !$0.isCompleted })
    #expect(pasted.first { $0.title == "Water plants" }?.allDayAlertOn == true)

    UndoCenter.shared.undo(in: context)
    #expect(try context.fetch(FetchDescriptor<PlannerTask>()).count == 2)
}

@MainActor
@Test("A list pasted as the name is told apart from Return")
func pastedListIsNotReturn() {
    #expect(TaskEditorSheet.pastedLines(from: "", to: "Milk\nEggs\nBread") == ["Milk", "Eggs", "Bread"])
    // Over a longer name, too.
    #expect(TaskEditorSheet.pastedLines(from: "Haircut 0:30 Sam", to: "Milk\nEggs\nBread")?.count == 3)
    #expect(TaskEditorSheet.pastedLines(from: "Gym", to: "Gym\n") == nil)
    #expect(TaskEditorSheet.pastedLines(from: "Buy milk", to: "Buy\n milk") == nil)
}

@Suite("Inbox groups by age")
struct InboxAgeTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    @Test("Added today, this week (1 to 6 days ago) or earlier, by calendar day, not by 24 hours")
    func ages() {
        let now = date(24, 9)
        #expect(InboxView.Age.of(date(24, 0), now: now, calendar: calendar) == .today)
        // Late last night is yesterday, though fewer than 24 hours ago.
        #expect(InboxView.Age.of(date(23, 23), now: now, calendar: calendar) == .week)
        #expect(InboxView.Age.of(date(18, 8), now: now, calendar: calendar) == .week)
        #expect(InboxView.Age.of(date(17, 20), now: now, calendar: calendar) == .earlier)
        #expect(InboxView.Age.of(date(1, 12), now: now, calendar: calendar) == .earlier)
    }
}

@Suite("Undo puts back everything")
@MainActor
struct UndoKeepsEverythingTests {
    @Test("Undoing a delete keeps the chosen repeat days, the all-day alert and the calendar match")
    func deleteAndUndo() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        let task = PlannerTask(title: "Bins out", dayKey: "2026-12-21", isAllDay: true, recurrence: .weekly)
        task.recurrenceWeekdays = [2, 4, 6]
        task.allDayAlertOn = true
        task.allDayAlertMinute = 1170
        task.externalFingerprint = "as Calendar had it"
        context.insert(task)
        try context.save()

        let center = UndoCenter()
        center.record("Deleted", before: [task])
        context.delete(task)
        try context.save()
        #expect(try context.fetch(FetchDescriptor<PlannerTask>()).isEmpty)

        center.undo(in: context)
        let back = try #require(try context.fetch(FetchDescriptor<PlannerTask>()).first)
        #expect(back.recurrenceWeekdays == [2, 4, 6])
        #expect(back.allDayAlertOn)
        #expect(back.allDayAlertMinute == 1170)
        #expect(back.externalFingerprint == "as Calendar had it")
    }

    @Test("Undoing a move that already reached Calendar still counts as a change to write back")
    func undoneMoveReachesCalendar() throws {
        let container = try ModelContainerFactory.makeModelContainer(inMemory: true)
        let context = container.mainContext
        let copy = PlannerTask(title: "Dentist", dayKey: "2026-12-21", startMinuteOfDay: 600, externalSource: .appleCalendar, externalIdentifier: "cal-abc")
        copy.externalFingerprint = CalendarSync.fingerprint(of: copy)
        context.insert(copy)
        try context.save()

        let center = UndoCenter()
        center.record("Moved to 14:00", before: [copy])
        copy.startMinuteOfDay = 840
        // Written to Calendar while the Undo bar is still up.
        copy.externalFingerprint = CalendarSync.fingerprint(of: copy)
        center.undo(in: context)

        #expect(copy.startMinuteOfDay == 600)
        #expect(CalendarSync.changedHere([copy], keptApart: []).map(\.id) == [copy.id])
    }

    /// Fails when a field is added to the task but not to what Undo stores.
    @Test("Undo stores every field a task and a subtask have")
    func everyFieldIsStored() throws {
        let schema = Schema([PlannerTask.self, TaskSubtask.self])
        let task = PlannerTask(title: "Pack")
        task.subtasks = [TaskSubtask(title: "Socks")]
        let snapshot = PlannerTaskSnapshot(task)

        let taskFields = try #require(schema.entitiesByName["PlannerTask"]).attributes.map(\.name)
        let storedTask = Set(Mirror(reflecting: snapshot).children.compactMap(\.label))
        #expect(!taskFields.isEmpty)
        #expect(taskFields.filter { !storedTask.contains($0) } == [])

        let subtaskFields = try #require(schema.entitiesByName["TaskSubtask"]).attributes.map(\.name)
        let storedSubtask = Set(Mirror(reflecting: try #require(snapshot.subtasks.first)).children.compactMap(\.label))
        #expect(!subtaskFields.isEmpty)
        #expect(subtaskFields.filter { !storedSubtask.contains($0) } == [])
    }
}
