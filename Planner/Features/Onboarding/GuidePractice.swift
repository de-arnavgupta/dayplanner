import SwiftUI

/// A practice page: the guide shows a move on a made-up day once, then watches the person make it
/// themselves, and cheers when they do. This one teaches the glide, the dial's main move.
///
/// Nothing here touches the person's tasks: the day is three made-up pills held in this view.
struct GuideGlidePractice: View {
    /// Called when the person has made the move, or chose to skip it.
    var onFinish: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private enum Phase: Equatable {
        case showing, yourTurn, holding, tooShort, done
    }

    @State private var walkStart = Self.walkStartAtFirst
    @State private var phase: Phase = .showing
    @State private var mood: GuideBuddy.Mood = .idle
    @State private var look: CGSize = .zero
    @State private var beat = GuideBuddy.Beat()
    /// Where the guide stands, in degrees clockwise from the top of the dial.
    @State private var guideDegrees: Double = 180
    /// The copy of the walk the guide carries round while it shows the move.
    @State private var ghostShift: Double = 0
    @State private var ghostShown = false
    @State private var showing: Task<Void, Never>?

    private static let walkStartAtFirst = 840
    private static let walkLength = 60
    private static let wake = 420
    private static let sleep = 1380
    private static let diameter: CGFloat = 280
    private static var scale: CGFloat { diameter / 260 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("Move a task")
                    .font(.largeTitle.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)

                Spacer(minLength: 12)

                ZStack {
                    DayDial(
                        pills: pills,
                        wakeMinute: Self.wake,
                        sleepMinute: Self.sleep,
                        diameter: Self.diameter,
                        onMove: moved,
                        onHold: held
                    ) { move in
                        VStack(spacing: 2) {
                            Text(move != nil ? "Move to" : "Walk")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(PlannerTheme.inkSecondary)
                            Text(DayKeyFormatter.formatTime(minuteOfDay: move?.startMinute ?? walkStart))
                                .font(.title3.weight(.semibold))
                                .monospacedDigit()
                        }
                    }

                    if ghostShown {
                        ghost
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }

                    GuideBuddy(mood: mood, look: look, beat: beat, height: 46)
                        .modifier(GuidePlace(degrees: guideDegrees, radius: guideRadius(at: guideDegrees, carrying: mood == .carrying)))
                        .allowsHitTesting(false)
                }
                .frame(width: Self.diameter + 110, height: Self.diameter + 110)

                Spacer(minLength: 12)

                Text(caption)
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(PlannerTheme.inkPrimary)
                    .contentTransition(.opacity)
                    .frame(maxWidth: 320)
                    .frame(minHeight: 84, alignment: .top)
                    .padding(.horizontal, 24)
                    .animation(PlannerMotion.quick, value: caption)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Group {
                    if phase == .done {
                        Button(action: onFinish) {
                            Text("Continue")
                                .font(.headline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .nativeProminentButton(tint: Color(hex: "6FB28A"))
                    } else {
                        Button(action: showAgain) {
                            Text("Show Me Again")
                                .font(.headline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(phase == .showing)
                    }
                }
                .controlSize(.large)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Skip", action: onFinish)
                }
            }
        }
        .onAppear { show(after: 0.7) }
        .onDisappear { showing?.cancel() }
    }

    // MARK: The made-up day

    private var walkPill: DayDialPill {
        DayDialPill(
            id: "walk",
            startMinute: walkStart,
            endMinute: walkStart + Self.walkLength,
            color: TaskColorStyle(token: TaskPaletteColor.sky.rawValue).badgeColor,
            onColor: TaskColorStyle(token: TaskPaletteColor.sky.rawValue).onBadgeColor(colorScheme: colorScheme),
            symbol: "figure.walk",
            // In color, as a task that is under way: a done one shows a tick instead of its
            // symbol when Differentiate Without Color is on.
            state: .running(fraction: 1)
        )
    }

    private var pills: [DayDialPill] {
        [
            DayDialPill(id: "breakfast", startMinute: 480, endMinute: 510, color: .gray, symbol: "cup.and.saucer.fill", state: .upcoming),
            walkPill,
            DayDialPill(id: "read", startMinute: 1260, endMinute: 1320, color: .gray, symbol: "book.fill", state: .upcoming),
        ]
    }

    /// Where the walk is drawn, in degrees clockwise from the top: the dial squeezes empty hours,
    /// so this comes from its own layout rather than from the clock.
    private func walkDegrees(startingAt start: Int) -> (from: Double, to: Double) {
        var all = pills
        if let index = all.firstIndex(where: { $0.id == "walk" }) {
            all[index].startMinute = start
            all[index].endMinute = start + Self.walkLength
        }
        let layout = DayDialLayout(tasks: all.map {
            DayDialLayout.Task(id: $0.id, start: Double($0.startMinute), end: Double($0.endMinute))
        })
        let piece = layout.pieces(on: layout.resting()).first { $0.id == "walk" }
        return (piece?.from ?? 0, piece?.to ?? 0)
    }

    private var ghost: some View {
        let place = walkDegrees(startingAt: walkStart)
        let mid = (place.from + place.to) / 2 + ghostShift
        let half = (place.to - place.from) / 2
        let radius = 121 * Self.scale
        return ZStack {
            GuideArc(from: mid - half, to: mid + half, radius: radius)
                .stroke(walkPill.color, style: StrokeStyle(lineWidth: 18 * Self.scale, lineCap: .round))
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            Image(systemName: "figure.walk")
                .font(.system(size: 11 * Self.scale, weight: .bold))
                .foregroundStyle(walkPill.onColor)
                .modifier(GuidePlace(degrees: mid, radius: radius))
        }
        .frame(width: Self.diameter, height: Self.diameter)
    }

    /// How far from the middle the guide stands: against the pills on the line, or just outside
    /// the outer lane while it carries one there, as a held pill rides. Further at the top and
    /// bottom, where it stands on or hangs under the circle, than at the sides.
    private func guideRadius(at degrees: Double, carrying: Bool) -> CGFloat {
        let angle = degrees * .pi / 180
        let edge = (carrying ? 121 + 10 : 97 + 14) * Self.scale
        return edge + abs(cos(angle)) * 30 + abs(sin(angle)) * 25
    }

    // MARK: What the guide does

    private var caption: String {
        switch phase {
        case .showing: "Hold a task, then glide it round the circle to a new time."
        case .yourTurn: "Your turn. Hold the walk, then glide it to the evening."
        case .holding: "Now glide it round, and let go."
        case .tooShort: "A little further round. Try the evening."
        case .done: "That’s it. Any task moves the same way."
        }
    }

    /// The guide looks in towards the middle of the dial from where it stands.
    private func lookInwards(from degrees: Double) -> CGSize {
        let angle = degrees * .pi / 180
        return CGSize(width: -sin(angle) * 0.8, height: cos(angle) * 0.6)
    }

    private func walk(to degrees: Double, seconds: Double) async {
        let hops = max(1, Int((seconds / 0.36).rounded()))
        let moving = Animation.easeInOut(duration: reduceMotion ? 0.2 : seconds)
        withAnimation(moving) { guideDegrees = degrees }
        for _ in 0..<hops {
            beat = GuideBuddy.Beat(kind: .hop, count: beat.count + 1)
            try? await Task.sleep(for: .seconds(seconds / Double(hops)))
            if Task.isCancelled { return }
        }
    }

    private func show(after delay: Double) {
        showing?.cancel()
        showing = Task { @MainActor in
            phase = .showing
            let place = walkDegrees(startingAt: walkStart)
            let start = (place.from + place.to) / 2
            let shift = 64.0

            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            // To the walk, and a look at it.
            await walk(to: start, seconds: abs(guideDegrees - start) > 2 ? 0.9 : 0.01)
            guard !Task.isCancelled else { return }
            mood = .watching
            look = lookInwards(from: start)
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }

            // It picks up a copy and carries it round.
            ghostShift = 0
            withAnimation(PlannerMotion.quick) { ghostShown = true; mood = .carrying }
            AudioHapticEngine.shared.playPickupFeedback()
            try? await Task.sleep(for: .seconds(0.35))
            guard !Task.isCancelled else { return }
            look = CGSize(width: 0.9, height: 0)
            withAnimation(.easeInOut(duration: reduceMotion ? 0.2 : 1.6)) { ghostShift = shift }
            await walk(to: start + shift, seconds: 1.6)
            guard !Task.isCancelled else { return }

            // Sets it down, and hands the move over.
            withAnimation(PlannerMotion.gentle) { ghostShown = false; mood = .idle; look = .zero }
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled else { return }
            look = lookInwards(from: start + shift)
            await walk(to: start, seconds: 1.0)
            guard !Task.isCancelled else { return }
            look = .zero
            phase = .yourTurn
        }
    }

