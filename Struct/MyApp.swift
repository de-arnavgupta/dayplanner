import SwiftData
import SwiftUI
import TipKit

@main
struct MyApp: App {
    private let sharedModelContainer: ModelContainer
    private let isDemoTimeline: Bool

    @State private var preferences = AppPreferences.shared

    init() {
        #if DEBUG
        let demo = ProcessInfo.processInfo.arguments.contains("-demoTimeline")
        #else
        let demo = false
        #endif
        self.isDemoTimeline = demo

        do {
            let container = try ModelContainerFactory.makeModelContainer(inMemory: demo)
            #if DEBUG
            if demo {
                Self.seedDemoData(into: container.mainContext)
            }
            #endif
            self.sharedModelContainer = container
        } catch {
            fatalError("Failed to initialize ModelContainer: \(error)")
        }

        try? Tips.configure([
            .displayFrequency(.immediate),
            .datastoreLocation(.applicationDefault)
        ])
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if isDemoTimeline || preferences.hasCompletedOnboarding {
                    RootShellView()
                        .transition(.opacity)
                } else {
                    OnboardingView()
                        .transition(.opacity)
                }
            }
            .animation(StructMotion.gentle, value: preferences.hasCompletedOnboarding)
        }
        .modelContainer(sharedModelContainer)
    }

    #if DEBUG
    private static func seedDemoData(into context: ModelContext) {
        let todayKey = DayKeyFormatter.string(from: Date())
        let rise = PlannerTask(
            title: "Rise & Shine",
            iconName: "sun.max.fill",
            colorToken: TaskPaletteColor.butter.rawValue,
            dayKey: todayKey,
            startMinuteOfDay: 450,
            durationMinutes: 30,
            isCompleted: true,
            isBookendAnchor: true,
            recurrence: .daily,
            energyImpact: .rechargingLow
        )
        rise.completedDayKeys = [todayKey]

        let deepWork = PlannerTask(
            title: "Design Struct Timeline",
            notes: "Polish spring curves & rounded cards",
            iconName: "laptopcomputer",
            colorToken: TaskPaletteColor.coral.rawValue,
            dayKey: todayKey,
            startMinuteOfDay: 540,
            durationMinutes: 90,
            energyImpact: .drainingHigh
        )
        deepWork.subtasks.append(TaskSubtask(title: "Warm ivory & espresso tokens", isCompleted: true, sortOrder: 0))
        deepWork.subtasks.append(TaskSubtask(title: "Draggable + FAB with trash morph", isCompleted: false, sortOrder: 1))

        let walk = PlannerTask(
            title: "Afternoon Walk & Coffee",
            iconName: "figure.walk",
            colorToken: TaskPaletteColor.sage.rawValue,
            dayKey: todayKey,
            startMinuteOfDay: 720,
            durationMinutes: 45,
            energyImpact: .rechargingHigh
        )

        let allDay = PlannerTask(
            title: "Water Plants",
            iconName: "leaf.fill",
            colorToken: TaskPaletteColor.sage.rawValue,
            dayKey: todayKey,
            isAllDay: true
        )

        let windDown = PlannerTask(
            title: "Wind Down",
            iconName: "moon.stars.fill",
            colorToken: TaskPaletteColor.lavender.rawValue,
            dayKey: todayKey,
            startMinuteOfDay: 1350,
            durationMinutes: 30,
            isBookendAnchor: true,
            recurrence: .daily,
            energyImpact: .rechargingHigh
        )

        let inboxIdea = PlannerTask(
            title: "Call the dentist",
            iconName: "phone.fill",
            colorToken: TaskPaletteColor.sky.rawValue,
            dayKey: nil,
            startMinuteOfDay: nil,
            durationMinutes: 30
        )

        // Back-to-back pairs (one before now, one later) for the spine joins between tasks.
        let review = PlannerTask(
            title: "Review & Notes",
            iconName: "note.text",
            colorToken: TaskPaletteColor.butter.rawValue,
            dayKey: todayKey,
            startMinuteOfDay: 630,
            durationMinutes: 30
        )
        let dinner = PlannerTask(
            title: "Dinner",
            iconName: "fork.knife",
            colorToken: TaskPaletteColor.peach.rawValue,
            dayKey: todayKey,
            startMinuteOfDay: 1170,
            durationMinutes: 30
        )
        let reading = PlannerTask(
            title: "Reading",
            iconName: "book.fill",
            colorToken: TaskPaletteColor.sky.rawValue,
            dayKey: todayKey,
            startMinuteOfDay: 1200,
            durationMinutes: 60
        )
        let inboxGroceries = PlannerTask(
            title: "Buy groceries",
            iconName: "cart.fill",
            colorToken: TaskPaletteColor.sage.rawValue,
            dayKey: nil,
            startMinuteOfDay: nil,
            durationMinutes: 45
        )

        for t in [allDay, rise, deepWork, review, walk, dinner, reading, windDown, inboxIdea, inboxGroceries] {
            context.insert(t)
        }
        try? context.save()
    }
    #endif
}
