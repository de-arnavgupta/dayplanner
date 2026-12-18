import AppIntents
import SwiftUI
import WidgetKit

struct PlannerTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetDaySnapshot
    let hasLiveSnapshot: Bool
}

struct PlannerSnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlannerTimelineEntry {
        PlannerTimelineEntry(date: Date(), snapshot: .preview, hasLiveSnapshot: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (PlannerTimelineEntry) -> Void) {
        if context.isPreview {
            completion(PlannerTimelineEntry(date: Date(), snapshot: .preview, hasLiveSnapshot: true))
        } else if let live = WidgetSnapshotStore.loadLive() {
            completion(PlannerTimelineEntry(date: Date(), snapshot: live, hasLiveSnapshot: true))
        } else {
            completion(PlannerTimelineEntry(date: Date(), snapshot: .empty, hasLiveSnapshot: false))
        }
    }

    /// One entry now and one at every start and end left today, so a task leaves the widget when it
    /// ends, and at midnight the day's list goes. The app sends a new timeline whenever it saves.
    func getTimeline(in context: Context, completion: @escaping (Timeline<PlannerTimelineEntry>) -> Void) {
        let live = WidgetSnapshotStore.loadLive()
        let snapshot = live ?? .empty
        let now = Date()
        let dates = [now] + snapshot.changeTimes(after: now).prefix(60)
        let entries = dates.map { PlannerTimelineEntry(date: $0, snapshot: snapshot, hasLiveSnapshot: live != nil) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct TimelineWidget: Widget {
    let kind = "PlannerTimelineWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PlannerSnapshotProvider()) { entry in
            TimelineWidgetView(entry: entry)
                .containerBackground(WidgetTheme.paperCanvas, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("The tasks still ahead today, and ticking them off.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TimelineWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var typeSize
    let entry: PlannerTimelineEntry

    /// As many rows as fit the family at this text size, with the header and the widget's margins:
    /// three in a medium widget pushed the header into the corner (B30).
    private var limit: Int {
        let large = typeSize >= .xxLarge
        switch family {
        case .systemLarge: return large ? 3 : 5
        case .systemMedium: return large ? 1 : 2
        default: return typeSize >= .xLarge ? 1 : 2
        }
    }

    var body: some View {
        let upcoming = entry.snapshot.upcoming(at: entry.date)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Up next")
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .foregroundStyle(WidgetTheme.inkSecondary)
                Spacer()
                Text(entry.date.formatted(.dateTime.weekday(.abbreviated).day()))
                    .font(.system(.caption2, design: .rounded, weight: .semibold))
                    .foregroundStyle(WidgetTheme.inkSecondary)
            }

            if !entry.hasLiveSnapshot {
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(WidgetTheme.badgeColor(for: "sage"))
                    Text("Open the app to sync")
                        .font(.system(.footnote, design: .rounded, weight: .semibold))
                        .foregroundStyle(WidgetTheme.inkPrimary)
                }
                Spacer()
            } else if upcoming.isEmpty {
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(WidgetTheme.badgeColor(for: "sage"))
                    Text("Nothing left today")
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(WidgetTheme.inkPrimary)
                }
                Spacer()
            } else {
                ForEach(upcoming.prefix(limit)) { item in
                    let color = WidgetTheme.badgeColor(for: item.colorToken)
                    HStack(spacing: 9) {
                        Circle()
                            .fill(WidgetTheme.fillUnderWhite(for: item.colorToken))
                            .frame(width: 26, height: 26)
                            .overlay {
                                Image(systemName: item.iconName)
                                    .font(.system(.caption2, weight: .semibold))
                                    .foregroundStyle(.white)
                            }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(.footnote, design: .rounded, weight: .semibold))
                                .foregroundStyle(WidgetTheme.inkPrimary)
                                .lineLimit(1)
                            if let start = item.startMinute {
                                Text("\(WidgetTheme.formatTime(minute: start)), \(WidgetTheme.formatDuration(minutes: item.durationMinutes))")
                                    .font(.system(.caption, design: .rounded, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(WidgetTheme.inkSecondary)
                            }
                        }

                        Spacer(minLength: 2)

                        if family != .systemSmall {
                            Button(intent: ToggleWidgetTaskCompletionIntent(taskID: item.id)) {
                                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.system(.body, weight: .semibold))
                                    .foregroundStyle(WidgetTheme.text(for: item.colorToken))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(color.opacity(0.14), in: .rect(cornerRadius: 12, style: .continuous))
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct SingleTaskWidget: Widget {
    let kind = "PlannerSingleTaskWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PlannerSnapshotProvider()) { entry in
            SingleTaskWidgetView(entry: entry)
                .containerBackground(WidgetTheme.paperCanvas, for: .widget)
        }
        .configurationDisplayName("Now")
        .description("The task under way, or the next one.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct SingleTaskWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PlannerTimelineEntry

    var body: some View {
        let nextItem = entry.snapshot.upcoming(at: entry.date).first

        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: nextItem?.iconName ?? "checkmark")
                    .font(.system(.body, weight: .semibold))
            }
        case .accessoryInline:
            if let item = nextItem, let start = item.startMinute {
                Label("\(item.title), \(WidgetTheme.formatTime(minute: start))", systemImage: item.iconName)
            } else {
                Label("Nothing left today", systemImage: "checkmark.circle")
            }
        case .accessoryRectangular:
            if let item = nextItem {
                VStack(alignment: .leading, spacing: 2) {
                    Label(item.title, systemImage: item.iconName)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .lineLimit(1)
                    if let start = item.startMinute {
                        Text("\(WidgetTheme.formatTime(minute: start)), \(WidgetTheme.formatDuration(minutes: item.durationMinutes))")
                            .font(.system(.caption, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Label("Nothing left today", systemImage: "checkmark.circle")
                    .font(.system(.footnote, design: .rounded, weight: .medium))
            }
        default:
            if let item = nextItem {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Circle()
                            .fill(WidgetTheme.fillUnderWhite(for: item.colorToken))
                            .frame(width: 34, height: 34)
                            .overlay {
                                Image(systemName: item.iconName)
                                    .font(.system(.subheadline, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        Spacer()
                        Button(intent: ToggleWidgetTaskCompletionIntent(taskID: item.id)) {
                            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.system(.title3))
                                .foregroundStyle(WidgetTheme.text(for: item.colorToken))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Text(item.title)
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(WidgetTheme.inkPrimary)
                        .lineLimit(2)

                    if let start = item.startMinute {
                        Text("\(WidgetTheme.formatTime(minute: start)), \(WidgetTheme.formatDuration(minutes: item.durationMinutes))")
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.text(for: item.colorToken))
                    }
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(.title2))
                        .foregroundStyle(WidgetTheme.text(for: "sage"))
                    Text("Nothing left today")
                        .font(.system(.footnote, design: .rounded, weight: .semibold))
                        .foregroundStyle(WidgetTheme.inkSecondary)
                }
            }
        }
    }
}

struct InboxWidget: Widget {
    let kind = "PlannerInboxWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PlannerSnapshotProvider()) { entry in
            InboxWidgetView(entry: entry)
                .containerBackground(WidgetTheme.paperCanvas, for: .widget)
        }
        .configurationDisplayName("Inbox")
        .description("The tasks waiting in Inbox, and ticking them off.")
        .supportedFamilies([.systemMedium])
    }
}

struct InboxWidgetView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let entry: PlannerTimelineEntry

    var body: some View {
        let items = entry.snapshot.inboxItems.filter { !$0.isCompleted }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Inbox", systemImage: "tray.fill")
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .foregroundStyle(WidgetTheme.inkSecondary)
                Spacer()
                Text("\(items.count) waiting")
                    .font(.system(.caption2, design: .rounded, weight: .semibold))
                    .foregroundStyle(WidgetTheme.inkSecondary)
            }

            if !entry.hasLiveSnapshot {
                Spacer()
                Text("Open the app to sync Inbox")
                    .font(.system(.footnote, design: .rounded, weight: .semibold))
                    .foregroundStyle(WidgetTheme.inkSecondary)
                Spacer()
            } else if items.isEmpty {
                Spacer()
                Text("Nothing waiting")
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(WidgetTheme.inkSecondary)
                Spacer()
            } else {
                ForEach(items.prefix(typeSize >= .xxLarge ? 2 : 3)) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.iconName)
                            .font(.system(.caption, weight: .semibold))
                            .foregroundStyle(WidgetTheme.text(for: item.colorToken))
                        Text(item.title)
                            .font(.system(.footnote, design: .rounded, weight: .medium))
                            .foregroundStyle(WidgetTheme.inkPrimary)
                            .lineLimit(1)
                        Spacer()
                        Button(intent: ToggleWidgetTaskCompletionIntent(taskID: item.id)) {
                            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.system(.body))
                                .foregroundStyle(WidgetTheme.text(for: item.colorToken))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}
