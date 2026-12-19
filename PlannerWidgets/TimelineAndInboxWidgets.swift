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
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("Your day as a circle: what's on now, what's next, and ticking tasks off.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        // The dial reaches nearer the edge than text may; the rows keep the system margins.
        .contentMarginsDisabled()
    }
}

/// Every size answers "what now, what next" first, and every size carries the dial (Q-13.1).
struct TimelineWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.widgetContentMargins) private var margins
    let entry: PlannerTimelineEntry

    /// The room kept round the dial: a little less than the system's margin for text.
    private var dialInset: CGFloat { max(6, margins.top - 8) }

    private var snapshot: WidgetDaySnapshot { entry.snapshot }

    var body: some View {
        if !entry.hasLiveSnapshot {
            ContentMessage(text: "Open the app to see your day", systemImage: "circle.dashed")
                .padding(margins)
        } else {
            switch family {
            case .systemSmall: small
            case .systemMedium: medium
            default: large
            }
        }
    }

    // MARK: Sizes

    /// The dial, with now or next in its middle. A tap opens that task.
    private var small: some View {
        WidgetDayDial(snapshot: snapshot, date: entry.date) {
            DialCenter(snapshot: snapshot, date: entry.date, compact: true)
        }
        .padding(dialInset)
        .widgetURL(WidgetLink.task((snapshot.running(at: entry.date) ?? snapshot.next(at: entry.date))?.id))
    }

    /// The dial on the left; now and the next two on the right, each with its tick.
    private var medium: some View {
        HStack(spacing: 14) {
            WidgetDayDial(snapshot: snapshot, date: entry.date) {
                DialCenter(snapshot: snapshot, date: entry.date, compact: true)
            }
            .aspectRatio(1, contentMode: .fit)
            .padding(dialInset)

            rows(limit: typeSize >= .xxLarge ? 2 : 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.vertical, margins.top)
                .padding(.trailing, margins.trailing)
        }
    }

    /// The dial on top, the rest of the day beneath. With little left, the dial takes the room.
    private var large: some View {
        VStack(spacing: 10) {
            WidgetDayDial(snapshot: snapshot, date: entry.date) {
                DialCenter(snapshot: snapshot, date: entry.date, compact: false)
            }
            .frame(maxHeight: .infinity)
            .padding([.horizontal, .top], dialInset)

            rows(limit: typeSize >= .xxLarge ? 3 : 4)
                .padding([.horizontal, .bottom], margins.leading)
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func rows(limit: Int) -> some View {
        let items = Array(snapshot.notOver(at: entry.date).prefix(limit))
        if items.isEmpty {
            Text("Nothing left today")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    TaskRow(item: item, date: entry.date)
                    if item.id != items.last?.id {
                        Divider().padding(.leading, 30)
                    }
                }
            }
        }
    }
}

/// "Now", the title and "until 17:30"; or "Next" and "at 18:00"; or Free.
private struct DialCenter: View {
    let snapshot: WidgetDaySnapshot
    let date: Date
    let compact: Bool

    var body: some View {
        let running = snapshot.running(at: date)
        let next = snapshot.next(at: date)
        let shown = running ?? next
        let left = snapshot.notOver(at: date).filter { !$0.isCompleted }.count

        VStack(spacing: 1) {
            Text(running != nil ? "Now" : next != nil ? "Next" : "Free")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if let shown, let start = shown.startMinute {
                Text(shown.title)
                    .font((compact ? Font.footnote : .subheadline).weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)
                Text(running != nil
                     ? "until \(WidgetTheme.formatTime(minute: (start + shown.durationMinutes) % 1440))"
                     : "at \(WidgetTheme.formatTime(minute: start))")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Text(left == 0 ? "All done" : "\(left) left")
                    .font(.footnote.weight(.semibold))
            }
        }
        .lineLimit(1)
    }
}

/// A task: its symbol, title and time, opening it on a tap; the tick beside it, 44 points to
/// touch, which stays ticked until the task ends (MIN-13.4, MIN-13.5).
private struct TaskRow: View {
    let item: WidgetTaskItem
    let date: Date

    var body: some View {
        let minute = WidgetDaySnapshot.minute(of: date)
        let start = item.startMinute ?? 0
        let isNow = start <= minute && !item.isCompleted

        HStack(spacing: 8) {
            Link(destination: WidgetLink.task(item.id) ?? WidgetLink.today) {
                HStack(spacing: 8) {
                    Image(systemName: item.iconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WidgetTheme.text(for: item.colorToken))
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title)
                            .font(.footnote.weight(.semibold))
                            .strikethrough(item.isCompleted)
                            .foregroundStyle(item.isCompleted ? .secondary : .primary)
                            .lineLimit(1)
                        Text(isNow
                             ? "Until \(WidgetTheme.formatTime(minute: (start + item.durationMinutes) % 1440))"
                             : WidgetTheme.formatTime(minute: start))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }

            Button(intent: ToggleWidgetTaskCompletionIntent(taskID: item.id)) {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isCompleted ? WidgetTheme.text(for: item.colorToken) : Color(uiColor: .tertiaryLabel))
                    .frame(width: 32, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isCompleted ? "Mark \(item.title) not done" : "Mark \(item.title) done")
        }
        .frame(maxHeight: 40)
    }
}

