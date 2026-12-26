import SwiftUI

/// The tour of the app's moves, led by the guide. One guide stays on screen from the first page to
/// the last: each page tells it where to go and what to do, and between pages it leaps across to
/// where the next page needs it.
///
/// Each page shows its move once, then hands it over; the person makes the move on a made-up day,
/// and the next page opens when they have. Only the Add page's task can reach their own day, and
/// only at first launch, where the tour is given that day (`ownDay`) and is the Add page alone.
/// Replayed from Settings, it is practice, made in a throwaway store and never saved (user's
/// choice, 19 Dec 2026).
struct GuideTour: View {
    /// What the last page's button says: Start Planning in setup, Done when replayed from Settings.
    var finishTitle = "Start Planning"
    /// What the button that leaves early says.
    var leaveTitle = "Skip"
    /// The pages shown, in order: all of them from Settings, only Add at first launch.
    var pages = GuidePage.allCases
    /// Where the tour is a step of setup: which step it says it is, and the way back.
    var stepLabel: String?
    var onBack: (() -> Void)?
    /// Called when the person leaves early; without one, `onFinish` is.
    var onLeave: (() -> Void)?
    /// Called at the end.
    var onFinish: () -> Void
    private let ownDay: GuideOwnDay?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var director: GuideDirector
    @State private var page: GuidePage

