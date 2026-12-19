import AppIntents
import SwiftData
import SwiftUI
import WidgetKit

// Siri and Shortcuts (section 7.15). The three that matter with the app closed come first: add a
// task by saying it, hear what is now and next, mark a task as done (Q-15.1). They run in the app's
// process, on the same saved tasks, without opening it.

// MARK: - Tasks, as the system knows them

/// A task described to the system, so Siri and Shortcuts can name it (MED-15.2).
struct TaskEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Task"
    static let defaultQuery = TaskEntityQuery()

    let id: UUID
    let title: String
    /// "Today, 20:00".
    let when: String
    let iconName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(when)", image: .init(systemName: iconName))
    }

    init(_ task: PlannerTask, now: Date = Date()) {
        id = task.id
        title = task.title
        when = TaskWhen.describe(task, now: now)
        iconName = task.iconName
    }
}

/// Today's tasks still to do, in the day's order, then the Inbox. A name is matched among them.
struct TaskEntityQuery: EntityStringQuery {
    @Dependency private var container: ModelContainer

    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [TaskEntity] {
        let tasks = (try? container.mainContext.fetch(FetchDescriptor<PlannerTask>())) ?? []
        return tasks.filter { identifiers.contains($0.id) }.map { TaskEntity($0) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [TaskEntity] {
        let wanted = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return try await suggestedEntities() }
        let found = Self.today(in: container.mainContext).filter {
            $0.title.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || wanted.range(of: $0.title, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return found.map { TaskEntity($0) }
    }

    @MainActor
    func suggestedEntities() async throws -> [TaskEntity] {
        Self.today(in: container.mainContext).map { TaskEntity($0) }
    }

    /// Today's tasks not yet done, in order of time with all-day ones first, then the Inbox.
    @MainActor
    static func today(in context: ModelContext, now: Date = Date()) -> [PlannerTask] {
        let tasks = (try? context.fetch(FetchDescriptor<PlannerTask>())) ?? []
        let key = DayKeyFormatter.string(from: now)
        let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let allDay = tasks.filter {
            $0.isAllDay && !$0.isBookendAnchor && !$0.isHiddenLocally && $0.occurs(on: now) && !$0.isCompleted(on: key)
        }
        let timed = TimelineLayoutEngine.dayBlocks(from: tasks, on: now)
            .filter { !$0.isBookendAnchor && !$0.isCompleted }
            .sorted { $0.startMinute < $1.startMinute }
            .compactMap { byID[$0.taskID] }
        let inbox = tasks.filter { $0.isInbox && !$0.isHiddenLocally && !$0.isCompleted }
        var seen = Set<UUID>()
        return (allDay + timed + inbox).filter { seen.insert($0.id).inserted }
    }
}

// MARK: - Add a task by saying it

/// "Add dentist tomorrow at 3 for 30 minutes": saved where the words say, without opening the app
/// (MED-15.1). A time puts it on the day; a day alone makes it all-day; neither, the Inbox.
struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription("Adds a task from what you say: a title, and if you like a day, a time and a length. With no day or time, it goes to the Inbox.")

    @Parameter(title: "Task", requestValueDialog: "What's the task?")
    var words: String

    @Dependency private var container: ModelContainer

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let added = Self.add(words, in: container.mainContext)
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "\(added.sentence)") {
            AddedTaskCard(added: added)
        }
    }

    struct Added {
        let title: String
        let iconName: String
        let colorToken: String
        /// "Tomorrow, 15:00 to 15:30", "Tomorrow, all day", "Inbox".
        let whereLine: String
        let sentence: String
    }

