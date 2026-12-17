import SwiftData
import SwiftUI

/// The first launch. One sample day stays on screen from start to finish and answers each choice:
/// its ends move with the wake-up and bedtime, it takes the app color, and a calendar event joins it.
/// The choices themselves are the same system rows Settings uses, so they are familiar when the
/// person meets them again there.
struct OnboardingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step: Int, CaseIterable {
        case welcome, day, look, connect

        var title: String {
            switch self {
            case .welcome: "Your day on one line"
            case .day: "When does your day run?"
            case .look: "Make it yours"
            case .connect: "Calendars and alerts"
            }
        }

        var message: String {
            switch self {
            case .welcome: "Tasks, events and free time, in order from Wake Up to Bedtime. Gray is still ahead, color is under way, and a tick means done."
            case .day: "Every day's timeline starts at Wake Up and ends at Bedtime."
            case .look: "Pick the app's color and how its text is set."
            case .connect: "Both are optional, and both can be changed later in Settings."
            }
        }

        var actionTitle: String {
            switch self {
            case .welcome: "Set Up My Day"
            case .day, .look: "Continue"
            case .connect: "Start Planning"
            }
        }
    }

    @State private var step: Step = .welcome
    @State private var wakeDate: Date = Self.dateForMinute(AppPreferences.shared.wakeMinuteOfDay)
    @State private var sleepDate: Date = Self.dateForMinute(AppPreferences.shared.sleepMinuteOfDay)
    @State private var selectedAccent: TaskPaletteColor = TaskPaletteColor(rawValue: AppPreferences.shared.defaultColorToken) ?? .appDefault
    @State private var selectedFontStyle: AppFontStyle = AppPreferences.shared.fontStyle
    @State private var importsCalendar = false
    @State private var alertsEnabled = false
    /// The system said no: the switch goes back off and the footer says where to change that.
    @State private var calendarWasDenied = false
    @State private var alertsWereDenied = false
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

    var body: some View {
        let accent = TaskColorStyle(token: selectedAccent.rawValue).badgeColor

        NavigationStack {
            List {
                Section {
                    // The welcome is a poster, set a little down the page. The day moves up to the
                    // top when the first controls arrive, and stays there.
                    OnboardingDayPreview(
                        elapsed: dayElapsed,
                        wakeMinute: wakeMinute,
                        sleepMinute: sleepMinute,
                        accent: accent,
                        showsCalendarEvent: importsCalendar,
                        showsAlerts: alertsEnabled
                    )
                    .listRowInsets(EdgeInsets(top: step == .welcome ? welcomeInset : 4, leading: 0, bottom: 12, trailing: 0))

                    // The bottom inset keeps the last line clear of the section's rounded corner.
                    heading
                        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 18, trailing: 4))
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                switch step {
                case .welcome: EmptyView()
                case .day: daySection
                case .look: lookSection
                case .connect: connectSections
                }
            }
            .listSectionSpacing(18)
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.top, 0, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                welcomeInset = max(0, height * 0.11)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    if step == .connect { completeOnboarding() } else { go(to: step.rawValue + 1) }
                } label: {
                    Text(step.actionTitle)
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .contentTransition(.opacity)
                }
                .nativeProminentButton(tint: accent)
                .controlSize(.large)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step != .welcome {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            go(to: step.rawValue - 1)
                        } label: {
                            Label("Back", systemImage: "chevron.backward")
                        }
                    }

                    ToolbarItem(placement: .principal) {
                        Text("Step \(step.rawValue) of \(Step.allCases.count - 1)")
                            .plannerText(.footnote, weight: .medium, monospacedDigits: true)
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            .contentTransition(.numericText())
                    }
                }

                if step != .connect {
                    ToolbarItem(placement: .topBarTrailing) {
                        // The defaults are a fair day; nobody has to answer anything to get in.
                        Button("Skip") { completeOnboarding() }
                    }
                }
            }
        }
        // Switches, pickers and the toolbar take the color as it is picked.
        .tint(accent)
        .environment(\.appFontStyle, selectedFontStyle)
        .onAppear(perform: runTheSampleDay)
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
            Text(step.title)
                .plannerText(.title, weight: .bold)
                .foregroundStyle(PlannerTheme.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(step.message)
                .plannerText(.body)
                .foregroundStyle(PlannerTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(step)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Steps

    private var daySection: some View {
        Section {
            DatePicker("Wake-up", selection: $wakeDate, displayedComponents: .hourAndMinute)
            DatePicker("Bedtime", selection: $sleepDate, displayedComponents: .hourAndMinute)
            LabeledContent("Your Day") {
                Text(DayKeyFormatter.formatDuration(minutes: DayWindow.sleepMinuteAfterWake(wake: wakeMinute, sleep: sleepMinute) - wakeMinute))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : PlannerMotion.snappy, value: wakeMinute)
                    .animation(reduceMotion ? nil : PlannerMotion.snappy, value: sleepMinute)
            }
        } footer: {
            Text("You can still plan a task outside these times; the app points it out.")
        }
    }

    private var lookSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("App Color") {
                    Text(selectedAccent.displayName)
                        .contentTransition(.opacity)
                }

                HStack(spacing: 0) {
                    ForEach(TaskPaletteColor.appColorChoices) { palette in
                        let isSelected = selectedAccent == palette
                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
                                selectedAccent = palette
                            }
                        } label: {
                            Circle()
                                .fill(palette.baseColor)
                                .frame(width: 28, height: 28)
                                // The system's own swatch selection: a ring standing off the color.
                                .padding(4)
                                .overlay {
                                    if isSelected {
                                        Circle().strokeBorder(PlannerTheme.inkPrimary, lineWidth: 2)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(palette.displayName)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Text")
                Picker("Text", selection: $selectedFontStyle) {
                    Text("Rounded").tag(AppFontStyle.rounded)
                    Text("High Legibility").tag(AppFontStyle.highLegibility)
                }
                .pickerStyle(.segmented)
            }
        } footer: {
            Text(selectedFontStyle == .rounded
                ? "The color is for buttons, today and the + button; tasks keep their own colors. Rounded text has soft letters."
                : "The color is for buttons, today and the + button; tasks keep their own colors. High Legibility has wider spacing and clearer digits, easier to read with dyslexia.")
        }
    }

    @ViewBuilder
    private var connectSections: some View {
        Section {
            Toggle("Show Calendar and Reminders", isOn: $importsCalendar)
                .onChange(of: importsCalendar) { _, isOn in
                    guard isOn else {
                        preferences.importCalendarsEnabled = false
                        preferences.importRemindersEnabled = false
                        return
                    }
                    calendarWasDenied = false
                    Task {
                        let calendars = isRehearsal ? true : await EventKitImporter.shared.requestCalendarAccess()
                        let reminders = isRehearsal ? true : await EventKitImporter.shared.requestRemindersAccess()
                        preferences.importCalendarsEnabled = calendars
                        preferences.importRemindersEnabled = reminders
                        if calendars || reminders {
                            AudioHapticEngine.shared.playCompletionFeedback()
                        } else {
                            calendarWasDenied = true
                            importsCalendar = false
                        }
                    }
                }
        } footer: {
            Text(calendarWasDenied
                ? "Access is off. You can turn it on for this app in the Settings app."
                : "Your events and reminders appear beside your tasks. They are only read; your calendars are never changed.")
        }

        Section {
            Toggle("Alerts When Tasks Start and End", isOn: $alertsEnabled)
                .onChange(of: alertsEnabled) { _, isOn in
                    guard isOn else { return }
                    alertsWereDenied = false
                    Task {
                        if isRehearsal ? true : await NotificationScheduler.shared.requestAuthorization() {
                            AudioHapticEngine.shared.playCompletionFeedback()
                        } else {
                            alertsWereDenied = true
                            alertsEnabled = false
                        }
                    }
                }
        } footer: {
            Text(alertsWereDenied
                ? "Notifications are off. You can turn them on for this app in the Settings app."
                : "A notification when a task begins and when it ends, and a reminder to catch up when four or more are overdue.")
        }
    }

    // MARK: Moving on

    private func go(to index: Int) {
        guard let next = Step(rawValue: index) else { return }
        PlannerMotion.run(PlannerMotion.snappy, reduceMotion: reduceMotion) {
            step = next
        }
    }

    private func completeOnboarding() {
        preferences.wakeMinuteOfDay = wakeMinute
        preferences.sleepMinuteOfDay = sleepMinute
        preferences.defaultColorToken = selectedAccent.rawValue
        preferences.fontStyle = selectedFontStyle

        let todayKey = DayKeyFormatter.string(from: Date())
        let existing = (try? modelContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        if existing.filter(\.isBookendAnchor).isEmpty {
            let rise = PlannerTask(
                title: "Wake Up",
                notes: "Start your morning gently.",
                iconName: "sun.max.fill",
                colorToken: TaskPaletteColor.butter.rawValue,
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
                colorToken: TaskPaletteColor.lavender.rawValue,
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
