import SwiftData
import SwiftUI

/// The first launch. One sample day stays on screen from start to finish, drawn on the day dial,
/// and answers each choice: the faint stretch of its line follows the wake-up and bedtime, and a
/// calendar event joins it. The choices themselves are the same system rows Settings uses, so they
/// are familiar when the person meets them again there.
struct OnboardingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step: Int, CaseIterable {
        case welcome, day, connect

        var title: String {
            switch self {
            case .welcome: "Your day in one circle"
            case .day: "When does your day run?"
            case .connect: "Calendars and alerts"
            }
        }

        var message: String {
            switch self {
            case .welcome: "The line is 24 hours, with midnight at the top. A task is a pill on it, gray until it happens and in color after. Hold one and glide it round the circle to move it."
            case .day: "The line is fainter between Bedtime and Wake Up."
            case .connect: "Both are optional, and both can be changed later in Settings."
            }
        }

        var actionTitle: String {
            switch self {
            case .welcome: "Set Up My Day"
            case .day: "Continue"
            case .connect: "Continue"
            }
        }
    }

    @State private var step: Step = .welcome
    @State private var wakeDate: Date = Self.dateForMinute(AppPreferences.shared.wakeMinuteOfDay)
    @State private var sleepDate: Date = Self.dateForMinute(AppPreferences.shared.sleepMinuteOfDay)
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

    /// Setup is done, and the guide is showing the moves before the app opens.
    @State private var showsTour = false

    var body: some View {
        Group {
            if showsTour {
                GuideTour(onFinish: completeOnboarding)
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
                case .connect: connectSections
                }
            }
            .listSectionSpacing(18)
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.top, 0, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                welcomeInset = max(0, height * 0.11)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    if step == .connect {
                        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) { showsTour = true }
                    } else {
                        go(to: step.rawValue + 1)
                    }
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
                            .font(.footnote.weight(.medium))
                            .monospacedDigit()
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
        .tint(accent.readable())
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
                .font(.title.bold())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Text(step.message)
                .font(.body)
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
            DatePicker("Wake Up", selection: $wakeDate, displayedComponents: .hourAndMinute)
            DatePicker("Bedtime", selection: $sleepDate, displayedComponents: .hourAndMinute)
            LabeledContent("Your Day") {
                Text(DayKeyFormatter.formatDuration(minutes: DayWindow.sleepMinuteAfterWake(wake: wakeMinute, sleep: sleepMinute) - wakeMinute))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : PlannerMotion.quick, value: wakeMinute)
                    .animation(reduceMotion ? nil : PlannerMotion.quick, value: sleepMinute)
            }
        } footer: {
            Text("You can still plan a task outside these times; the app points it out.")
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
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            step = next
        }
    }

    private func completeOnboarding() {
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
