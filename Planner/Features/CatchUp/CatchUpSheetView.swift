import SwiftData
import SwiftUI

struct CatchUpSheetView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query(sort: \PlannerTask.createdAt) private var allTasks: [PlannerTask]

    @State private var cardOffset: CGSize = .zero
    @State private var customRescheduleDate = Date()
    @State private var showDatePicker = false
    @State private var pendingDeleteTask: PlannerTask?

    /// Late tasks move to today, whatever day the timeline was showing: moving to the day on screen
    /// could mean a past day, or the day the task was already on, and then nothing happened (B6).
    private var targetDayName: String { "Today" }

    private var pendingTasks: [PlannerTask] {
        TimelineLayoutEngine.pastIncompleteTasks(from: allTasks)
    }

    var body: some View {
        let accent = TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor

        NavigationStack {
            VStack(spacing: 20) {
                if let current = pendingTasks.first {
                    Text("^[\(pendingTasks.count) task](inflect: true) to catch up on")
                        .plannerText(.subheadline, weight: .medium)
                        .foregroundStyle(PlannerTheme.inkSecondary)

                    catchUpCard(for: current)
                        .offset(cardOffset)
                        .rotationEffect(.degrees(Double(cardOffset.width) * 0.04))
                        // Each task is its own card, so the next one comes in rather than morphing.
                        .id(current.id)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.95).combined(with: .opacity))
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    cardOffset = value.translation
                                }
                                .onEnded { value in
                                    if value.translation.width > 110 {
                                        flyOff(.right) { moveToToday(current) }
                                    } else if value.translation.width < -110 {
                                        flyOff(.left) { moveToInbox(current) }
                                    } else {
                                        PlannerMotion.run(PlannerMotion.bouncy, reduceMotion: reduceMotion) {
                                            cardOffset = .zero
                                        }
                                    }
                                }
                        )

                    Text("Swipe right for \(targetDayName), left for Inbox")
                        .plannerText(.caption)
                        .foregroundStyle(PlannerTheme.inkSecondary)

                    // Accessible Explicit Action Buttons
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            actionButton(title: "Mark Done", icon: "checkmark.circle.fill", color: TaskPaletteColor.sage.baseColor) {
                                flyOff(.up) { markDone(current) }
                            }
                            actionButton(title: "Move to \(targetDayName)", icon: "calendar", color: accent) {
                                flyOff(.right) { moveToToday(current) }
                            }
                        }
                        HStack(spacing: 10) {
                            actionButton(title: "To Inbox", icon: "tray.and.arrow.down.fill", color: TaskPaletteColor.sky.baseColor) {
                                flyOff(.left) { moveToInbox(current) }
                            }
                            actionButton(title: "Other Day", icon: "calendar.badge.plus", color: TaskPaletteColor.lavender.baseColor) {
                                showDatePicker = true
                            }
                        }
                        Button(role: .destructive) {
                            pendingDeleteTask = current
                        } label: {
                            Text("Delete")
                                .plannerText(.subheadline, weight: .semibold)
                                .foregroundStyle(PlannerTheme.destructiveRed)
                                .padding(.vertical, 8)
                        }
                    }
                    .padding(.horizontal, 20)

                    if showDatePicker {
                        VStack(spacing: 10) {
                            DatePicker(
                                "Choose Date",
                                selection: $customRescheduleDate,
                                in: Calendar.current.startOfDay(for: Date())...,
                                displayedComponents: .date
                            )
                                .datePickerStyle(.compact)
                            Button("Move Here") {
                                move(current, to: customRescheduleDate)
                                showDatePicker = false
                                AudioHapticEngine.shared.playCompletionFeedback()
                            }
                            .buttonStyle(.borderedProminent)
                            // The app colour, as every confirm is (W-10).
                            .tint(Color.plannerAppTint)
                        }
                        .padding(14)
                        .background(PlannerTheme.elevatedSurface, in: .rect(cornerRadius: 18, style: .continuous))
                        .padding(.horizontal, 20)
                    }
                } else {
                    Spacer()
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 52))
                        .foregroundStyle(accent)
                    Text("All caught up")
                        .plannerText(.title2, weight: .bold)
                        .foregroundStyle(PlannerTheme.inkPrimary)
                    Text("Nothing from earlier days is left to plan.")
                        .plannerText(.subheadline)
                        .foregroundStyle(PlannerTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Spacer()
                    Button("Back to Today") {
                        dismiss()
                    }
                    .plannerText(.headline, weight: .semibold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(accent, in: .rect(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 24)
                }

                Spacer(minLength: 8)
            }
            .padding(.top, 12)
            .background(PlannerTheme.paperCanvas.ignoresSafeArea())
            .confirmationDialog(
                "Delete \u{201C}\(pendingDeleteTask?.title ?? "")\u{201D}?",
                isPresented: Binding(
                    get: { pendingDeleteTask != nil },
                    set: { if !$0 { pendingDeleteTask = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let task = pendingDeleteTask {
                    Button("Delete Task", role: .destructive) {
                        deleteTask(task)
                        pendingDeleteTask = nil
                    }
                    Button("Keep", role: .cancel) { pendingDeleteTask = nil }
                }
            } message: {
                Text("This can't be undone.")
            }
            .navigationTitle("Catch Up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func catchUpCard(for task: PlannerTask) -> some View {
        let style = TaskColorStyle(token: task.colorToken)
        return VStack(spacing: 14) {
            Circle()
                .fill(style.badgeColor)
                .frame(width: 58, height: 58)
                .overlay {
                    Image(systemName: task.iconName)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }

            Text(task.title)
                .plannerText(.title2, weight: .bold)
                .foregroundStyle(PlannerTheme.inkPrimary)
                .multilineTextAlignment(.center)

            if let dayKey = task.dayKey, let oldDate = DayKeyFormatter.date(from: dayKey) {
                Text("Planned for \(DayKeyFormatter.shortDate(oldDate)), \(DayKeyFormatter.formatDuration(minutes: task.durationMinutes))")
                    .plannerText(.subheadline, monospacedDigits: true)
                    .foregroundStyle(PlannerTheme.inkSecondary)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(
            style.cardBackground(colorScheme: colorScheme, isCompleted: false),
            in: .rect(cornerRadius: 26, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(style.cardBorder(colorScheme: colorScheme, isCompleted: false), lineWidth: 1.2)
        )
        .padding(.horizontal, 24)
    }

    private func actionButton(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Label(title, systemImage: icon)
                .plannerText(.subheadline, weight: .semibold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                // Deepened just enough for the white label to read on sage, sky and the rest.
                .background(color.fillUnderWhite, in: .rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private enum FlyDirection {
        case left, right, up

        var offset: CGSize {
            switch self {
            case .left: CGSize(width: -700, height: 0)
            case .right: CGSize(width: 700, height: 0)
            case .up: CGSize(width: 0, height: -900)
            }
        }
    }

    /// Sends the card off the way it was flung (or the way its button points), then applies the
    /// change, so the next card comes in fresh. With Reduce Motion the cards just crossfade.
    private func flyOff(_ direction: FlyDirection, then apply: @escaping () -> Void) {
        guard !reduceMotion else {
            cardOffset = .zero
            apply()
            return
        }
        withAnimation(PlannerMotion.quick, completionCriteria: .logicallyComplete) {
            cardOffset = direction.offset
        } completion: {
            // The card that comes next starts centred, not out where this one went.
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { cardOffset = .zero }
            apply()
        }
    }

    private func markDone(_ task: PlannerTask) {
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            task.isCompleted = true
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playCompletionFeedback()
    }

    /// Moves the task to today, into the first free time from now, with Undo.
    private func moveToToday(_ task: PlannerTask) {
        move(task, to: Date())
    }

    /// Moves the task to `day` at the first time it fits there, clear of other tasks (B14).
    private func move(_ task: PlannerTask, to day: Date) {
        let minute = task.isAllDay ? nil : FreeTime.start(for: task, on: day, among: allTasks)
        let when = minute.map { ", \(DayKeyFormatter.formatTime(minuteOfDay: $0))" } ?? ""
        UndoCenter.shared.record("Moved to \(TaskQuickActions.dayName(DayKeyFormatter.string(from: day)))\(when)", before: [task])
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            task.dayKey = DayKeyFormatter.string(from: day)
            if let minute { task.startMinuteOfDay = minute }
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playSelectionTick()
    }

    private func moveToInbox(_ task: PlannerTask) {
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            task.dayKey = nil
            task.startMinuteOfDay = nil
            task.isAllDay = false
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playSelectionTick()
    }

    private func deleteTask(_ task: PlannerTask) {
        PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) {
            modelContext.delete(task)
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playDeleteFeedback()
    }
}
