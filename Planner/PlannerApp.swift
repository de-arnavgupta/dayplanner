import AppIntents
import SwiftData
import SwiftUI
import UserNotifications
import TipKit

@main
struct PlannerApp: App {
    private let sharedModelContainer: ModelContainer
    private let isDemoTimeline: Bool

    @State private var preferences = AppPreferences.shared

    init() {
        #if DEBUG
        // -demoBusyDay: the same in-memory demo with a full day of tasks, for testing drags and scrolling.
        // -demoOverlaps: the busy day plus tasks that share time, for checking how overlaps are drawn.
        // -demoQuietDay: the in-memory demo with only two tasks in the day.
        // -demoStacked: a long task with four short ones inside it, two at the same minute.
        // -demoDialGallery: every made-up day the dial is tested on, each on a small dial.
        // -demoNow: any sample day, plus two tasks under way at this moment, sharing their time.
        // -demoCalendar: any sample day, plus made-up calendar events, one under way now.
        // -demoBusyInbox: the demo with a long Inbox (open and done, some with steps), for scrolling it.
        // -demoEmptyInbox: the demo with nothing in the Inbox.
        // -demoGuide: the guided tour of the moves on its own, as a first launch shows it after setup.
        // -demoOnboarding: a first launch, every time. Nothing is kept: the tasks are in memory and
        // the settings go to a scratch store (see AppPreferences), so the real ones are untouched.
        let arguments = ProcessInfo.processInfo.arguments
        let demo = ["-demoTimeline", "-demoBusyDay", "-demoOverlaps", "-demoQuietDay", "-demoStacked", "-demoDialGallery", "-demoNow", "-demoCalendar", "-demoGuide", "-demoBusyInbox", "-demoEmptyInbox"]
            .contains { arguments.contains($0) }
        let rehearsal = arguments.contains(AppPreferences.onboardingRehearsalFlag)
        #else
        let demo = false
        let rehearsal = false
        #endif
        self.isDemoTimeline = demo
        // Made-up tasks never reach the real Calendar.
        EventKitImporter.writesToCalendar = !(demo || rehearsal)
        EventKitImporter.readsCalendar = !rehearsal

        do {
            let container = try ModelContainerFactory.makeModelContainer(inMemory: demo || rehearsal)
            #if DEBUG
            if demo {
                Self.seedDemoData(into: container.mainContext)
            }
            #endif
            self.sharedModelContainer = container
            // Alerts' buttons (Done, In 10 Minutes, Start Focus) act on the saved tasks, even with
            // the app in the background. Set before launch finishes, so a tap that opened the app
            // is answered.
            // Siri and Shortcuts work on the same saved tasks, with the app closed.
            AppDependencyManager.shared.add(dependency: container)
            TaskAlertActions.register()
            TaskAlertResponder.shared.container = container
            UNUserNotificationCenter.current().delegate = TaskAlertResponder.shared
            // The Live Activity's Pause and Done act on the session and the saved tasks.
            FocusActivityBridge.handler = { command in
                FocusSessionStore.shared.perform(command, in: container.mainContext)
            }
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
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-demoDialGallery") {
                    DayDialGallery()
                } else if ProcessInfo.processInfo.arguments.contains("-demoGuide") {
                    // -guidePage N opens the tour on its Nth page (0 is the first), to check one page.
                    GuideTour(startingAt: GuidePage(rawValue: UserDefaults.standard.integer(forKey: "guidePage")) ?? .hello) {}
                } else {
                    shell
                }
                #else
                shell
                #endif
            }
            .animation(PlannerMotion.gentle, value: preferences.hasCompletedOnboarding)
        }
        .modelContainer(sharedModelContainer)
    }

    @ViewBuilder
    private var shell: some View {
        if isDemoTimeline || preferences.hasCompletedOnboarding {
            RootShellView()
                .transition(.opacity)
        } else {
            OnboardingView()
                .transition(.opacity)
        }
    }

    #if DEBUG
    private static func seedDemoData(into context: ModelContext) {
        let todayKey = DayKeyFormatter.string(from: Date())
        let rise = PlannerTask(
            title: "Wake Up",
            iconName: "sun.max.fill",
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
            title: "Design the Timeline",
            notes: "Polish spring curves & rounded cards. Motion guide: https://developer.apple.com/design/human-interface-guidelines/motion",
            iconName: "laptopcomputer",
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
            dayKey: todayKey,
            startMinuteOfDay: 720,
            durationMinutes: 45,
            energyImpact: .rechargingHigh
        )

        let allDay = PlannerTask(
            title: "Water Plants",
            iconName: "leaf.fill",
            dayKey: todayKey,
            isAllDay: true
        )

        let windDown = PlannerTask(
            title: "Bedtime",
            iconName: "moon.stars.fill",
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
            dayKey: nil,
            startMinuteOfDay: nil,
            durationMinutes: 30
        )

        // Back-to-back pairs (one before now, one later) for the spine joins between tasks.
        let review = PlannerTask(
            title: "Review & Notes",
            iconName: "note.text",
            dayKey: todayKey,
            startMinuteOfDay: 630,
            durationMinutes: 30
        )
        let dinner = PlannerTask(
            title: "Dinner",
            iconName: "fork.knife",
            dayKey: todayKey,
            startMinuteOfDay: 1170,
            durationMinutes: 30
        )
        let reading = PlannerTask(
            title: "Reading",
            iconName: "book.fill",
            dayKey: todayKey,
            startMinuteOfDay: 1200,
            durationMinutes: 60
        )
        let inboxGroceries = PlannerTask(
            title: "Buy groceries",
            iconName: "cart.fill",
            dayKey: nil,
            startMinuteOfDay: nil,
            durationMinutes: 45
        )

        let demoArguments = ProcessInfo.processInfo.arguments
        let quiet = demoArguments.contains("-demoQuietDay")
        let stacked = demoArguments.contains("-demoStacked")
        let seeded = quiet
            ? [rise, walk, reading, windDown, inboxIdea]
            : stacked
            ? [allDay, rise, windDown, inboxIdea]
            : [allDay, rise, deepWork, review, walk, dinner, reading, windDown, inboxIdea, inboxGroceries]
        let emptyInbox = demoArguments.contains("-demoEmptyInbox")
        for t in seeded where !(emptyInbox && t.dayKey == nil) {
            context.insert(t)
        }
        if demoArguments.contains("-demoBusyInbox") {
            // A long Inbox: ideas added over two weeks, of every length, a few with steps, a few done.
            let ideas: [(String, String, TaskCategory, Int, Int, Bool, [String])] = [
                ("Renew passport", "doc.text.fill", .productivity, 60, 13, false, ["Photos", "Form", "Book appointment"]),
                ("Fix the bike's brakes", "bicycle", .home, 45, 12, false, []),
                ("Read the climate report", "book.fill", .productivity, 90, 11, false, []),
                ("Call the bank about the card", "phone.fill", .productivity, 15, 10, false, []),
                ("Plan the weekend trip", "map.fill", .social, 60, 9, false, ["Trains", "Hotel"]),
                ("Back up the laptop", "externaldrive.fill", .home, 30, 8, true, []),
                ("Write thank-you notes", "envelope.fill", .social, 30, 7, false, []),
                ("Clean out the fridge", "refrigerator.fill", .home, 30, 6, false, []),
                ("Learn the new chords", "guitars.fill", .leisure, 45, 5, false, []),
                ("Sort the photos from summer", "photo.on.rectangle", .leisure, 120, 4, false, []),
                ("Book a haircut", "scissors", .health, 15, 3, true, []),
                ("Draft the project proposal", "doc.richtext.fill", .productivity, 120, 3, false, ["Outline", "Budget", "Timeline", "Send to team"]),
                ("Return the library books", "books.vertical.fill", .home, 15, 2, false, []),
                ("Try the new running route", "figure.run", .health, 45, 2, false, []),
                ("Order printer ink", "printer.fill", .productivity, 15, 1, true, []),
                ("Make a doctor's appointment", "stethoscope", .health, 15, 1, false, []),
                ("Water the balcony plants", "leaf.fill", .home, 15, 0, false, []),
                ("Reply to Marco's email", "envelope.open.fill", .productivity, 15, 0, false, [])
            ]
            for (title, icon, category, length, daysAgo, done, steps) in ideas {
                let task = PlannerTask(title: title, iconName: icon, category: category, durationMinutes: length, isCompleted: done)
                task.createdAt = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
                context.insert(task)
                for (index, step) in steps.enumerated() {
                    let sub = TaskSubtask(title: step, isCompleted: index == 0, sortOrder: index)
                    context.insert(sub)
                    task.subtasks.append(sub)
                }
            }
        }
        if stacked {
            // A long task with four short ones inside it, two of them at the same minute, and a
            // 5-minute task alone in the evening.
            let tasks: [(String, String, TaskPaletteColor, Int, Int)] = [
                ("Lunch", "fork.knife", .peach, 750, 45),
                ("Write report", "pencil.and.outline", .lavender, 960, 90),
                ("Pay rent", "dollarsign.circle.fill", .sage, 975, 15),
                ("Open windows", "sun.max.fill", .butter, 975, 15),
                ("Pay phone bill", "dollarsign.circle.fill", .sky, 990, 15),
                ("Pay card", "dollarsign.circle.fill", .coral, 1005, 15),
                ("Gym", "dumbbell.fill", .sage, 1080, 60),
                ("Call home", "phone.fill", .sky, 1200, 5),
                ("Read", "book.fill", .lavender, 1290, 30)
            ]
            for (title, icon, _, start, duration) in tasks {
                context.insert(PlannerTask(
                    title: title, iconName: icon,
                    dayKey: todayKey, startMinuteOfDay: start, durationMinutes: duration
                ))
            }
        }
        if demoArguments.contains("-demoBusyDay") || demoArguments.contains("-demoOverlaps") {
            var extras: [(String, String, TaskPaletteColor, Int, Int)] = [
                ("Emails", "envelope.fill", .sky, 495, 20),
                ("Standup", "person.2.fill", .sky, 665, 15),
                ("Code review", "laptopcomputer", .coral, 780, 45),
                ("Workshop", "person.3.fill", .lavender, 840, 180),
                ("Gym", "dumbbell.fill", .sage, 1035, 60),
                ("Groceries", "cart.fill", .peach, 1110, 30),
                ("Call mom", "phone.fill", .sky, 1215, 20),
                ("Plan tomorrow", "list.bullet", .butter, 1245, 15),
                ("Read", "book.fill", .lavender, 1275, 30)
            ]
            if demoArguments.contains("-demoOverlaps") {
                extras += [
                    // The same time as Standup, inside Workshop, across Workshop's end into Gym,
                    // and two 5-minute tasks back to back.
                    ("Quick sync", "bubble.left.fill", .peach, 665, 15),
                    ("One to one", "person.fill", .butter, 870, 45),
                    ("Design review", "paintbrush.fill", .coral, 990, 60),
                    ("Coffee", "cup.and.saucer.fill", .peach, 515, 5),
                    ("Stretch", "figure.walk", .sage, 520, 5),
                    // Four at once, with Standup and Quick sync.
                    ("Team chat", "bubble.left.and.bubble.right.fill", .sage, 665, 15),
                    ("Sign off", "checkmark.seal.fill", .lavender, 665, 15)
                ]
            }
            for (title, icon, _, start, duration) in extras {
                context.insert(PlannerTask(
                    title: title, iconName: icon,
                    dayKey: todayKey, startMinuteOfDay: start, durationMinutes: duration
                ))
            }
        }
        if demoArguments.contains("-demoCalendar") {
            // Made-up calendar events, as the importer makes them: one long event under way now,
            // two that share time with each other only, and one in the evening.
            let minute = DayKeyFormatter.minuteOfDay(from: Date())
            let events: [(String, String, Int, Int)] = [
                ("Lecture", "graduationcap.fill", max(0, minute - 60), 240),
                ("Team call", "phone.fill", 780, 40),
                ("Commute", "tram.fill", 790, 30),
                ("Workshop", "person.3.fill", 900, 210),
                ("Dinner", "fork.knife", 1230, 60)
            ]
            for (index, (title, icon, start, duration)) in events.enumerated() {
                context.insert(PlannerTask(
                    title: title, iconName: icon, 
                    dayKey: todayKey, startMinuteOfDay: start, durationMinutes: duration,
                    energyImpact: .neutral, alertOffsets: [], alertAtEnd: false,
                    externalSource: .appleCalendar, externalIdentifier: "demo-\(index)-\(todayKey)"
                ))
            }
        }
        if demoArguments.contains("-demoNow") {
            // Two tasks under way now, one ending sooner than the other, for the Now bar.
            let minute = DayKeyFormatter.minuteOfDay(from: Date())
            let underWay: [(String, String, TaskPaletteColor, Int, Int)] = [
                ("Podcast", "headphones", .sky, max(0, minute - 10), 40),
                ("Laundry", "washer.fill", .butter, max(0, minute - 5), 20)
            ]
            for (title, icon, _, start, duration) in underWay {
                context.insert(PlannerTask(
                    title: title, iconName: icon,
                    dayKey: todayKey, startMinuteOfDay: start, durationMinutes: duration
                ))
            }
        }
        // A few tasks on the other days, so the week strip's small rings have different days to
        // show: a quiet morning, a full working day, an evening out, a day with nothing.
        let week: [(Int, [(String, String, TaskPaletteColor, Int, Int)])] = [
            (-3, [("Run", "figure.run", .sage, 420, 45), ("Market", "cart.fill", .peach, 600, 60)]),
            (-2, [("Emails", "envelope.fill", .sky, 540, 30), ("Workshop", "person.3.fill", .lavender, 600, 180),
                  ("Gym", "dumbbell.fill", .sage, 1080, 60)]),
            (-1, [("Write report", "pencil.and.outline", .lavender, 540, 240), ("Call home", "phone.fill", .sky, 1200, 15)]),
            (1, [("Dentist", "cross.case.fill", .coral, 570, 45), ("Lunch", "fork.knife", .peach, 750, 60),
                 ("Cinema", "film.fill", .butter, 1170, 150)]),
            (3, [("Hike", "figure.hiking", .sage, 480, 300)])
        ]
        for (offset, tasks) in week {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: Date()) else { continue }
            let key = DayKeyFormatter.string(from: day)
            for (title, icon, _, start, duration) in tasks {
                context.insert(PlannerTask(
                    title: title, iconName: icon,
                    dayKey: key, startMinuteOfDay: start, durationMinutes: duration
                ))
            }
        }
        try? context.save()
    }
    #endif
}
