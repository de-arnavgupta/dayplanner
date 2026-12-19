import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The Focus session outside the app: the task as the open arch the Focus screen draws, filled as
/// far as the work has gone, the time left, what comes next, and Pause and Done. On the system's
/// own glass, with colour only on the arch, so it reads on any wallpaper (section 13).
struct FocusLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            FocusActivityLockScreen(context: context)
                // The Lock Screen gives a Live Activity a fixed height: text grows, up to where it fits.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            let accent = WidgetTheme.badgeColor(for: context.attributes.colorToken)
            let reading = FocusActivityReading(context: context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    FocusActivityArch(context: context, showsSymbol: true)
                        .frame(width: 48, height: 48)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    FocusActivityNumber(context: context, font: .title2)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(reading.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(context.attributes.taskTitle)
                            .font(.headline)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if let next = reading.next {
                            Text(next)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        FocusActivityButtons(context: context)
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                FocusActivityArch(context: context, showsSymbol: false)
                    .frame(width: 22, height: 22)
            } compactTrailing: {
                FocusActivityNumber(context: context, font: .footnote)
                    .frame(maxWidth: 48)
                    .foregroundStyle(accent)
            } minimal: {
                FocusActivityArch(context: context, showsSymbol: false)
                    .frame(width: 22, height: 22)
            }
            .keylineTint(accent)
        }
    }
}

/// The words, read from the state the same way everywhere.
private struct FocusActivityReading {
    let label: String
    let caption: String
    let next: String?
    let isTimeUp: Bool

    init(context: ActivityViewContext<FocusActivityAttributes>) {
        let state = context.state
        isTimeUp = state.isTimeUp || context.isStale
        var label = isTimeUp ? "Time's Up" : state.isPaused ? "Paused" : state.isBreakPhase ? "Break" : "Focusing"
        if let end = context.attributes.endMinute, !isTimeUp {
            label += " · until \(WidgetTheme.formatTime(minute: end))"
        }
        self.label = label
        caption = state.isBreakPhase ? "of break left" : state.isRound ? "left in round" : "left"
        if let title = state.nextTitle, let start = state.nextStartMinute {
            next = "Next: \(title) at \(WidgetTheme.formatTime(minute: start))"
        } else {
            next = nil
        }
    }
}

private struct FocusActivityLockScreen: View {
    let context: ActivityViewContext<FocusActivityAttributes>

    var body: some View {
        let reading = FocusActivityReading(context: context)
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                FocusActivityArch(context: context, showsSymbol: true)
                    .frame(width: 54, height: 54)

                VStack(alignment: .leading, spacing: 2) {
                    Text(reading.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(context.attributes.taskTitle)
                        .font(.headline)
                        .lineLimit(1)
                    if let next = reading.next {
                        Text(next)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 0) {
                    FocusActivityNumber(context: context, font: .title2)
                    if !reading.isTimeUp {
                        Text(reading.caption)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            FocusActivityButtons(context: context)
        }
        .padding(16)
    }
}

/// The time left: counting down while it runs, still while paused, nothing once the task's time
/// is up.
private struct FocusActivityNumber: View {
    let context: ActivityViewContext<FocusActivityAttributes>
    let font: Font

    var body: some View {
        let state = context.state
        Group {
            if state.isTimeUp || context.isStale {
                Text("0:00")
            } else if state.isPaused {
                Text(Self.formatted(state.pausedRemainingSeconds))
                    .foregroundStyle(.secondary)
            } else {
                Text(timerInterval: state.timerInterval, countsDown: true)
            }
        }
        .font(font.weight(.semibold))
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: 96, alignment: .trailing)
    }

    static func formatted(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        let hours = seconds / 3600
        let minutes = seconds / 60 % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds % 60)
            : String(format: "%d:%02d", minutes, seconds % 60)
    }
}

/// Pause or Resume, and Done; once the task's time is up, only Done.
private struct FocusActivityButtons: View {
    let context: ActivityViewContext<FocusActivityAttributes>

    var body: some View {
        let state = context.state
        let accent = WidgetTheme.badgeColor(for: context.attributes.colorToken)
        HStack(spacing: 10) {
            if !(state.isTimeUp || context.isStale) {
                Button(intent: PauseFocusActivityIntent()) {
                    Label(state.isPaused ? "Resume" : "Pause", systemImage: state.isPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .tint(.secondary)
            }
            Button(intent: CompleteFocusActivityIntent()) {
                Label("Done", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .tint(accent)
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }
}

/// The task as an open arch, three quarters of a circle with the gap at the bottom, as on the
/// Focus screen. Only the system's own progress views move between updates, so the arch is the
/// system ring turned to start at the lower left and masked to the arch: while the work runs, the
/// ring is given a span a third longer than the task, so the task's end lands at the arch's end.
private struct FocusActivityArch: View {
    let context: ActivityViewContext<FocusActivityAttributes>
    let showsSymbol: Bool

    var body: some View {
        let state = context.state
        let accent = WidgetTheme.badgeColor(for: context.attributes.colorToken)
        ZStack {
            Group {
                if let span = state.taskInterval, !state.isPaused, !(state.isTimeUp || context.isStale) {
                    let length = span.upperBound.timeIntervalSince(span.lowerBound)
                    ProgressView(
                        timerInterval: span.lowerBound...span.lowerBound.addingTimeInterval(length / 0.75),
                        countsDown: false
                    ) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                } else {
                    ProgressView(value: (state.isTimeUp || context.isStale ? 1 : state.fraction) * 0.75)
                }
            }
            .progressViewStyle(.circular)
            .tint(accent)
            .rotationEffect(.degrees(225))
            .mask(ArchWedge())

            if showsSymbol {
                Image(systemName: state.isBreakPhase ? "cup.and.saucer.fill" : context.attributes.iconName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(accent)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int((state.fraction * 100).rounded())) percent of \(context.attributes.taskTitle) done")
    }
}

/// The part of the square the arch shows: everything but a quarter wedge at the bottom.
private struct ArchWedge: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: center)
        path.addArc(
            center: center,
            radius: max(rect.width, rect.height),
            startAngle: .degrees(135),
            endAngle: .degrees(405),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}
