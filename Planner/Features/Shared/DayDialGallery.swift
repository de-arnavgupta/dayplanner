#if DEBUG
import SwiftUI

/// A day made up to try the dial on: the quiet, the full and the awkward. The tests lay every one
/// of them out and check it, and `DayDialGallery` draws them all on one screen to be looked at.
struct DayDialScenario: Identifiable {
    let name: String
    /// Each task's start in minutes after midnight, and its length in minutes.
    let tasks: [(start: Int, length: Int)]
    var wake = 420
    var sleep = 1380
    /// The time it is taken to be, which decides what is gray and what is in color.
    var now = 810

    var id: String { name }

    init(_ name: String, _ tasks: [(Int, Int)], wake: Int = 420, sleep: Int = 1380, now: Int = 810) {
        self.name = name
        self.tasks = tasks.map { (start: $0.0, length: $0.1) }
        self.wake = wake
        self.sleep = sleep
        self.now = now
    }

    /// The tasks as the dial's layout takes them. A task that runs past midnight stops there.
    var layoutTasks: [DayDialLayout.Task] {
        tasks.enumerated().map { index, task in
            DayDialLayout.Task(
                id: "\(index)",
                start: Double(task.start),
                end: Double(min(1440, task.start + max(1, task.length)))
            )
        }
    }

    private static func row(from start: Int, every step: Int, count: Int, length: Int) -> [(Int, Int)] {
        (0..<count).map { (start + $0 * step, length) }
    }

    static let all: [DayDialScenario] = [
        DayDialScenario("Nothing planned", []),
        DayDialScenario("One task", [(600, 60)]),
        DayDialScenario("One 5-minute task", [(600, 5)]),
        DayDialScenario("One task, all day", [(0, 1440)]),
        DayDialScenario("First and last minutes", [(0, 15), (1425, 15)]),
        DayDialScenario("Runs past midnight", [(1410, 90)]),
        DayDialScenario("Two that meet", [(600, 30), (630, 30)]),
        DayDialScenario("Six 5-minute tasks in a row", row(from: 540, every: 5, count: 6, length: 5)),
        DayDialScenario("Two at the same time", [(600, 30), (600, 30)]),
        DayDialScenario("Three at the same time", [(600, 30), (600, 30), (600, 30)]),
        DayDialScenario("Four at the same time", row(from: 600, every: 0, count: 4, length: 30)),
        DayDialScenario("Six at the same time", row(from: 600, every: 0, count: 6, length: 15)),
        DayDialScenario("Ten at the same time", row(from: 900, every: 0, count: 10, length: 20)),
        DayDialScenario(
            "A long task with four inside",
            [(390, 30), (750, 45), (960, 90), (975, 15), (975, 15), (990, 15), (1005, 15), (1080, 60), (1200, 5), (1290, 30), (1380, 30)],
            wake: 390,
            now: 1000
        ),
        DayDialScenario("A chain of overlaps", [(540, 60), (570, 60), (600, 60), (630, 60), (660, 60)]),
        DayDialScenario("Nested three deep", [(540, 180), (570, 90), (600, 30)]),
        DayDialScenario("One starts inside, ends after", [(540, 60), (590, 20), (615, 45)]),
        DayDialScenario("Short task over the end of a long one", [(480, 240), (715, 10)]),
        DayDialScenario("Quiet day", [(720, 45), (1200, 60)]),
        DayDialScenario("Medium day", [(540, 90), (630, 30), (720, 45), (1170, 30), (1200, 60)]),
        DayDialScenario(
            "Busy day",
            [(495, 20), (540, 90), (630, 30), (665, 15), (720, 45), (780, 45), (840, 180), (1035, 60), (1110, 30), (1170, 30), (1215, 20), (1245, 15), (1275, 30)]
        ),
        DayDialScenario(
            "Very busy, with overlaps",
            [(495, 20), (515, 5), (520, 5), (540, 90), (630, 30), (665, 15), (665, 15), (665, 15), (665, 15), (720, 45), (780, 45),
             (840, 180), (870, 45), (990, 60), (1035, 60), (1110, 30), (1170, 30), (1215, 20), (1245, 15), (1275, 30)]
        ),
        DayDialScenario("Every half hour, 7 to 23", row(from: 420, every: 30, count: 32, length: 30)),
        DayDialScenario("Every quarter hour, 7 to 23", row(from: 420, every: 15, count: 64, length: 15)),
        DayDialScenario("Tasks in the night", [(120, 30), (180, 15), (600, 60)]),
        DayDialScenario("Awake through the night", [(60, 60), (900, 30), (1320, 45)], wake: 840, sleep: 360, now: 1330),
        DayDialScenario("Overlap as the day ends", [(1380, 60), (1410, 30), (1420, 20)], now: 1415),
        DayDialScenario("Overlap as the day starts", [(0, 60), (0, 15), (10, 20)], now: 12),
        DayDialScenario("Everything is over", [(540, 60), (630, 30), (720, 45)], now: 1300),
        DayDialScenario("Nothing has started", [(540, 60), (630, 30), (720, 45)], now: 300)
    ]
}

/// Every made-up day on one screen (`-demoDialGallery`), each on a small dial with its name. It is
/// for looking at how the dial takes the awkward days; the app's users never see it.
struct DayDialGallery: View {
    @Environment(\.colorScheme) private var colorScheme

    private static let symbols = [
        "laptopcomputer", "fork.knife", "figure.walk", "book.fill", "phone.fill", "cart.fill",
        "dumbbell.fill", "envelope.fill", "person.2.fill", "pencil"
    ]
    private static let colors: [TaskPaletteColor] = [.lavender, .peach, .sage, .sky, .coral, .butter, .clay, .plum]

    private func pills(for scenario: DayDialScenario) -> [DayDialPill] {
        scenario.tasks.enumerated().map { index, task in
            let style = TaskColorStyle(token: Self.colors[index % Self.colors.count].rawValue)
            let end = min(1440, task.start + max(1, task.length))
            let state: DayDialPill.State =
                scenario.now >= end ? (index % 3 == 2 ? .missed : .done)
                : scenario.now > task.start ? .running(fraction: Double(scenario.now - task.start) / Double(end - task.start))
                : .upcoming
            return DayDialPill(
                id: "\(index)",
                startMinute: task.start,
                endMinute: end,
                color: style.badgeColor,
                onColor: style.onBadgeColor(colorScheme: colorScheme),
                symbol: Self.symbols[index % Self.symbols.count],
                state: state
            )
        }
    }

    /// All of them, or with `-demoDialGalleryPage 2` only the second six, and so on: a page fits
    /// one screen, so it can be photographed without scrolling.
    private var shown: [DayDialScenario] {
        let page = UserDefaults.standard.integer(forKey: "demoDialGalleryPage")
        guard page > 0 else { return DayDialScenario.all }
        return Array(DayDialScenario.all.dropFirst((page - 1) * 6).prefix(6))
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 18) {
                ForEach(shown) { scenario in
                    VStack(spacing: 6) {
                        DayDial(
                            pills: pills(for: scenario),
                            wakeMinute: scenario.wake,
                            sleepMinute: scenario.sleep,
                            diameter: 172,
                            onMove: { _, _ in }
                        ) { move in
                            Text(move.map { DayKeyFormatter.formatTime(minuteOfDay: $0.startMinute) } ?? "\(scenario.tasks.count)")
                                .font(.footnote.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(PlannerTheme.inkSecondary)
                        }

                        Text(scenario.name)
                            .font(.caption)
                            .foregroundStyle(PlannerTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                            .frame(height: 32, alignment: .top)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(.systemGroupedBackground))
    }
}
#endif