private struct ContentMessage: View {
    let text: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }
}

/// Links from a widget into the app: a task opens to read.
enum WidgetLink {
    static let today = URL(string: "dayplanner://today")!

    static func task(_ id: UUID?) -> URL? {
        id.flatMap { URL(string: "dayplanner://task/\($0.uuidString)") }
    }
}

struct SingleTaskWidget: Widget {
    let kind = "PlannerSingleTaskWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PlannerSnapshotProvider()) { entry in
            SingleTaskWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Now")
        .description("On the Lock Screen: the task under way and how far through it you are, or the next one.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

/// The Lock Screen: the task under way, with its time running; when free, what comes next.
struct SingleTaskWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PlannerTimelineEntry

    var body: some View {
        let snapshot = entry.snapshot
        let running = snapshot.running(at: entry.date)
        let next = snapshot.next(at: entry.date)

        Group {
            switch family {
            case .accessoryCircular: circular(running: running, next: next)
            case .accessoryInline: inline(running: running, next: next)
            default: rectangular(running: running, next: next)
            }
        }
        .widgetURL(WidgetLink.task((running ?? next)?.id))
    }

    /// The running task's arc, filling as it goes, around its symbol; when free, the next start.
    @ViewBuilder
    private func circular(running: WidgetTaskItem?, next: WidgetTaskItem?) -> some View {
        if let running, let span = span(of: running) {
            // The ring alone, with the words laid over it in the full width: the ring's own
            // middle is too narrow for a running timer, and clipped its first digit.
            ZStack {
                ProgressView(timerInterval: span, countsDown: false) {
                    Text(running.title)
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.circular)
                .widgetAccentable()
                VStack(spacing: 0) {
                    Image(systemName: running.iconName)
                        .font(.caption2.weight(.semibold))
                    Text(timerInterval: span, countsDown: true)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 6)
            }
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: next?.iconName ?? "checkmark")
                        .font(.footnote.weight(.semibold))
                    if let start = next?.startMinute {
                        Text(WidgetTheme.formatTime(minute: start))
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.7)
                    }
                }
                .padding(4)
            }
        }
    }

    /// Title, "until 17:30" and a thin line filling as it goes; or "Next" and the start.
    @ViewBuilder
    private func rectangular(running: WidgetTaskItem?, next: WidgetTaskItem?) -> some View {
        if let running, let span = span(of: running), let start = running.startMinute {
            VStack(alignment: .leading, spacing: 2) {
                Label(running.title, systemImage: running.iconName)
                    .font(.headline)
                    .lineLimit(1)
                Text("until \(WidgetTheme.formatTime(minute: (start + running.durationMinutes) % 1440))")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                ProgressView(timerInterval: span, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.linear)
                .widgetAccentable()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let next, let start = next.startMinute {
            VStack(alignment: .leading, spacing: 2) {
                Text("Next")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Label(next.title, systemImage: next.iconName)
                    .font(.headline)
                    .lineLimit(1)
                Text("at \(WidgetTheme.formatTime(minute: start))")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Label("Nothing left today", systemImage: "checkmark.circle")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// "Write report until 17:30", or "Gym at 18:00".
    @ViewBuilder
    private func inline(running: WidgetTaskItem?, next: WidgetTaskItem?) -> some View {
        if let running, let start = running.startMinute {
            Label("\(running.title) until \(WidgetTheme.formatTime(minute: (start + running.durationMinutes) % 1440))", systemImage: running.iconName)
        } else if let next, let start = next.startMinute {
            Label("\(next.title) at \(WidgetTheme.formatTime(minute: start))", systemImage: next.iconName)
        } else {
            Label("Nothing left today", systemImage: "checkmark.circle")
        }
    }

    /// When a task runs today, as dates.
    private func span(of item: WidgetTaskItem) -> ClosedRange<Date>? {
        guard let start = item.startMinute else { return nil }
        let day = Calendar.current.startOfDay(for: entry.date)
        guard let begin = Calendar.current.date(byAdding: .minute, value: start, to: day),
              let end = Calendar.current.date(byAdding: .minute, value: start + max(1, item.durationMinutes), to: day) else { return nil }
        return begin...end
    }
}

struct InboxWidget: Widget {
    let kind = "PlannerInboxWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PlannerSnapshotProvider()) { entry in
            InboxWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Inbox")
        .description("The tasks waiting in Inbox, and ticking them off.")
        .supportedFamilies([.systemMedium])
    }
}

struct InboxWidgetView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.widgetContentMargins) private var margins
    let entry: PlannerTimelineEntry

    /// The room kept round the dial: a little less than the system's margin for text.
    private var dialInset: CGFloat { max(6, margins.top - 8) }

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
