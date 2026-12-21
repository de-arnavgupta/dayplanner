import Foundation
import Observation

/// Keeps what the timing engine has learned of the person: what they said activities take, the
/// times they gave tasks, and the patterns found in those. It is a file of its own beside the
/// saved tasks, so no task gains a field, and deleting the file forgets everything.
/// It is observable, so the list of what was learned in Settings redraws when something is removed.
@Observable
final class TaskTimingStore {
    static let shared = TaskTimingStore(url: defaultURL, learnsAway: true)

    private(set) var memory: TaskTiming.Memory
    /// Goes up with every change, so what was worked out from the memory can be told to be stale.
    private(set) var revision = 0
    @ObservationIgnored private var url: URL?
    /// The weekly look at the record is done away from the screen, and taken up when it is ready.
    @ObservationIgnored private let learnsAway: Bool
    @ObservationIgnored private var isLearning = false

    /// With no `url` nothing is read and nothing is kept.
    init(memory: TaskTiming.Memory = TaskTiming.Memory(), url: URL? = nil, learnsAway: Bool = false) {
        self.url = url
        self.learnsAway = learnsAway
        if let url, let data = try? Data(contentsOf: url), let kept = try? JSONDecoder().decode(TaskTiming.Memory.self, from: data) {
            self.memory = kept
        } else {
            self.memory = memory
        }
    }

    func change(_ body: (inout TaskTiming.Memory) -> Void) {
        body(&memory)
        revision += 1
        save()
    }

    /// Once a week, learns from the weeks that are over. Looking for patterns takes a moment, so
    /// the app's own store does it away from the screen: the suggestion being made now uses what
    /// was known before, and the next one uses what was found.
    func learnIfDue(through week: Int) {
        guard !memory.episodes.isEmpty, (memory.learnedThrough ?? Int.min) < week, !isLearning else { return }
        guard learnsAway else {
            change { $0.learn(through: week) }
            return
        }
        isLearning = true
        let record = memory
        Task.detached(priority: .utility) { [weak self] in
            let lesson = record.lesson(through: week)
            await self?.finishLearning(lesson)
        }
    }

    private func finishLearning(_ lesson: TaskTiming.Lesson?) {
        isLearning = false
        if let lesson { change { $0.adopt(lesson) } }
    }

    /// For a demo run or a rehearsal: starts from `memory`, reads nothing real and keeps nothing.
    func useScratch(_ memory: TaskTiming.Memory = TaskTiming.Memory()) {
        url = nil
        self.memory = memory
        revision += 1
    }

    private func save() {
        guard let url, let data = try? JSONEncoder().encode(memory) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private static var defaultURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("TaskTiming.json")
    }
}
