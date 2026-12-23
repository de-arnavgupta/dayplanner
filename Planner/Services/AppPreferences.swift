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

    /// The app's own text: rounded. The choice left Settings (MED-12.3); the phone's own text
    /// settings (Bold Text, Larger Text) are the way to change it.
    let fontStyle: AppFontStyle = .rounded

    /// How the day is laid round the dial: 24 hours on one circle, or a 12-hour clock face with
    /// morning on the outer ring and afternoon and evening on the inner one. The widget reads it
    /// from the shared store too.
    var dialFace: DialFace {
        didSet { defaults.set(dialFace.rawValue, forKey: DialFace.storageKey) }
    }

    /// The app colour: buttons, today, the + and selection. Tasks take their category's colour.
    var defaultColorToken: String {
        didSet { defaults.set(defaultColorToken, forKey: "defaultColorToken") }
    }


    /// The colour a new task with this title starts with.
    /// An empty title keeps the app colour, so a new editor doesn't open grey.
    func colorToken(forNewTaskTitled title: String) -> String {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return defaultColorToken
        }
        return TaskCategory.guess(title: title).colorToken
    }

    /// The energy level a new task starts with: neutral. A guess from the title is only offered,
    /// never set without a tap (MED-10.2); see `suggestedFeel(forTitle:)`.
    func energyImpact(forNewTaskTitled title: String) -> EnergyImpact {
        .neutral
    }

    /// What a title suggests a task feels like, when it suggests anything, while Energy is on.
    func suggestedFeel(forTitle title: String) -> EnergyFeel? {
        guard energyMonitorEnabled else { return nil }
        return EnergyFeel.suggested(forTitle: title)
    }

    /// The day says so when its tiring hours go past this.
    var tiringHoursLimit: Int {
        didSet { defaults.set(tiringHoursLimit, forKey: "tiringHoursLimit") }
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

    /// How long a task added in the app or by Siri lasts, unless it says otherwise.
    var defaultTaskMinutes: Int {
        didSet { defaults.set(defaultTaskMinutes, forKey: "defaultTaskMinutes") }
    }

    /// When a new task alerts: minutes from its start (0 is at the start, -15 is 15 before).
    var defaultAlertOffsets: [Int] {
        didSet { defaults.set(defaultAlertOffsets, forKey: "defaultAlertOffsets") }
    }

    /// Whether a new task also alerts at its end.
    var defaultAlertAtEnd: Bool {
        didSet { defaults.set(defaultAlertAtEnd, forKey: "defaultAlertAtEnd") }
    }

    var wakeMinuteOfDay: Int {
        didSet { defaults.set(wakeMinuteOfDay, forKey: "wakeMinuteOfDay") }
    }

    var sleepMinuteOfDay: Int {
        didSet { defaults.set(sleepMinuteOfDay, forKey: "sleepMinuteOfDay") }
    }

    private init() {
        self.hasCompletedOnboarding = defaults.bool(forKey: "hasCompletedOnboarding")
        self.defaultColorToken = defaults.string(forKey: "defaultColorToken") ?? TaskPaletteColor.appDefault.rawValue
        self.dialFace = DialFace(rawValue: defaults.string(forKey: DialFace.storageKey) ?? "")
            .flatMap { DialFace.choices.contains($0) ? $0 : nil } ?? .day24
        // Off until switched on (MED-10.1).
        self.energyMonitorEnabled = defaults.object(forKey: "energyMonitorEnabled") as? Bool ?? false
        let storedTiring = defaults.integer(forKey: "tiringHoursLimit")
        self.tiringHoursLimit = storedTiring > 0 ? storedTiring : 4

        let storedLimit = defaults.integer(forKey: "dailyEnergyLimit")
        self.dailyEnergyLimit = storedLimit > 0 ? storedLimit : 100

        self.morningPlanningEnabled = defaults.object(forKey: "morningPlanningEnabled") as? Bool ?? true
        self.overdueNudgeEnabled = defaults.object(forKey: "overdueNudgeEnabled") as? Bool ?? true
        self.importCalendarsEnabled = defaults.bool(forKey: "importCalendarsEnabled")
        self.importRemindersEnabled = defaults.bool(forKey: "importRemindersEnabled")

        let storedPresets = defaults.array(forKey: "durationPresets") as? [Int]
        self.durationPresets = (storedPresets?.isEmpty == false) ? storedPresets! : [15, 30, 45, 60, 90, 120]

        let storedRetention = defaults.integer(forKey: "backupRetentionCount")
        self.backupRetentionCount = storedRetention > 0 ? storedRetention : 7

        let storedLength = defaults.integer(forKey: "defaultTaskMinutes")
        self.defaultTaskMinutes = storedLength > 0 ? storedLength : 15
        self.defaultAlertOffsets = defaults.array(forKey: "defaultAlertOffsets") as? [Int] ?? [0]
        self.defaultAlertAtEnd = defaults.bool(forKey: "defaultAlertAtEnd")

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
