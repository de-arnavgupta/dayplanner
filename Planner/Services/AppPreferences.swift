import Foundation
import Observation

@MainActor
@Observable
final class AppPreferences {
    static let shared = AppPreferences()

    /// Debug launch flag: run as a first launch with settings that are thrown away.
    static let onboardingRehearsalFlag = "-demoOnboarding"

    private let defaults: UserDefaults = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(AppPreferences.onboardingRehearsalFlag) {
            let name = "onboarding-rehearsal"
            UserDefaults.standard.removePersistentDomain(forName: name)
            if let scratch = UserDefaults(suiteName: name) { return scratch }
        }
        #endif
        return SharedContainer.sharedDefaults
    }()

    var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding") }
    }

    var densityMode: TimelineDensityMode {
        didSet { defaults.set(densityMode.rawValue, forKey: "densityMode") }
    }

    var fontStyle: AppFontStyle {
        didSet { defaults.set(fontStyle.rawValue, forKey: "fontStyle") }
    }

    /// The app colour: buttons, today, the + and selection. New tasks use it only when
    /// `taskColorsByType` is off.
    var defaultColorToken: String {
        didSet { defaults.set(defaultColorToken, forKey: "defaultColorToken") }
    }

    /// New tasks take their type's colour ("gym" sage, "call mom" peach) instead of the app colour.
    var taskColorsByType: Bool {
        didSet { defaults.set(taskColorsByType, forKey: "taskColorsByType") }
    }

    /// The colour a new task with this title starts with.
    /// An empty title keeps the app colour, so a new editor doesn't open grey.
    func colorToken(forNewTaskTitled title: String) -> String {
        guard taskColorsByType, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return defaultColorToken
        }
        return IconSuggestionEngine.suggestColorToken(for: title)
    }

    /// The energy level a new task with this title starts with: its type's, while energy is on.
    func energyImpact(forNewTaskTitled title: String) -> EnergyImpact {
        energyMonitorEnabled ? IconSuggestionEngine.suggestEnergyImpact(for: title) : .neutral
    }

    /// Set once the timeline has offered to recolour older tasks by type, whatever the answer.
    var hasOfferedRecolor: Bool {
        didSet { defaults.set(hasOfferedRecolor, forKey: "hasOfferedRecolor") }
    }

    var energyMonitorEnabled: Bool {
        didSet { defaults.set(energyMonitorEnabled, forKey: "energyMonitorEnabled") }
    }

    var dailyEnergyLimit: Int {
        didSet {
            let clamped = max(20, dailyEnergyLimit)
            if clamped != dailyEnergyLimit {
                dailyEnergyLimit = clamped
                return
            }
            defaults.set(clamped, forKey: "dailyEnergyLimit")
        }
    }

    var morningPlanningEnabled: Bool {
        didSet { defaults.set(morningPlanningEnabled, forKey: "morningPlanningEnabled") }
    }

    var overdueNudgeEnabled: Bool {
        didSet { defaults.set(overdueNudgeEnabled, forKey: "overdueNudgeEnabled") }
    }

    var importCalendarsEnabled: Bool {
        didSet { defaults.set(importCalendarsEnabled, forKey: "importCalendarsEnabled") }
    }

    var importRemindersEnabled: Bool {
        didSet { defaults.set(importRemindersEnabled, forKey: "importRemindersEnabled") }
    }

    var durationPresets: [Int] {
        didSet { defaults.set(durationPresets, forKey: "durationPresets") }
    }

    var savedCustomHexColors: [String] {
        didSet {
            let capped = Array(savedCustomHexColors.prefix(12))
            if capped != savedCustomHexColors {
                savedCustomHexColors = capped
                return
            }
            defaults.set(capped, forKey: "savedCustomHexColors")
        }
    }

    var backupRetentionCount: Int {
        didSet {
            let clamped = max(1, min(30, backupRetentionCount))
            if clamped != backupRetentionCount {
                backupRetentionCount = clamped
                return
            }
            defaults.set(clamped, forKey: "backupRetentionCount")
        }
    }

    var wakeMinuteOfDay: Int {
        didSet { defaults.set(wakeMinuteOfDay, forKey: "wakeMinuteOfDay") }
    }

    var sleepMinuteOfDay: Int {
        didSet { defaults.set(sleepMinuteOfDay, forKey: "sleepMinuteOfDay") }
    }

    private init() {
        self.hasCompletedOnboarding = defaults.bool(forKey: "hasCompletedOnboarding")
        self.densityMode = TimelineDensityMode(rawValue: defaults.string(forKey: "densityMode") ?? "") ?? .full
        self.fontStyle = AppFontStyle(rawValue: defaults.string(forKey: "fontStyle") ?? "") ?? .rounded
        self.defaultColorToken = defaults.string(forKey: "defaultColorToken") ?? TaskPaletteColor.appDefault.rawValue
        self.taskColorsByType = defaults.object(forKey: "taskColorsByType") as? Bool ?? true
        self.hasOfferedRecolor = defaults.bool(forKey: "hasOfferedRecolor")
        self.energyMonitorEnabled = defaults.object(forKey: "energyMonitorEnabled") as? Bool ?? true

        let storedLimit = defaults.integer(forKey: "dailyEnergyLimit")
        self.dailyEnergyLimit = storedLimit > 0 ? storedLimit : 100

        self.morningPlanningEnabled = defaults.object(forKey: "morningPlanningEnabled") as? Bool ?? true
        self.overdueNudgeEnabled = defaults.object(forKey: "overdueNudgeEnabled") as? Bool ?? true
        self.importCalendarsEnabled = defaults.bool(forKey: "importCalendarsEnabled")
        self.importRemindersEnabled = defaults.bool(forKey: "importRemindersEnabled")

        let storedPresets = defaults.array(forKey: "durationPresets") as? [Int]
        self.durationPresets = (storedPresets?.isEmpty == false) ? storedPresets! : [15, 30, 45, 60, 90, 120]

        self.savedCustomHexColors = defaults.stringArray(forKey: "savedCustomHexColors") ?? []

        let storedRetention = defaults.integer(forKey: "backupRetentionCount")
        self.backupRetentionCount = storedRetention > 0 ? storedRetention : 7

        self.wakeMinuteOfDay = defaults.object(forKey: "wakeMinuteOfDay") as? Int ?? 450
        self.sleepMinuteOfDay = defaults.object(forKey: "sleepMinuteOfDay") as? Int ?? 1380
    }
}

/// Wake-up and bedtime as minutes of the day. A bedtime at or before wake-up is after midnight
/// (wake 7:00, bed 0:30), not a day two hours long.
nonisolated enum DayWindow {
    static let minimumAwakeMinutes = 120

    /// Bedtime counted from the start of the wake-up day: past 1440 when it's after midnight.
    static func sleepMinuteAfterWake(wake: Int, sleep: Int) -> Int {
        sleep <= wake ? sleep + 1440 : sleep
    }

    /// The bedtime to store: as chosen, but at least two hours after wake-up, counting past midnight.
    static func normalizedSleepMinute(wake: Int, sleep: Int) -> Int {
        max(wake + minimumAwakeMinutes, sleepMinuteAfterWake(wake: wake, sleep: sleep)) % 1440
    }

    /// Where the Bedtime block starts: at bedtime, kept inside the day, so a bedtime after
    /// midnight gives the day's last half hour rather than 0:30 at the start of the day.
    static func windDownStartMinute(wake: Int, sleep: Int, durationMinutes: Int = 30) -> Int {
        min(sleepMinuteAfterWake(wake: wake, sleep: sleep), 1440 - durationMinutes)
    }
}