    /// Reads the words and saves the task, as the Add sheet would. Kept apart from `perform` so it
    /// can be tested.
    @MainActor
    static func add(_ words: String, in context: ModelContext, now: Date = Date()) -> Added {
        let calendar = Calendar.current
        let spoken = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let parse = TaskTitleParser.parse(spoken, spoken: true, now: now)
        var title = (parse?.cleanedTitle ?? spoken).trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces))
        if let first = title.first { title = first.uppercased() + title.dropFirst() }
        if title.isEmpty { title = "New Task" }

        let guessed = IconSuggestionEngine.suggestion(for: title) != nil
        let task = PlannerTask(
            title: title,
            iconName: guessed ? IconSuggestionEngine.suggestSymbol(for: title) : "checklist",
            category: guessed ? TaskCategory.guess(title: title) : .misc,
            durationMinutes: parse?.durationMinutes ?? AppPreferences.shared.defaultTaskMinutes
        )
        let today = calendar.startOfDay(for: now)
        let day = parse?.dayOffset.flatMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let length = task.durationMinutes
        let whereLine: String
        let sentence: String
        if let start = parse?.startMinute {
            let on = day ?? today
            task.dayKey = DayKeyFormatter.string(from: on)
            task.startMinuteOfDay = start
            task.alertOffsets = AppPreferences.shared.defaultAlertOffsets.sorted()
            task.alertAtEnd = AppPreferences.shared.defaultAlertAtEnd
            task.energyImpact = AppPreferences.shared.energyImpact(forNewTaskTitled: title)
            let name = TaskWhen.dayName(on, now: now)
            let from = DayKeyFormatter.formatTime(minuteOfDay: start)
            let to = DayKeyFormatter.formatTime(minuteOfDay: (start + length) % 1440)
            whereLine = "\(name), \(from) to \(to)"
            sentence = "Added \(title), \(Self.spokenDay(name)) at \(from), for \(DayKeyFormatter.formatDuration(minutes: length))."
        } else if let day {
            task.dayKey = DayKeyFormatter.string(from: day)
            task.isAllDay = true
            task.allDayAlertOn = true
            let name = TaskWhen.dayName(day, now: now)
            whereLine = "\(name), all day"
            sentence = "Added \(title), \(Self.spokenDay(name)), all day."
        } else {
            whereLine = "Inbox"
            sentence = "Added \(title) to the Inbox."
        }
        context.insert(task)
        try? context.save()
        return Added(title: title, iconName: task.iconName, colorToken: task.colorToken, whereLine: whereLine, sentence: sentence)
    }
}

extension AddTaskIntent {
    /// "today" and "tomorrow" mid-sentence; a weekday keeps its capital.
    static func spokenDay(_ name: String) -> String {
        name == "Today" || name == "Tomorrow" ? name.lowercased() : name
    }
}

/// The task just added: its symbol, title and where it went.
private struct AddedTaskCard: View {
    let added: AddTaskIntent.Added

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: added.iconName)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(WidgetTheme.fillUnderWhite(for: added.colorToken), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(added.title)
                    .font(.headline)
                Text(added.whereLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .modifier(SiriCardSurface())
    }
}

/// Siri's card stands on its own surface. Siri tells every card it is in light mode, even in Dark
/// Mode (Apple's FB17603899), so black text would sit on dark glass. On the system background the
/// text always reads; when Siri passes the right mode, the surface follows it.
private struct SiriCardSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            // The colour itself: Siri sets the background style to clear.
            .background(Color(uiColor: .systemBackground), in: .rect(cornerRadius: 22, style: .continuous))
            .padding(8)
    }
}

// MARK: - What's now and next

/// "Now: Laundry, until 1:19. Next: Podcast at 2:15.", with the day's dial (section 7.15).
struct NowAndNextIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Next"
    static let description = IntentDescription("Says the task under way now and the one after it, with the day's circle.")

    @Dependency private var container: ModelContainer

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let now = Date()
        let snapshot = DaySnapshot.make(in: container.mainContext, now: now)
        return .result(dialog: "\(Self.sentence(for: snapshot, at: now))") {
            WidgetDayDial(snapshot: snapshot, date: now) {
                DialCenter(snapshot: snapshot, date: now, compact: false)
            }
            .frame(width: 200, height: 200)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .modifier(SiriCardSurface())
        }
    }

    static func sentence(for snapshot: WidgetDaySnapshot, at now: Date) -> String {
        let running = snapshot.running(at: now)
        let next = snapshot.next(at: now)
        func time(_ minute: Int) -> String { DayKeyFormatter.formatTime(minuteOfDay: minute % 1440) }
        let nextLine = next.flatMap { item in item.startMinute.map { "Next: \(item.title) at \(time($0))." } }
        if let running, let start = running.startMinute {
            let nowLine = "Now: \(running.title), until \(time(start + running.durationMinutes))."
            return nextLine.map { "\(nowLine) \($0)" } ?? "\(nowLine) Nothing after it today."
        }
        if let nextLine { return "Nothing right now. \(nextLine)" }
        return "Nothing is left today."
    }
}

