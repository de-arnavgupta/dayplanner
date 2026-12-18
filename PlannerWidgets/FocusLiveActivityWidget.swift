import ActivityKit
import SwiftUI
import WidgetKit

struct FocusLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            let accent = WidgetTheme.badgeColor(for: context.attributes.colorToken)
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Circle()
                        .fill(WidgetTheme.fillUnderWhite(for: context.attributes.colorToken))
                        .frame(width: 40, height: 40)
                        .overlay {
                            Image(systemName: context.state.isBreakPhase ? "cup.and.saucer.fill" : context.attributes.iconName)
                                .font(.system(.callout, weight: .semibold))
                                .foregroundStyle(.white)
                        }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.isBreakPhase ? "Break" : "Focusing")
                            .font(.system(.caption, design: .rounded, weight: .bold))
                            .foregroundStyle(WidgetTheme.text(for: context.attributes.colorToken))
                        Text(context.attributes.taskTitle)
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .foregroundStyle(WidgetTheme.inkPrimary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if context.state.isPaused {
                        Text(pausedText(seconds: context.state.pausedRemainingSeconds))
                            .font(.system(.body, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.inkSecondary)
                    } else {
                        Text(timerInterval: context.state.timerInterval, countsDown: true)
                            .font(.system(.title3, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.inkPrimary)
                    }
                }

                if !context.state.isPaused {
                    ProgressView(timerInterval: context.state.timerInterval, countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(accent)
                }
            }
            .padding(16)
            // The Lock Screen gives a Live Activity a fixed height: text grows, up to where it fits.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .activityBackgroundTint(WidgetTheme.paperCanvas)
            .activitySystemActionForegroundColor(accent)
        } dynamicIsland: { context in
            let accent = WidgetTheme.badgeColor(for: context.attributes.colorToken)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Circle()
                        .fill(WidgetTheme.fillUnderWhite(for: context.attributes.colorToken))
                        .frame(width: 34, height: 34)
                        .overlay {
                            Image(systemName: context.state.isBreakPhase ? "cup.and.saucer.fill" : context.attributes.iconName)
                                .font(.system(.subheadline, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.taskTitle)
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.isPaused {
                        Text("Paused")
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(timerInterval: context.state.timerInterval, countsDown: true)
                            .font(.system(.callout, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(accent)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.state.isPaused {
                        ProgressView(timerInterval: context.state.timerInterval, countsDown: true) {
                            EmptyView()
                        } currentValueLabel: {
                            EmptyView()
                        }
                        .tint(accent)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.isBreakPhase ? "cup.and.saucer.fill" : context.attributes.iconName)
                    .foregroundStyle(accent)
            } compactTrailing: {
                if context.state.isPaused {
                    Image(systemName: "pause.fill")
                        .foregroundStyle(.secondary)
                } else {
                    Text(timerInterval: context.state.timerInterval, countsDown: true)
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                        .frame(maxWidth: 46)
                }
            } minimal: {
                Image(systemName: context.attributes.iconName)
                    .foregroundStyle(accent)
            }
        }
    }

    private func pausedText(seconds: Int) -> String {
        String(format: "%02d:%02d", max(0, seconds) / 60, max(0, seconds) % 60)
    }
}