    init(
        finishTitle: String = "Start Planning",
        leaveTitle: String = "Skip",
        pages: [GuidePage] = GuidePage.allCases,
        ownDay: GuideOwnDay? = nil,
        startingAt first: GuidePage? = nil,
        stepLabel: String? = nil,
        onBack: (() -> Void)? = nil,
        onLeave: (() -> Void)? = nil,
        onFinish: @escaping () -> Void
    ) {
        self.finishTitle = finishTitle
        self.leaveTitle = leaveTitle
        self.pages = pages
        self.ownDay = ownDay
        self.stepLabel = stepLabel
        self.onBack = onBack
        self.onLeave = onLeave
        self.onFinish = onFinish
        _page = State(initialValue: first ?? pages.first ?? .hello)
        _director = State(initialValue: GuideDirector(ownDay: ownDay))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                VStack(spacing: 0) {
                    Text(ownDay != nil && page == .add ? "Add your first task" : page.title)
                        .font(.largeTitle.bold())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                        .contentTransition(.opacity)
                        .accessibilityAddTraits(.isHeader)

                    ZStack {
                        pageView
                            .id(page)
                            .transition(.asymmetric(
                                insertion: .move(edge: .trailing).combined(with: .opacity),
                                removal: .move(edge: .leading).combined(with: .opacity)
                            ))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

                    // What the guide says: one line or two, and room kept for two so nothing jumps.
                    Text(director.caption)
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(PlannerTheme.inkPrimary)
                        .contentTransition(.opacity)
                        .frame(maxWidth: 330)
                        .frame(minHeight: 64, alignment: .top)
                        .padding(.horizontal, 24)
                        .animation(PlannerMotion.quick, value: director.caption)
                        .accessibilityAddTraits(.updatesFrequently)
                }

                GuideBuddy(
                    mood: director.mood,
                    look: director.look,
                    beat: director.beat,
                    lean: director.lean,
                    carried: director.carried,
                    height: director.height
                )
                .scaleEffect(director.isShown ? 1 : 0.2, anchor: .bottom)
                .opacity(director.isShown ? 1 : 0)
                .position(director.position)
                .allowsHitTesting(false)
            }
            .coordinateSpace(.named(GuideDirector.stage))
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { director.stageOrigin = $0 }
            .background(PlannerTheme.paperCanvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { action }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onBack {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            AudioHapticEngine.shared.playSelectionTick()
                            onBack()
                        } label: {
                            Label("Back", systemImage: "chevron.backward")
                        }
                    }
                }
                if let stepLabel {
                    ToolbarItem(placement: .principal) {
                        Text(stepLabel)
                            .font(.footnote.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(PlannerTheme.inkSecondary)
                    }
                }
                if page != .ready {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(leaveTitle, action: onLeave ?? onFinish)
                    }
                }
            }
        }
        .environment(director)
        // The stage has one screen and no scrolling: past this size its words no longer fit. The add
        // sheet it opens keeps the person's own size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onChange(of: typeSize, initial: true) { director.typeSize = typeSize }
        // A page's hint holds on to the page; let both go with the tour.
        .onDisappear { director.stopHints() }
        .onAppear {
            director.reduceMotion = reduceMotion
        }
        .onChange(of: reduceMotion) { director.reduceMotion = reduceMotion }
    }

    @ViewBuilder
    private var pageView: some View {
        switch page {
        case .hello: GuideHelloPage()
        case .glide: GuideGlidePage()
        case .carry: GuideCarryPage()
        case .add: GuideAddPage()
        case .tick: GuideTickPage()
        case .ready: GuideReadyPage()
        }
    }

    private var action: some View {
        Group {
            if director.isDone {
                Button(action: next) {
                    Text(page == pages.last ? finishTitle : page == .hello ? "Show Me" : "Continue")
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .nativeProminentButton(tint: GuideBuddy.skin)
            } else {
                Button {
                    director.replay?()
                } label: {
                    Text("Show Me Again")
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(director.isShowing)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .animation(PlannerMotion.quick, value: director.isDone)
    }

    private func next() {
        AudioHapticEngine.shared.playSelectionTick()
        guard let place = pages.firstIndex(of: page), pages.indices.contains(place + 1) else {
            onFinish()
            return
        }
        let following = pages[place + 1]
        director.isDone = false
        director.stopHints()
        PlannerMotion.run(PlannerMotion.gentle, reduceMotion: reduceMotion) { page = following }
    }
}

/// The person's own day at first launch: the times they set and what is already on today.
struct GuideOwnDay {
    var wakeMinute: Int
    var sleepMinute: Int
    var items: [OnboardingDayPreview.Item]

    /// Wake Up, Bedtime and what is on today, as pills that stay where they are.
    func pills(_ colorScheme: ColorScheme) -> [DayDialPill] {
        let routines = TaskCategory.routines.colorToken
        let bed = DayWindow.windDownStartMinute(wake: wakeMinute, sleep: sleepMinute)
        let ends = [("wake", wakeMinute, "sun.max.fill"), ("bed", bed, "moon.stars.fill")].map { id, start, symbol in
            pill(id, start: start, length: 30, token: routines, symbol: symbol, colorScheme)
        }
        return ends + items.map {
            pill($0.id, start: $0.start, length: $0.length, token: $0.colorToken, symbol: $0.symbol, colorScheme)
        }
    }

    private func pill(
        _ id: String, start: Int, length: Int, token: String, symbol: String, _ colorScheme: ColorScheme
    ) -> DayDialPill {
        let style = TaskColorStyle(token: token)
        return DayDialPill(
            id: id,
            startMinute: start,
            endMinute: min(1440, start + max(5, length)),
            color: style.badgeColor,
            onColor: style.onBadgeColor(colorScheme: colorScheme),
            symbol: symbol,
            state: .upcoming,
            isFixed: true
        )
    }
}

enum GuidePage: Int, CaseIterable {
    case hello, glide, carry, add, tick, ready

    var title: String {
        switch self {
        case .hello: "Learn the moves"
        case .glide: "Move a task"
        case .carry: "Move it to another day"
        case .add: "Add a task"
        case .tick: "Tick it off"
        case .ready: "You’re ready"
        }
    }
}

/// Moves the guide about the tour's stage. A page asks it to go somewhere and waits until it is
/// there; the walk is a run of hops, each moving it one step while it is off the ground, so it
/// is never seen to slide.
@MainActor @Observable
final class GuideDirector {
    /// The coordinate space every place given to the guide is in: the whole tour.
    static let stage = "guideStage"

    var position: CGPoint = .zero
    var mood: GuideBuddy.Mood = .idle
    var look: CGSize = .zero
    var lean: Double = 0
    var beat = GuideBuddy.Beat()
    var carried: GuideBuddy.Carried?
    var height: CGFloat = 46
    var isShown = false
    /// The person's own day, at first launch: the Add page draws it, and saves its task to it.
    let ownDay: GuideOwnDay?
    var keepsAddedTask: Bool { ownDay != nil }

    init(ownDay: GuideOwnDay? = nil) {
        self.ownDay = ownDay
    }

    /// Where the stage is on screen, to turn a finger's place on screen into a place on it.
    var stageOrigin: CGPoint = .zero
    var reduceMotion = false

    /// The person's own text size, for what opens over the stage.
    var typeSize = DynamicTypeSize.large

    /// What the guide says on this page.
    var caption = ""
    /// The page's move has been made, so the tour may go on.
    var isDone = false
    /// The guide is showing the move, and Show Me Again would only start it over.
    var isShowing = false
    /// Shows the page's move again.
    var replay: (() -> Void)?

    func onStage(_ global: CGPoint) -> CGPoint {
        CGPoint(x: global.x - stageOrigin.x, y: global.y - stageOrigin.y)
    }

    /// Comes into view at a place: it pops up out of the ground there.
    func appear(at point: CGPoint, height: CGFloat) async {
        guard !isShown else {
            await leap(to: point, height: height)
            return
        }
        position = point
        self.height = height
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.5, bounce: 0.45)) { isShown = true }
        beat = GuideBuddy.Beat(kind: .jump, count: beat.count + 1)
        await pause(0.45)
    }

    /// One hop: it crouches, and moves to the place while it is in the air.
    func hop(to point: CGPoint, kind: GuideBuddy.Beat.Kind = .hop) async {
        guard !Task.isCancelled else { return }
        let dx = point.x - position.x
        let dy = point.y - position.y
        let distance = hypot(dx, dy)
        if distance > 1 {
            look = CGSize(width: dx / distance * 0.9, height: dy / distance * 0.5)
            withAnimation(.spring(duration: 0.3)) { lean = Double(dx / distance) * (kind == .leap ? 10 : 7) }
        }
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.2)) { position = point }
            await pause(0.2)
            return
        }
        beat = GuideBuddy.Beat(kind: kind, count: beat.count + 1)
        withAnimation(.easeInOut(duration: GuideBuddy.airtime(kind)).delay(GuideBuddy.crouch)) { position = point }
        await pause(GuideBuddy.duration(kind))
    }

    /// Walks in a straight line, a hop at a time.
    func walk(to point: CGPoint, stride: CGFloat = 30) async {
        let steps = max(1, Int((hypot(point.x - position.x, point.y - position.y) / stride).rounded(.up)))
        let from = position
        let points = (1...steps).map { step in
            let share = CGFloat(step) / CGFloat(steps)
            return CGPoint(x: from.x + (point.x - from.x) * share, y: from.y + (point.y - from.y) * share)
        }
        await walk(through: points)
    }

    /// Walks from one place to the next, a hop to each.
    func walk(through points: [CGPoint]) async {
        if reduceMotion, let last = points.last {
            await hop(to: last)
        } else {
            for point in points {
                await hop(to: point)
                if Task.isCancelled { break }
            }
        }
        stand()
    }

    /// One long leap to somewhere else, growing or shrinking to a new size on the way.
    func leap(to point: CGPoint, height: CGFloat? = nil) async {
        if let height, height != self.height {
            withAnimation(.smooth(duration: GuideBuddy.duration(.leap))) { self.height = height }
        }
        await hop(to: point, kind: .leap)
        stand()
    }

    /// Stops leaning, and looks out at the person.
    func stand() {
        withAnimation(.spring(duration: 0.35)) { lean = 0 }
        look = .zero
    }

    func cheer(times: Int = 2) async {
        mood = .cheering
        look = .zero
        AudioHapticEngine.shared.playCompletionFeedback()
        for _ in 0..<times {
            guard !Task.isCancelled else { return }
            beat = GuideBuddy.Beat(kind: .jump, count: beat.count + 1)
            await pause(GuideBuddy.duration(.jump) + 0.18)
        }
    }

    // MARK: The hint after a quiet spell

    /// A page's hint: the guide looks at what to touch and the thing nudges, once, briefly.
    private var hint: (@MainActor () async -> Void)?
    private var hintsGiven = 0
    private var quiet: Task<Void, Never>?

    /// The page has handed the move over. If nothing is touched for a while, the hint plays: after
    /// 8 seconds, and once more 12 seconds after that, and then not again on this page.
    func awaitTurn(hint: @escaping @MainActor () async -> Void) {
        self.hint = hint
        hintsGiven = 0
        listen()
    }

    /// The person touched the move's piece. While they hold it there is no hint; when they let
    /// go, the quiet spell starts over.
    func stirred(holding: Bool = false) {
        quiet?.cancel()
        if !holding { listen() }
    }

    /// No more hints on this page: it is done, being shown again, or gone.
    func stopHints() {
        quiet?.cancel()
        quiet = nil
        hint = nil
    }

    private func listen() {
        quiet?.cancel()
        guard hint != nil, hintsGiven < 2, !isDone else { return }
        let wait = hintsGiven == 0 ? 8.0 : 12.0
        quiet = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled, !self.isDone, !self.isShowing, let hint = self.hint else { return }
            self.hintsGiven += 1
            await hint()
            guard !Task.isCancelled else { return }
            self.listen()
        }
    }

    /// Turns to look at a place and gives a small hop on the spot, to draw the eye there.
    func attend(to point: CGPoint) async {
        let dx = point.x - position.x
        let dy = point.y - position.y
        let distance = max(hypot(dx, dy), 1)
        mood = .watching
        look = CGSize(width: dx / distance * 0.9, height: dy / distance * 0.6)
        if !reduceMotion {
            withAnimation(.spring(duration: 0.3)) { lean = Double(dx / distance) * 5 }
            beat = GuideBuddy.Beat(kind: .hop, count: beat.count + 1)
        }
        await pause(GuideBuddy.duration(.hop) + 0.1)
        withAnimation(.spring(duration: 0.35)) { lean = 0 }
    }

    /// Says the reminder, and reads it out when VoiceOver is on.
    func remind(_ text: String) {
        caption = text
        AccessibilityNotification.Announcement(text).post()
    }

    /// Waits for a page that has just come in to be laid out where it will stay, so that the
    /// places it gives are the final ones.
    func settleLayout() async {
        await pause(0.35)
    }

    func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