    private func showAgain() {
        walkStart = Self.walkStartAtFirst
        show(after: 0.2)
    }

    private func held(_ isHolding: Bool) {
        if isHolding {
            showing?.cancel()
            withAnimation(PlannerMotion.quick) { ghostShown = false }
            phase = .holding
            mood = .watching
            look = lookInwards(from: guideDegrees)
        } else if phase == .holding {
            // Let go without moving it.
            phase = .yourTurn
            mood = .idle
            look = .zero
        }
    }

    private func moved(_ id: String, to start: Int) {
        guard id == "walk" else { return }
        PlannerMotion.run(PlannerMotion.settle, reduceMotion: reduceMotion) { walkStart = start }
        let farEnough = abs(start - Self.walkStartAtFirst) >= 120
        Task { @MainActor in
            let place = walkDegrees(startingAt: start)
            let target = (place.from + place.to) / 2
            mood = .idle
            look = lookInwards(from: target)
            await walk(to: target, seconds: 0.8)
            if farEnough {
                phase = .done
                mood = .cheering
                look = .zero
                AudioHapticEngine.shared.playCompletionFeedback()
                beat = GuideBuddy.Beat(kind: .jump, count: beat.count + 1)
                try? await Task.sleep(for: .seconds(0.55))
                beat = GuideBuddy.Beat(kind: .jump, count: beat.count + 1)
            } else {
                phase = .tooShort
                look = .zero
            }
        }
    }
}

/// A stretch of a circle, in degrees clockwise from the top.
private struct GuideArc: Shape {
    var from: Double
    var to: Double
    var radius: CGFloat

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(from, to) }
        set { from = newValue.first; to = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard to > from else { return path }
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: radius,
            startAngle: .degrees(from - 90),
            endAngle: .degrees(to - 90),
            clockwise: false
        )
        return path
    }
}

/// Moves a view from the middle out to a place round it. Between two places it goes round the
/// circle, not straight across it.
private struct GuidePlace: GeometryEffect {
    var degrees: Double
    var radius: CGFloat

    var animatableData: AnimatablePair<Double, CGFloat> {
        get { AnimatablePair(degrees, radius) }
        set { degrees = newValue.first; radius = newValue.second }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let angle = degrees / 180 * .pi
        return ProjectionTransform(CGAffineTransform(translationX: radius * sin(angle), y: -radius * cos(angle)))
    }
}

#Preview {
    GuideGlidePractice()
}
