import SwiftData
import SwiftUI

struct AllDayStripView<MenuItems: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let date: Date
    let allDayTasks: [PlannerTask]
    let dragCoordinator: SpatialDragCoordinator
    /// Only the day on screen says where its strip is: a neighbour kept ready beside it does not.
    var isCurrent = true
    let onTapTask: (PlannerTask) -> Void
    let onToggleComplete: (PlannerTask) -> Void
    let onDropComplete: ((ActiveDragPayload, DragDropTarget)) -> Void
    /// The same moves a row's touch-and-hold menu offers.
    @ViewBuilder let menuItems: (PlannerTask) -> MenuItems

    @Environment(\.colorScheme) private var colorScheme
    /// Where the strip is, kept so it can be told again when its day is swiped to.
    @State private var frame = CGRect.zero
    private var preferences: AppPreferences { .shared }

    var body: some View {
        let isDropTargeted = dragCoordinator.currentTarget == .allDay
        let accent = TaskColorStyle(token: preferences.defaultColorToken).badgeColor
        let dayKey = DayKeyFormatter.string(from: date)

        // The band keeps the height of a row of chips on every day, with or without all-day
        // tasks, so the circle beneath stays at one height as you go from day to day. An unseen
        // chip sets it, so it matches at every text size.
        ZStack(alignment: .leading) {
            heightOfAChip.hidden()

            if !allDayTasks.isEmpty || isDropTargeted || dragCoordinator.isDragging {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("All-day")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            // A label in the strip's margin: the chips beside it keep growing.
                            .railTextSize()
                            .padding(.trailing, 2)

                        ForEach(allDayTasks) { task in
                            let style = TaskColorStyle(token: task.colorToken)
                            let completed = task.isCompleted(on: dayKey)

                            HStack(spacing: 7) {
                                Image(systemName: task.iconName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(style.badgeColor)

                                Text(task.title)
                                    .plannerText(.caption, weight: .semibold)
                                    .foregroundStyle(completed ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                                    .strikethrough(completed, color: PlannerTheme.inkSecondary)
                                    .lineLimit(1)

                                Button {
                                    onToggleComplete(task)
                                } label: {
                                    Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(completed ? style.badgeColor : PlannerTheme.inkTertiary)
                                        // A 44pt touch area without making the chip any taller.
                                        .contentShape(.circle.inset(by: -12))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                style.cardBackground(colorScheme: colorScheme, isCompleted: completed),
                                in: .capsule
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(style.cardBorder(colorScheme: colorScheme, isCompleted: completed), lineWidth: 1)
                            )
                            .onTapGesture {
                                onTapTask(task)
                            }
                            .gesture(
                                LongPressGesture(minimumDuration: 0.22)
                                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                                    .onChanged { value in
                                        if case .second(true, let drag) = value, let drag {
                                            if !dragCoordinator.isDragging {
                                                // A hold that stays still is the menu's: the chip is
                                                // picked up only once the finger moves.
                                                guard hypot(drag.translation.width, drag.translation.height) > 4 else { return }
                                                dragCoordinator.beginTaskDrag(task: task, at: drag.location)
                                            } else {
                                                dragCoordinator.updateDrag(to: drag.location, onSwitchDay: { _ in }, onOpenInbox: {})
                                            }
                                        }
                                    }
                                    .onEnded { value in
                                        if case .second(true, _) = value, let res = dragCoordinator.endDrag() {
                                            onDropComplete(res)
                                        } else {
                                            dragCoordinator.cancelDrag()
                                        }
                                    }
                            )
                            // Touch and hold, still: the row's moves. Move the finger instead and
                            // the chip is carried, as the system does with a lifted item.
                            .contextMenu { menuItems(task) }
                            // VoiceOver hears one chip: its name, that it is all day and whether it
                            // is done. A double-tap opens it; the tick and the moves are actions.
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(task.title)
                            .accessibilityValue(completed ? "All day, done" : "All day")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { onTapTask(task) }
                            .accessibilityActions {
                                Button(completed ? "Mark incomplete" : "Mark complete") {
                                    onToggleComplete(task)
                                }
                                menuItems(task)
                            }
                        }

                        if isDropTargeted {
                            HStack(spacing: 5) {
                                Image(systemName: "plus.circle.dashed")
                                Text("Drop for All-Day")
                                    .plannerText(.caption, weight: .semibold)
                            }
                            .foregroundStyle(accent.readable())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(accent.opacity(0.14), in: .capsule)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
                }
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isDropTargeted ? accent : Color.clear, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .padding(.horizontal, 12)
                )
            }
        }
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: isDropTargeted)
        .animation(reduceMotion ? nil : PlannerMotion.quick, value: allDayTasks.count)
        .background {
            Color.clear.onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { newFrame in
                frame = newFrame
                if isCurrent { dragCoordinator.allDayZoneFrame = newFrame }
            }
        }
        .onChange(of: isCurrent) {
            if isCurrent { dragCoordinator.allDayZoneFrame = frame }
        }
    }

    /// A chip like the ones above, laid out but never shown.
    private var heightOfAChip: some View {
        HStack(spacing: 7) {
            Image(systemName: "circle").font(.caption.weight(.semibold))
            Text("All-day").plannerText(.caption, weight: .semibold)
            Image(systemName: "circle").font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .padding(.vertical, 6)
        .accessibilityHidden(true)
    }
}