/// The day dial as the guide sees it: where its middle is on the stage, and where the guide
/// stands to be beside a place on it.
struct GuideDialSpot: Equatable {
    var center: CGPoint
    var diameter: CGFloat
    var scale: CGFloat { diameter / 260 }

    /// The radii the dial draws at, for a dial 260 points across (see `DayDial`).
    static let lineRadius: CGFloat = 97
    static let outerLaneRadius: CGFloat = 121

    func point(at degrees: Double, radius: CGFloat) -> CGPoint {
        let angle = degrees * .pi / 180
        return CGPoint(x: center.x + radius * sin(angle), y: center.y - radius * cos(angle))
    }

    /// Where the guide stands beside a place on the circle: against the pills on the line, or
    /// just outside the outer lane while it carries one there, as a held pill rides. Further out
    /// at the top and bottom, where it stands on or hangs under the circle, than at the sides.
    func standing(at degrees: Double, guideHeight: CGFloat = 46, carrying: Bool = false) -> CGPoint {
        let angle = degrees * .pi / 180
        let edge = (carrying ? Self.outerLaneRadius + 10 : Self.lineRadius + 14) * scale
        let size = guideHeight / 46
        return point(at: degrees, radius: edge + abs(cos(angle)) * 30 * size + abs(sin(angle)) * 25 * size)
    }