// MARK: - Mark a task as done

/// "Mark it done" ticks the task under way now; "Mark Laundry as done" finds it by name among
/// today's tasks and the Inbox (MED-15.2).
struct MarkTaskDoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark as Done"
    static let description = IntentDescription("Ticks off a task. With none named, the one under way now.")

    @Parameter(title: "Task")
    var task: TaskEntity?

    @Dependency private var container: ModelContainer

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(Self.markDone(task?.id, in: container.mainContext))")
    }

    @MainActor
    static func markDone(_ id: UUID?, in context: ModelContext, now: Date = Date()) -> String {
        let key = DayKeyFormatter.string(from: now)
        let snapshot = DaySnapshot.make(in: context, now: now)
        let chosen: PlannerTask?
        if let id {
            chosen = TaskCompletion.task(id, in: context)
        } else {
            // The one in Focus, else the one under way that ends soonest.
            let focused = FocusSessionStore.shared.session.map(\.taskID).flatMap { id in
                snapshot.notOver(at: now).contains { $0.id == id && !$0.isCompleted } ? id : nil
            }
            chosen = (focused ?? snapshot.running(at: now)?.id).flatMap { TaskCompletion.task($0, in: context) }
        }
        guard let chosen else { return "Nothing is under way right now." }
        let done = TaskCompletion.markDone(chosen, on: key, in: context)
        WidgetCenter.shared.reloadAllTimelines()
        guard done else { return "\(chosen.title) was already done." }
        let after = DaySnapshot.make(in: context, now: now)
        if let next = after.next(at: now), let start = next.startMinute {
            return "Done: \(chosen.title). Next: \(next.title) at \(DayKeyFormatter.formatTime(minuteOfDay: start))."
        }
        return "Done: \(chosen.title)."
    }
}

// MARK: - Shortcuts

struct PlannerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTaskIntent(),
            phrases: [
                "Add a task in \(.applicationName)",
                "Add to \(.applicationName)",
                "New task in \(.applicationName)"
            ],
            shortTitle: "Add Task",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: NowAndNextIntent(),
            phrases: [
                "What's next in \(.applicationName)",
                "What's now in \(.applicationName)",
                "What am I doing in \(.applicationName)"
            ],
            shortTitle: "What's Next",
            systemImageName: "circle.dashed"
        )
        AppShortcut(
            intent: MarkTaskDoneIntent(),
            phrases: [
                "Mark \(\.$task) as done in \(.applicationName)",
                "Mark it done in \(.applicationName)",
                "I'm done in \(.applicationName)"
            ],
            shortTitle: "Mark as Done",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: ShowTodayScheduleIntent(),
            phrases: [
                "What's left today in \(.applicationName)",
                "Show today's schedule in \(.applicationName)"
            ],
            shortTitle: "What's Left Today",
            systemImageName: "list.bullet"
        )
        AppShortcut(
            intent: OpenNewInboxTaskIntent(),
            phrases: [
                "Add to the Inbox in \(.applicationName)",
                "Capture a task in \(.applicationName)"
            ],
            shortTitle: "Add to Inbox",
            systemImageName: "tray.and.arrow.down"
        )
        AppShortcut(
            intent: StartFocusQuickIntent(),
            phrases: [
                "Focus now with \(.applicationName)",
                "Start focus in \(.applicationName)"
            ],
            shortTitle: "Focus Now",
            systemImageName: "timer"
        )
    }
}
