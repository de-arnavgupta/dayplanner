import SwiftData
import SwiftUI

struct CatchUpSheetView: View {
    let selectedTargetDate: Date

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query(sort: \PlannerTask.createdAt) private var allTasks: [PlannerTask]

    @State private var cardOffset: CGSize = .zero
    @State private var customRescheduleDate = Date()
    @State private var showDatePicker = false
    @State private var pendingDeleteTask: PlannerTask?

    /// Tasks move to the day the timeline is showing, so name that day rather than always "Today".
    private var targetDayName: String {
        Calendar.current.isDateInToday(selectedTargetDate)
            ? "Today"
            : selectedTargetDate.formatted(.dateTime.weekday(.wide))
    }

    private var pendingTasks: [PlannerTask] {
        TimelineLayoutEngine.pastIncompleteTasks(from: allTasks)
    }

    var body: some View {
        let accent = TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor

        NavigationStack {
            VStack(spacing: 20) {
                if let current = pendingTasks.first {
                    Text("^[\(pendingTasks.count) task](inflect: true) to catch up on")
                        .slotwiseText(.subheadline, weight: .medium)
                        .foregroundStyle(SlotwiseTheme.inkSecondary)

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
                                        SlotwiseMotion.run(SlotwiseMotion.bouncy, reduceMotion: reduceMotion) {
                                            cardOffset = .zero
                                        }
                                    }
                                }
                        )

                    Text("Swipe right for \(targetDayName) · Swipe left for Inbox")
                        .slotwiseText(.caption)
                        .foregroundStyle(SlotwiseTheme.inkTertiary)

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
                            actionButton(title: "Pick Day", icon: "calendar.badge.plus", color: TaskPaletteColor.lavender.baseColor) {
                                showDatePicker = true
                            }
                        }
                        Button(role: .destructive) {
                            pendingDeleteTask = current
                        } label: {
                            Text("Let It Go (Delete)")
                                .slotwiseText(.subheadline, weight: .semibold)
                                .foregroundStyle(SlotwiseTheme.destructiveRed)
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
                                current.dayKey = DayKeyFormatter.string(from: customRescheduleDate)
                                try? modelContext.save()
                                showDatePicker = false
                                AudioHapticEngine.shared.playCompletionFeedback()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                        }
                        .padding(14)
                        .background(SlotwiseTheme.elevatedSurface, in: .rect(cornerRadius: 18, style: .continuous))
                        .padding(.horizontal, 20)
                    }
                } else {
                    Spacer()
                    Image(systemName: "sparkles")
                        .font(.system(size: 52))
                        .foregroundStyle(accent)
                    Text("All caught up!")
                        .slotwiseText(.title2, weight: .bold)
                        .foregroundStyle(SlotwiseTheme.inkPrimary)
                    Text("Every missed block has found a home. Enjoy your fresh slate.")
                        .slotwiseText(.subheadline)
                        .foregroundStyle(SlotwiseTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Spacer()
                    Button("Back to Timeline") {
                        dismiss()
                    }
                    .slotwiseText(.headline, weight: .semibold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(accent, in: .rect(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 24)
                }

                Spacer(minLength: 8)
            }
            .padding(.top, 12)
            .background(SlotwiseTheme.paperCanvas.ignoresSafeArea())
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
                .slotwiseText(.title2, weight: .bold)
                .foregroundStyle(SlotwiseTheme.inkPrimary)
                .multilineTextAlignment(.center)

            if let dayKey = task.dayKey, let oldDate = DayKeyFormatter.date(from: dayKey) {
                Text("Planned for \(oldDate.formatted(date: .abbreviated, time: .omitted)) · \(DayKeyFormatter.formatDuration(minutes: task.durationMinutes))")
                    .slotwiseText(.subheadline, monospacedDigits: true)
                    .foregroundStyle(SlotwiseTheme.inkSecondary)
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
                .slotwiseText(.subheadline, weight: .semibold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                // Deepened just enough for the white label to read on sage, sky and the rest.
                .background(color.readable(against: .white), in: .rect(cornerRadius: 14, style: .continuous))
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
        withAnimation(SlotwiseMotion.snappy, completionCriteria: .logicallyComplete) {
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
        SlotwiseMotion.run(SlotwiseMotion.snappy, reduceMotion: reduceMotion) {
            task.isCompleted = true
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playCompletionFeedback()
    }

    /// Moves the task to the day the timeline is showing (today, unless another day is open).
    private func moveToToday(_ task: PlannerTask) {
        SlotwiseMotion.run(SlotwiseMotion.snappy, reduceMotion: reduceMotion) {
            task.dayKey = DayKeyFormatter.string(from: selectedTargetDate)
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playSelectionTick()
    }

    private func moveToInbox(_ task: PlannerTask) {
        SlotwiseMotion.run(SlotwiseMotion.snappy, reduceMotion: reduceMotion) {
            task.dayKey = nil
            task.startMinuteOfDay = nil
            task.isAllDay = false
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playSelectionTick()
    }

    private func deleteTask(_ task: PlannerTask) {
        SlotwiseMotion.run(SlotwiseMotion.snappy, reduceMotion: reduceMotion) {
            modelContext.delete(task)
            try? modelContext.save()
        }
        AudioHapticEngine.shared.playDeleteFeedback()
    }
}