    /// The places the guide hops through on its way round the circle, one about every 12 degrees.
    func path(from start: Double, to end: Double, carrying: Bool = false) -> [CGPoint] {
        let steps = max(1, Int((abs(end - start) / 12).rounded(.up)))
        return (1...steps).map { step in
            standing(at: start + (end - start) * Double(step) / Double(steps), carrying: carrying)
        }
    }

    /// The angle, clockwise from the top, of a place on the stage.
    func degrees(of point: CGPoint) -> Double {
        var degrees = atan2(point.x - center.x, center.y - point.y) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        return degrees
    }

    func distance(to point: CGPoint) -> CGFloat {
        hypot(point.x - center.x, point.y - center.y)
    }
}

extension DayDialPill {
    /// Where a pill is drawn on the guide's dial among the others, in degrees clockwise from the
    /// top. The guide always shows the 24-hour face; a short task is drawn wider than its time, so
    /// this comes from the dial's own layout rather than from the clock.
    static func degrees(of id: String, among pills: [DayDialPill]) -> (from: Double, to: Double, middle: Double) {
        let layout = DayDialLayout(tasks: pills.map {
            DayDialLayout.Task(id: $0.id, start: Double($0.startMinute), end: Double(max($0.endMinute, $0.startMinute + 1)))
        }, face: .day24)
        let piece = layout.pieces(on: layout.resting()).first { $0.id == id }
        let from = piece?.from ?? 0
        let to = piece?.to ?? 0
        return (from, to, (from + to) / 2)
    }

    /// The minute of the day at an angle on the dial these pills are drawn on.
    static func minute(atDegrees degrees: Double, among pills: [DayDialPill]) -> Double {
        DayDialLayout(tasks: pills.map {
            DayDialLayout.Task(id: $0.id, start: Double($0.startMinute), end: Double(max($0.endMinute, $0.startMinute + 1)))
        }, face: .day24).resting().minute(at: degrees)
    }
}
