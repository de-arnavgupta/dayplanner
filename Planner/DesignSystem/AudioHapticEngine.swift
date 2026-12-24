import AVFAudio
import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class AudioHapticEngine {
    static let shared = AudioHapticEngine()

    var soundEffectsEnabled: Bool {
        didSet { UserDefaults.standard.set(soundEffectsEnabled, forKey: "soundEffectsEnabled") }
    }

    var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: "hapticsEnabled") }
    }

    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let rigidImpact = UIImpactFeedbackGenerator(style: .rigid)
    private let selectionGenerator = UISelectionFeedbackGenerator()
    private let notificationGenerator = UINotificationFeedbackGenerator()

    /// The chimes are made and played off the main thread: starting the audio engine the first
    /// time takes a quarter of a second, which froze the screen on the first chime (19 Dec 2026).
    private let chimes = ChimePlayer()

    private init() {
        self.soundEffectsEnabled = UserDefaults.standard.object(forKey: "soundEffectsEnabled") as? Bool ?? true
        self.hapticsEnabled = UserDefaults.standard.object(forKey: "hapticsEnabled") as? Bool ?? true
        prepareHaptics()
        // Ready before the first chime, without the main thread waiting for it.
        if soundEffectsEnabled { chimes.warmUp() }
    }

    func prepareHaptics() {
        lightImpact.prepare()
        mediumImpact.prepare()
        selectionGenerator.prepare()
        notificationGenerator.prepare()
    }

    func playCompletionFeedback() {
        if hapticsEnabled {
            notificationGenerator.notificationOccurred(.success)
            notificationGenerator.prepare()
        }
        if soundEffectsEnabled {
            chimes.play(.completion)
        }
    }

    func playSubtaskToggleFeedback() {
        if hapticsEnabled {
            lightImpact.impactOccurred(intensity: 0.7)
            lightImpact.prepare()
        }
        if soundEffectsEnabled {
            chimes.play(.step)
        }
    }

    /// A short, firm tap and no sound: removing something shouldn't sound like finishing it.
    func playDeleteFeedback() {
        if hapticsEnabled {
            rigidImpact.impactOccurred(intensity: 0.6)
            rigidImpact.prepare()
        }
    }

    func playSelectionTick() {
        if hapticsEnabled {
            selectionGenerator.selectionChanged()
            selectionGenerator.prepare()
        }
    }

    func playPickupFeedback() {
        if hapticsEnabled {
            mediumImpact.impactOccurred(intensity: 0.85)
            mediumImpact.prepare()
        }
    }

    /// A light tap for a task being nudged aside by a drag hovering over its time.
    func playNudgeFeedback() {
        if hapticsEnabled {
            lightImpact.impactOccurred(intensity: 0.5)
            lightImpact.prepare()
        }
    }

    func playTrashHoverWarning() {
        if hapticsEnabled {
            notificationGenerator.notificationOccurred(.warning)
            notificationGenerator.prepare()
        }
    }

    func playFocusBell() {
        if hapticsEnabled {
            notificationGenerator.notificationOccurred(.success)
        }
        if soundEffectsEnabled {
            chimes.play(.focusBell)
        }
    }
}

