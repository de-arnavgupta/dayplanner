import SwiftData
import SwiftUI

/// The first launch. One sample day stays on screen from start to finish, drawn on the day dial
/// round the real time, and answers each choice: the sun and the moon follow the wake-up and
/// bedtime, and a calendar event joins it. The choices themselves are the same system rows Settings
/// uses, so they are familiar when the person meets them again there.
///
/// At the end the sample tasks leave the circle, the sun and the moon stay where they were set,
/// and the day opens on that same circle (user's choice, 19 Dec 2026).
struct OnboardingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Everything stored, for what is really on today: events copied in from Calendar once it is
    /// switched on, and the task named in the guide.
    @Query private var stored: [PlannerTask]

    private enum Step: Int, CaseIterable {
        case welcome, day, firstTask

        var title: String {
            switch self {
            case .welcome: "Your day in one circle"
            case .day: "Make it yours"
            case .firstTask: "Add your first task"
            }
        }

        var message: String {
            switch self {
            case .welcome: "See the whole day at a glance. Each task sits on the circle at the time it happens."
            case .day: "Your hours, and what is already planned."
            case .firstTask: ""
            }
        }

        var actionTitle: String {
            switch self {
            case .welcome: "Set Up My Day"
            case .day, .firstTask: "Continue"
            }
        }
    }

    @State private var step: Step = .welcome
    @State private var wakeDate: Date = Self.dateForMinute(AppPreferences.shared.wakeMinuteOfDay)
    @State private var sleepDate: Date = Self.dateForMinute(AppPreferences.shared.sleepMinuteOfDay)
    @State private var importsCalendar = false
    @State private var importsReminders = false
    /// The system said no to Calendar or Reminders: its switch goes back off, and a row opens the
    /// app's page in the Settings app, where access is given.
    @State private var calendarWasDenied = false
    @State private var remindersWasDenied = false
    /// Setup is ending: the sample tasks leave and the day opens on the circle that is left.
    @State private var isFinishing = false
    /// How far the sample day has run: 0 in the morning, 1 at rest. It runs once, on arrival.
    @State private var dayElapsed: Double = 0
    /// How far down the page the welcome sits.
    @State private var welcomeInset: CGFloat = 96

    private var preferences: AppPreferences { .shared }
    /// A rehearsal (the debug first launch) never asks the system for access: the answer would
    /// stick to the real app. It behaves as if the answer were yes.
    private var isRehearsal: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(AppPreferences.onboardingRehearsalFlag)
        #else
        false
        #endif
    }
    private var wakeMinute: Int { DayKeyFormatter.minuteOfDay(from: wakeDate) }
    private var sleepMinute: Int {
        DayWindow.normalizedSleepMinute(wake: wakeMinute, sleep: DayKeyFormatter.minuteOfDay(from: sleepDate))
    }

    /// The person left before the end, so the last screen says where the rest is.
    @State private var wasSkipped = false

    var body: some View {
        Group {
            if step == .firstTask, !isFinishing {
                // The guide's Add page, on the person's own day. Its other moves are tips on
                // Today, each when it is first of use (user's choice, 24 Dec 2026).
                GuideTour(
                    pages: [.add],
                    ownDay: ownDay,
                    stepLabel: stepLabel,
                    onBack: { go(to: Step.day.rawValue) },
                    onLeave: skip,
                    onFinish: completeOnboarding
                )
                .tint(TaskColorStyle(token: preferences.defaultColorToken).badgeColor.readable())
                .transition(.opacity)
            } else {
                setup
                    .transition(.opacity)
            }
        }
    }

    private var setup: some View {
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor

        return NavigationStack {
            List {
                Section {
                    // The welcome is a poster, set a little down the page. The day moves up to the
                    // top when the first controls arrive, and stays there.
                    OnboardingDayPreview(
                        elapsed: dayElapsed,
                        wakeMinute: wakeMinute,
                        sleepMinute: sleepMinute,
                        nowMinute: isFinishing ? DayKeyFormatter.minuteOfDay(from: Date()) : OnboardingDayPreview.sampleMinute,
                        showsCalendarEvent: importsCalendar,
                        showsSamples: !isFinishing,
                        diameter: step == .day && !isFinishing ? 250 : 320,
                        real: todaysItems
                    )
                    .listRowInsets(EdgeInsets(top: step == .welcome || isFinishing ? welcomeInset : 4, leading: 0, bottom: step == .day ? 0 : 12, trailing: 0))

                    // The bottom inset keeps the last line clear of the section's rounded corner.
                    heading
                        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: step == .day ? 6 : 18, trailing: 4))
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                if !isFinishing {
                    switch step {
                    case .welcome: EmptyView()
                    case .day:
                        daySection
                        connectSection
                    case .firstTask: EmptyView()
                    }
                }
            }
            .listSectionSpacing(18)
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.top, 0, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                welcomeInset = max(0, height * 0.11)
            }
            // The app's own paper, so setup and the day it opens on are one place.
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas.ignoresSafeArea())
            // On the paper itself: at the largest text sizes the words pass under it, not through it.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isFinishing {
                    continueButton(accent: accent)
                        .background(PlannerTheme.paperCanvas.ignoresSafeArea())
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step != .welcome, !isFinishing {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            go(to: step.rawValue - 1)
                        } label: {
                            Label("Back", systemImage: "chevron.backward")
                        }
                    }

                    ToolbarItem(placement: .principal) {
                        Text(stepLabel)
                            .font(.footnote.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            .contentTransition(.numericText())
                    }
                }

                if !isFinishing {
                    ToolbarItem(placement: .topBarTrailing) {
                        // The defaults are a fair day; nobody has to answer anything to get in.
                        Button("Skip", action: skip)
                    }
                }
            }
        }
        .tint(accent.readable())
        .onAppear(perform: runTheSampleDay)
    }

    private func continueButton(accent: Color) -> some View {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    go(to: step.rawValue + 1)
                } label: {
                    Text(step.actionTitle)
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .contentTransition(.opacity)
                }
                .nativeProminentButton(tint: accent)
                .controlSize(.large)
                // At the largest text sizes it stays one line, and leaves the words their room.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 12)
    }

    /// The one piece of motion nobody asked for: on arrival the sample day runs from the morning
    /// to mid-task, once, which is how the three states of a task are introduced.
    private func runTheSampleDay() {
        guard dayElapsed == 0 else { return }
        if reduceMotion {
            dayElapsed = 1
        } else {
            withAnimation(.easeInOut(duration: 2.4).delay(0.45)) { dayElapsed = 1 }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isFinishing ? "Your day is ready" : step.title)
                .font(.title.bold())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Text(isFinishing ? readyWords : step.message)
                .font(.body)
                .foregroundStyle(PlannerTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(isFinishing ? -1 : step.rawValue)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Timed tasks and events on today, as the circle draws them.
    private var todaysItems: [OnboardingDayPreview.Item] {
        let todayKey = DayKeyFormatter.string(from: Date())
        return stored
            .filter { $0.dayKey == todayKey && !$0.isBookendAnchor && !$0.isHiddenLocally && !$0.isAllDay && $0.startMinuteOfDay != nil }
            .map {
                OnboardingDayPreview.Item(
                    id: $0.id.uuidString, title: $0.title, symbol: $0.iconName, colorToken: $0.colorToken,
                    start: $0.startMinuteOfDay ?? 0, length: $0.durationMinutes,
                    isEvent: $0.externalSource == .appleCalendar
                )
            }
    }

    /// What the last screen says is on the day it opens on.
    private var readyWords: String {
        let items = todaysItems
        let events = items.filter(\.isEvent).count
        let tasks = items.count - events
        var parts = ["Wake Up", "Bedtime"]
        if tasks > 0 { parts.append(tasks == 1 ? "your first task" : "\(tasks) tasks") }
        if events > 0 { parts.append(events == 1 ? "1 event from Calendar" : "\(events) events from Calendar") }
        if wasSkipped, items.isEmpty, !importsCalendar {
            return "Wake Up and Bedtime are in place. Calendars, and How It Works, are in Settings when you want them."
        }
        if parts.count == 2 {
            return importsCalendar
                ? "Wake Up and Bedtime are in place. Calendar has nothing else for today; the rest is yours to add."
                : "Wake Up and Bedtime are in place. The rest is yours to add."
        }
        return "\(parts.dropLast().joined(separator: ", ")) and \(parts.last ?? "") are on it."
    }

    private var stepLabel: String { "Step \(step.rawValue) of \(Step.allCases.count - 1)" }

    /// The day as set so far, for the first task to land on.
    private var ownDay: GuideOwnDay {
        GuideOwnDay(wakeMinute: wakeMinute, sleepMinute: sleepMinute, items: todaysItems)
    }

    /// One note for both switches: what they do, or which was refused.
    private var connectWords: String {
        switch (calendarWasDenied, remindersWasDenied) {
        case (true, true): "Calendar and Reminders access is off for this app."
        case (true, false): "Calendar access is off for this app."
        case (false, true): "Reminders access is off for this app."
        case (false, false): "Optional. Moving or renaming an event here changes it in Calendar too. Reminders become tasks."
        }
    }

    // MARK: Steps

    private var daySection: some View {
        Section {
            DatePicker("Wake Up", selection: $wakeDate, displayedComponents: .hourAndMinute)
            DatePicker("Bedtime", selection: $sleepDate, displayedComponents: .hourAndMinute)
        }
    }

    /// Calendar and Reminders are asked for one at a time, each when its own switch is turned on
    /// (MED-2.1), and say what they do. A refusal turns the switch back off and offers the app's
    /// page in the Settings app (MIN-2.3).
    private var connectSection: some View {
        Section {
            Toggle("Calendar", isOn: $importsCalendar)
                .onChange(of: importsCalendar) { _, isOn in
                    guard isOn else {
                        preferences.importCalendarsEnabled = false
                        return
                    }
                    calendarWasDenied = false
                    Task {
                        let allowed = isRehearsal ? true : await EventKitImporter.shared.requestCalendarAccess()
                        preferences.importCalendarsEnabled = allowed
                        if allowed {
                            AudioHapticEngine.shared.playCompletionFeedback()
                            await copyInToday()
                        } else {
                            calendarWasDenied = true
                            importsCalendar = false
                        }
                    }
                }

            Toggle("Reminders", isOn: $importsReminders)
                .onChange(of: importsReminders) { _, isOn in
                    guard isOn else {
                        preferences.importRemindersEnabled = false
                        return
                    }
                    remindersWasDenied = false
                    Task {
                        let allowed = isRehearsal ? true : await EventKitImporter.shared.requestRemindersAccess()
                        preferences.importRemindersEnabled = allowed
                        if allowed {
                            AudioHapticEngine.shared.playCompletionFeedback()
                        } else {
                            remindersWasDenied = true
                            importsReminders = false
                        }
                    }
                }
            if calendarWasDenied || remindersWasDenied { openSettingsRow }
        } footer: {
            Text(connectWords)
        }
    }

    /// Copies Calendar in at once, so today's events are on the circle before setup ends. The
    /// rehearsal shows made-up events instead, and never reads the real calendar.
    private func copyInToday() async {
        if isRehearsal {
            let todayKey = DayKeyFormatter.string(from: Date())
            guard !stored.contains(where: { $0.externalIdentifier?.hasPrefix("demo-setup-") == true }) else { return }
            let now = min(1440 - 240, DayKeyFormatter.minuteOfDay(from: Date()) / 5 * 5)
            for (index, (title, icon, start, length)) in [("Team call", "phone.fill", now + 75, 30), ("Dinner with Sam", "fork.knife", now + 150, 90)].enumerated() {
                modelContext.insert(PlannerTask(
                    title: title, iconName: icon, dayKey: todayKey, startMinuteOfDay: start, durationMinutes: length,
                    externalSource: .appleCalendar, externalIdentifier: "demo-setup-\(index)"
                ))
            }
            try? modelContext.save()
        } else {
            await EventKitImporter.shared.importUpcomingItems(
                into: modelContext,
                importCalendars: true,
                importReminders: preferences.importRemindersEnabled
            )
        }
    }

    private var openSettingsRow: some View {
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }

    // MARK: Moving on

    private func go(to index: Int) {
        guard let next = Step(rawValue: index) else { return }
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            step = next
        }
    }

    /// Leaves early, with whatever was chosen so far.
    private func skip() {
        wasSkipped = true
        completeOnboarding()
    }

    /// The sample tasks leave the circle and the heading says the day is ready; a moment later
    /// the day opens on the same circle, with the sun and the moon where they were set.
    private func completeOnboarding() {
        guard !isFinishing else { return }
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            isFinishing = true
        }
        Task {
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.8 : 1.6))
            openTheDay()
        }
    }

    private func openTheDay() {
        preferences.wakeMinuteOfDay = wakeMinute
        preferences.sleepMinuteOfDay = sleepMinute

        let todayKey = DayKeyFormatter.string(from: Date())
        let existing = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        if existing.filter(\.isBookendAnchor).isEmpty {
            let rise = PlannerTask(
                title: "Wake Up",
                notes: "Start your morning gently.",
                iconName: "sun.max.fill",
                dayKey: todayKey,
                startMinuteOfDay: wakeMinute,
                durationMinutes: 30,
                isBookendAnchor: true,
                recurrence: .daily,
                energyImpact: .rechargingLow,
                alertOffsets: [0],
                alertAtEnd: false
            )
            let windDown = PlannerTask(
                title: "Bedtime",
                notes: "Step away from screens and prepare for rest.",
                iconName: "moon.stars.fill",
                dayKey: todayKey,
                startMinuteOfDay: DayWindow.windDownStartMinute(wake: wakeMinute, sleep: sleepMinute),
                durationMinutes: 30,
                isBookendAnchor: true,
                recurrence: .daily,
                energyImpact: .rechargingHigh,
                alertOffsets: [0],
                alertAtEnd: false
            )
            modelContext.insert(rise)
            modelContext.insert(windDown)
            try? modelContext.save()
        }

        MoveTips.begin(knowsDragPlus: !wasSkipped)
        AudioHapticEngine.shared.playCompletionFeedback()
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) {
            preferences.hasCompletedOnboarding = true
        }
    }

    private static func dateForMinute(_ minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = minute / 60
        comps.minute = minute % 60
        return Calendar.current.date(from: comps) ?? Date()
    }
}
