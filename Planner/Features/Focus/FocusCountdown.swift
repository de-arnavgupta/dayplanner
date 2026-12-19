import Foundation

/// A focus countdown kept as a deadline, not a number decremented once a second: a sleep loop
/// drifts a little every tick and stops altogether while the app is in the background, so the
/// time left was wrong after switching away. Everything is read from `endDate` at a given moment,
/// the same moment the Live Activity's own timer uses.
nonisolated struct FocusCountdown: Codable, Equatable, Sendable {
    /// When the phase ends, while running.
    private(set) var endDate: Date?
    /// What was left when paused.
    private(set) var pausedRemaining: TimeInterval?

    init(seconds: Int, startingAt now: Date) {
        endDate = now.addingTimeInterval(TimeInterval(max(0, seconds)))
        pausedRemaining = nil
    }

    var isRunning: Bool { endDate != nil }

    func remaining(at now: Date) -> TimeInterval {
        if let endDate { return max(0, endDate.timeIntervalSince(now)) }
        return pausedRemaining ?? 0
    }

    /// Whole seconds left, rounded up, so a fresh 15-minute phase reads 15:00 and 0 means done.
    func remainingSeconds(at now: Date) -> Int {
        Int(ceil(remaining(at: now) - 0.000_1))
    }

    func isFinished(at now: Date) -> Bool {
        remaining(at: now) <= 0
    }

    mutating func pause(at now: Date) {
        guard let endDate else { return }
        pausedRemaining = max(0, endDate.timeIntervalSince(now))
        self.endDate = nil
    }

    mutating func resume(at now: Date) {
        guard endDate == nil, let pausedRemaining else { return }
        endDate = now.addingTimeInterval(pausedRemaining)
        self.pausedRemaining = nil
    }
}