/// Makes and plays the app's chimes on its own queue, so nothing about sound ever waits on the
/// main thread: the audio session, the engine and each chime's samples are all made there.
private nonisolated final class ChimePlayer: @unchecked Sendable {
    enum Chime {
        case completion, step, focusBell
    }

    private let queue = DispatchQueue(label: "planner.chimes", qos: .userInitiated)
    // Touched only on `queue`.
    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var buffers: [Chime: AVAudioPCMBuffer] = [:]

    init() {
        // iOS stops the engine on its own when the audio route or format changes (headphones,
        // a call, Siri, an alarm): stop the node too, so the next chime starts both again.
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.node?.stop() }
        }
        // After the phone's media services restart, the old engine can no longer play: make a new one.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                self.node?.stop()
                self.engine?.stop()
                self.engine = nil
                self.node = nil
            }
        }
    }

    func warmUp() {
        queue.async { self.setUpIfNeeded() }
    }

    /// A chime is a nicety: when the engine cannot run (another app or a call holds the audio,
    /// or the app is coming back from the background) it is skipped, never forced. Telling the
    /// node to play on a stopped engine raises an Objective-C exception that Swift cannot catch,
    /// which closed the app on a tester's iPhone in 1.1 (12) (22 Dec 2026).
    func play(_ chime: Chime) {
        queue.async {
            self.setUpIfNeeded()
            guard let engine = self.engine, let node = self.node, let buffer = self.buffer(for: chime) else { return }
            guard self.startIfNeeded(engine) else { return }
            node.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
            if !node.isPlaying {
                node.play()
            }
        }
    }

    /// Whether the engine is running once this returns. Tries once more after making the audio
    /// session active again, since an interruption can leave it inactive.
    private func startIfNeeded(_ engine: AVAudioEngine) -> Bool {
        if engine.isRunning { return true }
        do {
            try engine.start()
        } catch {
            try? AVAudioSession.sharedInstance().setActive(true)
            try? engine.start()
        }
        return engine.isRunning
    }

    private func setUpIfNeeded() {
        guard engine == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, options: [.mixWithOthers])
            try session.setActive(true)

            let engine = AVAudioEngine()
            let node = AVAudioPlayerNode()
            engine.attach(node)

            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            engine.connect(node, to: engine.mainMixerNode, format: format)
            // Kept even when it cannot start now: each chime tries again and skips if it still can't.
            try? engine.start()

            self.engine = engine
            self.node = node
        } catch {
            // Audio fails gracefully in restricted simulator/background contexts.
        }
    }

    private func buffer(for chime: Chime) -> AVAudioPCMBuffer? {
        if let made = buffers[chime] { return made }
        let made: AVAudioPCMBuffer? = switch chime {
        case .completion: Self.makeChimeBuffer(frequencies: [783.99, 1046.50], duration: 0.22, isCompletion: true)
        case .step: Self.makeChimeBuffer(frequencies: [987.77], duration: 0.11, isCompletion: true)
        case .focusBell: Self.makeChimeBuffer(frequencies: [523.25, 659.25, 783.99], duration: 0.45, isCompletion: false)
        }
        buffers[chime] = made
        return made
    }

    private static func makeChimeBuffer(frequencies: [Double], duration: Double, isCompletion: Bool) -> AVAudioPCMBuffer? {
        let sampleRate = 44100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return nil }
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channelData = buffer.floatChannelData?[0] else { return nil }

        buffer.frameLength = frameCount
        let noteStep = isCompletion ? 0.045 : 0.08
        for frame in 0..<Int(frameCount) {
            let t = Double(frame) / sampleRate
            var sample = 0.0
            for (idx, freq) in frequencies.enumerated() {
                let noteStart = Double(idx) * noteStep
                guard t >= noteStart else { continue }
                let localT = t - noteStart
                let attack = min(1.0, localT / 0.008)
                let decay = exp(-localT * (isCompletion ? 18.0 : 8.5))
                let fundamental = sin(2.0 * .pi * freq * localT)
                let overtone = 0.22 * sin(2.0 * .pi * freq * 2.0 * localT)
                sample += (fundamental + overtone) * attack * decay
            }
            channelData[frame] = Float(sample * 0.14)
        }
        return buffer
    }
}

extension View {
    /// A system haptic that follows a value: it plays when `trigger` changes, if haptics are on in
    /// Planner's settings (the system's own haptics switch also applies). For feedback that only
    /// mirrors a state change; sounds and drag taps stay with AudioHapticEngine.
    func plannerFeedback<T: Equatable>(_ feedback: SensoryFeedback = .selection, trigger: T) -> some View {
        sensoryFeedback(feedback, trigger: trigger) { _, _ in AudioHapticEngine.shared.hapticsEnabled }
    }
}
