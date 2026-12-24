import SwiftData
import SwiftUI

// The tour's pages. Each shows its move once with the guide, then hands it over: the person
// makes the move on a made-up day, and the guide cheers when they have. The day is three made-up
// pills held in the page. Only the task named on the Add page can reach the person's own day, and
// only at first launch.

/// The made-up day every page is drawn on.
enum GuideSample {
    static let wake = 420
    static let sleep = 1380
    static let walkStart = 840

    static func pill(
        _ id: String,
        start: Int,
        length: Int,
        color: TaskPaletteColor,
        symbol: String,
        lit: Bool,
        colorScheme: ColorScheme
    ) -> DayDialPill {
        let style = TaskColorStyle(token: color.rawValue)
        return DayDialPill(
            id: id,
            startMinute: start,
            endMinute: start + length,
            color: style.badgeColor,
            onColor: style.onBadgeColor(colorScheme: colorScheme),
            symbol: symbol,
            // In color, as a task under way: a done one shows a tick in place of its symbol when
            // Differentiate Without Color is on, and the symbol is what the guide talks about.
            state: lit ? .running(fraction: 1) : .upcoming
        )
    }

    static func breakfast(lit: Bool = false, _ colorScheme: ColorScheme) -> DayDialPill {
        pill("breakfast", start: 480, length: 30, color: .butter, symbol: "cup.and.saucer.fill", lit: lit, colorScheme: colorScheme)
    }

    static func walk(at start: Int = walkStart, lit: Bool = true, _ colorScheme: ColorScheme) -> DayDialPill {
        pill("walk", start: start, length: 60, color: .sky, symbol: "figure.walk", lit: lit, colorScheme: colorScheme)
    }

    static func reading(_ colorScheme: ColorScheme) -> DayDialPill {
        pill("read", start: 1260, length: 60, color: .lavender, symbol: "book.fill", lit: false, colorScheme: colorScheme)
    }

    static var walkColor: Color { TaskColorStyle(token: TaskPaletteColor.sky.rawValue).badgeColor }

    /// What the middle of the dial says.
    static func center(_ title: String, minute: Int) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PlannerTheme.inkSecondary)
            Text(DayKeyFormatter.formatTime(minuteOfDay: minute))
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
    }
}

/// Watches where a page's piece is on the stage.
private extension View {
    func onStageFrame(_ action: @escaping (CGRect) -> Void) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(GuideDirector.stage)) } action: { action($0) }
    }
}

// MARK: - Hello

struct GuideHelloPage: View {
    @Environment(GuideDirector.self) private var director
    @State private var frame: CGRect = .zero
    @State private var showing: Task<Void, Never>?

    var body: some View {
        Color.clear
            .onStageFrame { frame = $0 }
            .onAppear(perform: start)
            .onDisappear { showing?.cancel() }
    }

    private func start() {
        director.replay = nil
        director.isDone = false
        director.caption = "Four moves run your whole day. Watch each one, then try it yourself."
        showing = Task { @MainActor in
            await director.settleLayout()
            await director.appear(at: CGPoint(x: frame.midX, y: frame.midY + 20), height: 92)
            director.mood = .waving
            director.isDone = true
            await director.pause(2.2)
            guard !Task.isCancelled else { return }
            director.mood = .idle
        }
    }
}

// MARK: - Glide

struct GuideGlidePage: View {
    @Environment(GuideDirector.self) private var director
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var walkStart = GuideSample.walkStart
    @State private var dial: GuideDialSpot?
    /// The copy of the walk the guide carries round while it shows the move.
    @State private var ghostShown = false
    @State private var ghostShift = 0.0
    /// The copy is only a hint of the move, after a quiet spell, so it is drawn faint.
    @State private var ghostFaint = false
    @State private var showing: Task<Void, Never>?

    private static let diameter: CGFloat = 280

    private var pills: [DayDialPill] {
        [GuideSample.breakfast(colorScheme), GuideSample.walk(at: walkStart, colorScheme), GuideSample.reading(colorScheme)]
    }

    var body: some View {
        ZStack {
            DayDial(
                pills: pills,
                wakeMinute: GuideSample.wake,
                sleepMinute: GuideSample.sleep,
                diameter: Self.diameter,
                onMove: moved,
                onHold: held,
                face: .day24
            ) { move in
                GuideSample.center(move != nil ? "Move to" : "Walk", minute: move?.startMinute ?? walkStart)
            }

            if ghostShown {
                ghost
                    .opacity(ghostFaint ? 0.55 : 1)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear { showing?.cancel() }
        .background {
            Color.clear
                .frame(width: Self.diameter, height: Self.diameter)
                .onStageFrame { frame in
                    dial = GuideDialSpot(center: CGPoint(x: frame.midX, y: frame.midY), diameter: Self.diameter)
                }
        }
        .onAppear { show() }
    }

    /// A copy of the walk: lifted onto the outer lane and carried round, or a faint hint on the line.
    private var ghost: some View {
        let place = DayDialPill.degrees(of: "walk", among: pills)
        let scale = Self.diameter / 260
        // Carried, it rides the outer lane, as a held pill does; as a hint it slides along the line
        // itself, off the walk, clear of the guide standing beside it.
        let radius = (ghostFaint ? GuideDialSpot.lineRadius : GuideDialSpot.outerLaneRadius) * scale
        let half = (place.to - place.from) / 2
        let middle = place.middle + ghostShift
        return ZStack {
            GuideArc(from: middle - half, to: middle + half, radius: radius)
                .stroke(GuideSample.walkColor, style: StrokeStyle(lineWidth: 18 * scale, lineCap: .round))
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            Image(systemName: "figure.walk")
                .font(.system(size: 11 * scale, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: radius * sin(middle * .pi / 180), y: -radius * cos(middle * .pi / 180))
        }
        .frame(width: Self.diameter, height: Self.diameter)
    }

    private func show() {
        showing?.cancel()
        director.replay = {
            walkStart = GuideSample.walkStart
            show()
        }
        director.isDone = false
        director.stopHints()
        ghostFaint = false
        director.caption = "Hold a task, then glide it round the circle to a new time."
        showing = Task { @MainActor in
            director.isShowing = true
            defer { director.isShowing = false }
            await director.settleLayout()
            guard !Task.isCancelled, let dial else { return }
            let middle = DayDialPill.degrees(of: "walk", among: pills).middle
            let shift = 64.0

            await director.appear(at: dial.standing(at: middle), height: 46)
            guard !Task.isCancelled else { return }
            director.mood = .watching
            director.look = CGSize(width: 0.6, height: -0.6)
            await director.pause(0.45)
            guard !Task.isCancelled else { return }

            // It lifts a copy off the line and carries it round.
            ghostShift = 0
            withAnimation(PlannerMotion.quick) { ghostShown = true }
            director.mood = .carrying
            AudioHapticEngine.shared.playPickupFeedback()
            await director.pause(0.3)
            guard !Task.isCancelled else { return }
            let path = dial.path(from: middle, to: middle + shift, carrying: true)
            withAnimation(.easeInOut(duration: reduceMotion ? 0.2 : Double(path.count) * GuideBuddy.duration(.hop))) {
                ghostShift = shift
            }
            await director.walk(through: path)
            guard !Task.isCancelled else { return }

            // Sets it down, and goes back to hand the move over.
            withAnimation(PlannerMotion.gentle) { ghostShown = false }
            director.mood = .idle
            await director.pause(0.35)
            guard !Task.isCancelled else { return }
            await director.walk(through: dial.path(from: middle + shift, to: middle))
            guard !Task.isCancelled else { return }
            director.caption = "Your turn. Hold the walk, then glide it round to the evening."
            director.awaitTurn(hint: hint)
        }
    }

    /// After a quiet spell: the guide looks at the walk, and a faint copy of it slides a little
    /// way round and back, the way it glides.
    private func hint() async {
        guard let dial else { return }
        let middle = DayDialPill.degrees(of: "walk", among: pills).middle
        director.remind("Hold the walk, then glide it round to the evening.")
        await director.attend(to: dial.point(at: middle, radius: GuideDialSpot.lineRadius * dial.scale))
        guard !Task.isCancelled else { return }
        ghostShift = 0
        ghostFaint = true
        withAnimation(.easeOut(duration: 0.2)) { ghostShown = true }
        defer { withAnimation(.easeIn(duration: 0.25)) { ghostShown = false } }
        if reduceMotion {
            await director.pause(1.0)
        } else {
            withAnimation(.smooth(duration: 0.5)) { ghostShift = 16 }
            await director.pause(0.55)
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.45)) { ghostShift = 0 }
            await director.pause(0.45)
        }
        guard !Task.isCancelled else { return }
        director.mood = .idle
        director.look = .zero
    }

    private func held(_ isHolding: Bool) {
        guard !director.isDone else { return }
        director.stirred(holding: isHolding)
        if isHolding {
            showing?.cancel()
            withAnimation(PlannerMotion.quick) { ghostShown = false }
            director.carried = nil
            director.mood = .watching
            director.look = CGSize(width: 0, height: -0.6)
            director.caption = "Now glide it round, and let go."
        } else {
            director.mood = .idle
            director.look = .zero
        }
    }

    private func moved(_ id: String, to start: Int) {
        guard id == "walk", let dial else { return }
        PlannerMotion.run(PlannerMotion.settle, reduceMotion: reduceMotion) { walkStart = start }
        let farEnough = abs(start - GuideSample.walkStart) >= 120
        showing = Task { @MainActor in
            let moved = [GuideSample.breakfast(colorScheme), GuideSample.walk(at: start, colorScheme), GuideSample.reading(colorScheme)]
            let middle = DayDialPill.degrees(of: "walk", among: moved).middle
            director.mood = .idle
            await director.walk(through: dial.path(from: dial.degrees(of: director.position), to: middle))
            guard !Task.isCancelled else { return }
            if farEnough {
                director.caption = "That’s it. Every task moves the same way."
                director.isDone = true
                await director.cheer()
            } else {
                director.caption = "A little further round. Try the evening."
            }
        }
    }
}

// MARK: - Carry off the circle

struct GuideCarryPage: View {
    @Environment(GuideDirector.self) private var director
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var walkStart = GuideSample.walkStart
    /// The walk was carried off to another day.
    @State private var walkGone = false
    /// The guide has lifted the walk, while it shows the move.
    @State private var lifted = false
    @State private var dial: GuideDialSpot?
    @State private var pageFrame: CGRect = .zero
    @State private var dayFrames: [Int: CGRect] = [:]
    /// Days with something carried to them, marked with a dot.
    @State private var marked: Set<Int> = []
    @State private var hovered: Int?
    /// Where the carried walk is, on the stage, while a finger carries it.
    @State private var carriedAt: CGPoint?
    /// A faint copy of the walk that drifts toward the days, as the hint after a quiet spell.
    @State private var hintAt: CGPoint?
    @State private var hintFading = false
    /// The day to let go on, lit as part of the hint.
    @State private var hintsDay = false
    @State private var showing: Task<Void, Never>?

    private static let diameter: CGFloat = 270
    private static let target = 1

    private var days: [Date] {
        let today = Calendar.current.startOfDay(for: Date())
        return (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    private var targetName: String {
        days[Self.target].formatted(.dateTime.weekday(.wide))
    }

    private var pills: [DayDialPill] {
        var pills = [GuideSample.breakfast(colorScheme), GuideSample.reading(colorScheme)]
        if !walkGone { pills.insert(GuideSample.walk(at: walkStart, lit: !lifted, colorScheme), at: 1) }
        return pills
    }

    var body: some View {
        VStack(spacing: 22) {
            weekStrip
                .padding(.horizontal, 16)

            DayDial(
                pills: pills,
                wakeMinute: GuideSample.wake,
                sleepMinute: GuideSample.sleep,
                diameter: Self.diameter,
                onMove: { id, start in if id == "walk" { walkStart = start } },
                onHold: held,
                onCarry: carry,
                face: .day24
            ) { _ in
                GuideSample.center("Walk", minute: walkStart)
                    .opacity(walkGone ? 0 : 1)
            }
            .onStageFrame { frame in
                dial = GuideDialSpot(center: CGPoint(x: frame.midX, y: frame.midY), diameter: Self.diameter)
            }

            Spacer(minLength: 0)
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            if let carriedAt {
                carriedPill
                    .position(x: carriedAt.x - pageFrame.minX, y: carriedAt.y - pageFrame.minY)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            if let hintAt {
                carriedPill
                    .opacity(hintFading ? 0 : 0.55)
                    .position(x: hintAt.x - pageFrame.minX, y: hintAt.y - pageFrame.minY)
                    .allowsHitTesting(false)
            }
        }
        .onStageFrame { pageFrame = $0 }
        .onAppear { show() }
        .onDisappear { showing?.cancel() }
    }

    private var carriedPill: some View {
        Capsule()
            .fill(GuideSample.walkColor)
            .overlay {
                Image(systemName: "figure.walk")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 54, height: 30)
            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            .scaleEffect(hovered == nil ? 1 : 0.8)
            .animation(PlannerMotion.quick, value: hovered)
    }

    /// The week as the Today screen shows it, above the circle.
    private var weekStrip: some View {
        let accent = TaskColorStyle(token: AppPreferences.shared.defaultColorToken).badgeColor
        return HStack(spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                VStack(spacing: 5) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(index == 0 ? accent.readable() : PlannerTheme.inkSecondary)
                    Text(day.formatted(.dateTime.day()))
                        .font(.footnote.weight(index == 0 ? .bold : .semibold).monospacedDigit())
                        .foregroundStyle(index == 0 ? PlannerTheme.paperCanvas : PlannerTheme.inkPrimary)
                        .frame(width: 40, height: 40)
                        .background {
                            if index == 0 {
                                Circle().fill(PlannerTheme.inkPrimary).padding(6)
                            } else if hovered == index || (hintsDay && index == Self.target) {
                                Circle().fill(accent.opacity(0.3)).padding(4)
                            }
                        }
                    Circle()
                        .fill(GuideSample.walkColor)
                        .frame(width: 6, height: 6)
                        .opacity(marked.contains(index) ? 1 : 0)
                        .scaleEffect(marked.contains(index) ? 1 : 0.1)
                }
                .frame(maxWidth: .infinity)
                .onStageFrame { dayFrames[index] = $0 }
                .accessibilityElement(children: .combine)
            }
        }
        .animation(PlannerMotion.quick, value: hovered)
        .animation(.easeInOut(duration: 0.3), value: hintsDay)
        .animation(.spring(duration: 0.4, bounce: 0.4), value: marked)
    }

    /// Where the guide stands under a day of the strip.
    private func underDay(_ index: Int) -> CGPoint? {
        dayFrames[index].map { CGPoint(x: $0.midX, y: $0.maxY + 30) }
    }

    private func show() {
        showing?.cancel()
        director.replay = {
            walkGone = false
            marked = []
            show()
        }
        director.isDone = false
        director.stopHints()
        director.caption = "A task can go to another day. Glide it out past the circle, onto a day."
        showing = Task { @MainActor in
            director.isShowing = true
            defer { director.isShowing = false }
            await director.settleLayout()
            guard !Task.isCancelled, let dial else { return }
            let middle = DayDialPill.degrees(of: "walk", among: pills).middle
            await director.appear(at: dial.standing(at: middle), height: 46)
            guard !Task.isCancelled else { return }
            director.mood = .watching
            director.look = CGSize(width: 0.6, height: -0.6)
            await director.pause(0.4)
            guard !Task.isCancelled else { return }

            // It picks the walk up off the circle and leaps with it up to tomorrow.
            withAnimation(PlannerMotion.quick) { lifted = true }
            director.carried = .pill(color: GuideSample.walkColor, symbol: "figure.walk")
            director.mood = .carrying
            AudioHapticEngine.shared.playPickupFeedback()
            await director.pause(0.35)
            guard !Task.isCancelled, let spot = underDay(Self.target) else { return }
            await director.leap(to: spot)
            guard !Task.isCancelled else { return }

            // Drops it in.
            director.carried = nil
            director.mood = .idle
            director.look = CGSize(width: 0, height: -0.8)
            marked.insert(Self.target)
            AudioHapticEngine.shared.playSelectionTick()
            await director.pause(0.9)
            guard !Task.isCancelled else { return }

            // And brings it back, to hand the move over.
            marked.remove(Self.target)
            await director.leap(to: dial.standing(at: middle))
            withAnimation(PlannerMotion.quick) { lifted = false }
            guard !Task.isCancelled else { return }
            director.caption = "Your turn. Glide the walk out past the circle, and let go on \(targetName)."
            director.awaitTurn(hint: hint)
        }
    }

    /// After a quiet spell: the guide looks at the walk, a faint copy of it drifts up toward the
    /// days, and the day to let go on lights up.
    private func hint() async {
        guard let dial, let day = dayFrames[Self.target] else { return }
        let middle = DayDialPill.degrees(of: "walk", among: pills).middle
        let walk = dial.point(at: middle, radius: GuideDialSpot.lineRadius * dial.scale)
        director.remind("Hold the walk, glide it out past the circle, and let go on \(targetName).")
        await director.attend(to: walk)
        guard !Task.isCancelled else { return }
        hintsDay = true
        defer {
            hintsDay = false
            hintAt = nil
        }
        if !reduceMotion {
            hintFading = false
            hintAt = walk
            let toward = CGPoint(x: walk.x + (day.midX - walk.x) * 0.3, y: walk.y + (day.midY - walk.y) * 0.3)
            withAnimation(.easeOut(duration: 0.9)) {
                hintAt = toward
                hintFading = true
            }
        }
        await director.pause(1.1)
        guard !Task.isCancelled else { return }
        director.mood = .idle
        director.look = .zero
    }

    private func held(_ isHolding: Bool) {
        guard !director.isDone else { return }
        // A carry that is under way keeps the quiet spell off until it ends.
        director.stirred(holding: isHolding || carriedAt != nil)
        if isHolding {
            showing?.cancel()
            withAnimation(PlannerMotion.quick) { lifted = false }
            director.carried = nil
            director.mood = .watching
            director.caption = "Glide it out past the edge of the circle."
        } else if carriedAt == nil {
            director.mood = .idle
        }
    }

    private func carry(_ carry: DayDialCarry) {
        switch carry {
        case .began(let id, let point):
            guard id == "walk" else { return }
            showing?.cancel()
            director.stirred(holding: true)
            withAnimation(PlannerMotion.quick) { carriedAt = director.onStage(point) }
            director.look = CGSize(width: 0, height: -0.8)
            director.caption = "Now let go on \(targetName)."
        case .moved(let point):
            let place = director.onStage(point)
            carriedAt = place
            let over = dayFrames.first { $0.value.insetBy(dx: -4, dy: -8).contains(place) }?.key
            if over != hovered {
                hovered = over
                if over != nil { AudioHapticEngine.shared.playSelectionTick() }
            }
        case .ended:
            let landed = hovered
            hovered = nil
            if landed == Self.target, let frame = dayFrames[Self.target] {
                withAnimation(.spring(duration: 0.35)) {
                    carriedAt = CGPoint(x: frame.midX, y: frame.midY)
                    walkGone = true
                }
                withAnimation(.spring(duration: 0.3).delay(0.2)) { carriedAt = nil }
                marked.insert(Self.target)
                director.caption = "That’s it. Let go on a day, on All-day or on the Inbox, and it goes there."
                director.isDone = true
                showing = Task { @MainActor in
                    if let spot = underDay(Self.target) { await director.leap(to: spot) }
                    await director.cheer()
                }
            } else {
                withAnimation(PlannerMotion.quick) { carriedAt = nil }
                director.mood = .idle
                director.caption = "Let go on \(targetName), in the row of days at the top."
                director.stirred()
            }
        }
    }
}

// MARK: - Add with the +

/// The + is dragged onto the circle, and the real add sheet opens at that time to name the task.
/// At first launch the task is saved to today; replayed from Settings it is made in a throwaway
/// store and shown on the practice circle only.
struct GuideAddPage: View {
    @Environment(GuideDirector.self) private var director
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext

    /// The add sheet, while it is open.
    @State private var adding: TaskEditorPresentation?
    /// When the sheet opened: the task made since then is the one named in it.
    @State private var openedAt = Date()
    /// Where a replay's practice task is made, thrown away with the page.
    @State private var practice: ModelContainer?
    /// The task named in the sheet, on the circle, and its name.
    @State private var named: DayDialPill?
    @State private var namedTitle: String?
    @State private var dial: GuideDialSpot?
    @State private var plusFrame: CGRect = .zero
    @State private var pageFrame: CGRect = .zero
    /// Where the new task would land, while the + is over the circle.
    @State private var arrival: DayDialArrival?
    /// The new task, once added.
    @State private var added: Int?
    /// Where the + is, on the stage, while a finger drags it.
    @State private var draggedAt: CGPoint?
    /// Counts the +'s bounces, as the hint after a quiet spell.
    @State private var plusBounces = 0
    /// A ring round the +, as the hint after a quiet spell.
    @State private var plusRinged = false
    @State private var showing: Task<Void, Never>?

    private static let diameter: CGFloat = 280
    private static let demoMinute = 1140
    private var accent: Color { GuideBuddy.skin }

    private var pills: [DayDialPill] {
        var pills = director.ownDay?.pills(colorScheme)
            ?? [GuideSample.breakfast(colorScheme), GuideSample.walk(colorScheme), GuideSample.reading(colorScheme)]
        if let named {
            // A made-up task steps aside where the named one sits, so the two never stack. What is
            // really on the day stays.
            pills.removeAll { director.ownDay == nil && $0.startMinute < named.endMinute && named.startMinute < $0.endMinute }
            pills.append(named)
        } else if let added {
            pills.append(GuideSample.pill("new", start: added, length: 15, color: .sage, symbol: "plus", lit: true, colorScheme: colorScheme))
        }
        return pills
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Spacer()
                plusButton
            }
            .padding(.horizontal, 20)

            Spacer(minLength: 0)

            DayDial(
                pills: pills,
                wakeMinute: director.ownDay?.wakeMinute ?? GuideSample.wake,
                sleepMinute: director.ownDay?.sleepMinute ?? GuideSample.sleep,
                diameter: Self.diameter,
                arriving: arrival,
                face: .day24
            ) { _ in
                if let arrival {
                    GuideSample.center("Add at", minute: arrival.startMinute)
                } else if let named, let namedTitle {
                    GuideSample.center(namedTitle, minute: named.startMinute)
                } else if let added {
                    GuideSample.center("Added", minute: added)
                } else if director.ownDay != nil {
                    Text("Your day")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PlannerTheme.inkSecondary)
                } else {
                    GuideSample.center("Walk", minute: GuideSample.walkStart)
                }
            }
            .onStageFrame { frame in
                dial = GuideDialSpot(center: CGPoint(x: frame.midX, y: frame.midY), diameter: Self.diameter)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { show() }
        .overlay(alignment: .topLeading) {
            if let draggedAt {
                newTask
                    .position(x: draggedAt.x - pageFrame.minX, y: draggedAt.y - pageFrame.minY - 34)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .onStageFrame { pageFrame = $0 }
        .onDisappear { showing?.cancel() }
        .sheet(item: $adding, onDismiss: sheetClosed) { presentation in
            Group {
                if !director.keepsAddedTask, let practice {
                    TaskSheet(presentation: presentation)
                        .modelContainer(practice)
                } else {
                    TaskSheet(presentation: presentation)
                }
            }
            .environment(\.dynamicTypeSize, director.typeSize)
            .plannerSheetTint()
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
    }

    /// Opens the add sheet on today, at the time the + was let go at (or the sheet's own choice
    /// after a tap).
    private func openSheet(at start: Int?) {
        if !director.keepsAddedTask, practice == nil {
            practice = try? ModelContainerFactory.makeModelContainer(inMemory: true)
        }
        openedAt = Date()
        director.caption = "Now name it. Add puts it on the circle."
        adding = TaskEditorPresentation(
            prefilledDayKey: DayKeyFormatter.string(from: Date()),
            prefilledStartMinute: start
        )
    }

    /// The sheet has closed: the task named in it joins the circle, or, if none was added, the
    /// + goes back and the page waits for another try.
    private func sheetClosed() {
        let context = director.keepsAddedTask ? modelContext : practice?.mainContext
        let since = openedAt
        let made = context.flatMap {
            try? $0.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.createdAt >= since }))
        }?.max { $0.createdAt < $1.createdAt }
        guard let made else {
            withAnimation(PlannerMotion.quick) { added = nil }
            director.mood = .idle
            director.caption = "Not added. Drag the + onto the circle again, then name it."
            director.stirred()
            return
        }
        // No Undo for it: a practice task's would point at nothing, and a first task's would
        // turn up on the day later, out of the blue.
        UndoCenter.shared.clear()
        let title = made.title
        let start = made.startMinuteOfDay
        let landing: String
        if let start, !made.isAllDay, made.dayKey != nil {
            let style = TaskColorStyle(token: made.colorToken)
            withAnimation(PlannerMotion.settle) {
                added = nil
                namedTitle = title
                named = DayDialPill(
                    id: "new",
                    startMinute: start,
                    endMinute: min(1440, start + max(5, made.durationMinutes)),
                    color: style.badgeColor,
                    onColor: style.onBadgeColor(colorScheme: colorScheme),
                    symbol: made.iconName,
                    state: .running(fraction: 1)
                )
            }
            landing = "at \(DayKeyFormatter.formatTime(minuteOfDay: start))"
        } else {
            withAnimation(PlannerMotion.quick) { added = nil }
            landing = made.dayKey == nil ? "in the Inbox" : "for the whole day"
        }
        director.caption = director.keepsAddedTask
            ? "“\(title)” is on your day, \(landing). That’s your first task."
            : "Added “\(title)” \(landing). This one was practice, so it isn’t kept."
        director.isDone = true
        // It cheers where it is, by the +: standing beside the new task would hide it.
        showing = Task { @MainActor in
            if plusFrame.width > 0 { await director.leap(to: besidePlus) }
            await director.cheer()
        }
    }

    /// The + as the Today screen has it, at the top on the right.
    private var plusButton: some View {
        Image(systemName: "plus")
            .font(.title3.weight(.medium))
            .foregroundStyle(accent.readable())
            .symbolEffect(.bounce.up, options: .nonRepeating, value: plusBounces)
            .frame(width: 48, height: 48)
            .overlay {
                Circle()
                    .stroke(accent, lineWidth: 2)
                    .padding(-4)
                    .opacity(plusRinged ? 1 : 0)
                    .animation(.easeInOut(duration: 0.3), value: plusRinged)
            }
            .background {
                if #available(iOS 26.0, *) {
                    Color.clear.glassEffect(.regular.interactive(), in: .circle)
                } else {
                    Circle().fill(.regularMaterial)
                }
            }
            .contentShape(.circle)
            .onStageFrame { plusFrame = $0 }
            .onTapGesture {
                // A tap opens the sheet too, with no time chosen yet.
                guard named == nil else { return }
                AudioHapticEngine.shared.playSelectionTick()
                showing?.cancel()
                director.stirred()
                openSheet(at: nil)
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .onChanged { value in dragged(to: value.location) }
                    .onEnded { _ in dropped() }
            )
            .accessibilityLabel("Add Task")
            .accessibilityAddTraits(.isButton)
    }

    private var newTask: some View {
        Circle()
            .fill(accent)
            .overlay {
                Image(systemName: "plus")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)
            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
    }

    /// Where a new task starts if let go at a place on the stage: the place's angle is its middle.
    private func arrival(at place: CGPoint) -> DayDialArrival? {
        guard let dial, dial.distance(to: place) <= dial.diameter / 2 + 12 else { return nil }
        let middle = DayDialPill.minute(atDegrees: dial.degrees(of: place), among: pills)
        let start = Int(((middle - 7.5) / 5).rounded()) * 5
        return DayDialArrival(startMinute: max(0, min(1425, start)), length: 15, color: accent)
    }

    private var besidePlus: CGPoint {
        CGPoint(x: plusFrame.minX - 34, y: plusFrame.midY + 4)
    }

    private func show() {
        showing?.cancel()
        director.replay = {
            added = nil
            named = nil
            namedTitle = nil
            show()
        }
        director.isDone = false
        director.stopHints()
        director.caption = "The + adds a task. Drag it onto the circle to add it at a time."
        showing = Task { @MainActor in
            director.isShowing = true
            defer { director.isShowing = false }
            await director.settleLayout()
            guard !Task.isCancelled, let dial, plusFrame.width > 0 else { return }
            await director.appear(at: besidePlus, height: 46)
            guard !Task.isCancelled else { return }
            director.mood = .watching
            director.look = CGSize(width: 0.9, height: -0.2)
            await director.pause(0.4)
            guard !Task.isCancelled else { return }

            // It takes a + and leaps with it onto the evening.
            director.carried = .plus(color: accent)
            director.mood = .carrying
            AudioHapticEngine.shared.playPickupFeedback()
            await director.pause(0.35)
            guard !Task.isCancelled else { return }
            let degrees = DayDialPill.degrees(atMinute: Double(Self.demoMinute + 7), among: pills)
            await director.leap(to: dial.standing(at: degrees, carrying: true))
            guard !Task.isCancelled else { return }
            withAnimation(PlannerMotion.quick) {
                arrival = DayDialArrival(startMinute: Self.demoMinute, length: 15, color: accent)
            }
            await director.pause(0.6)
            guard !Task.isCancelled else { return }

            // Lets it go there.
            withAnimation(PlannerMotion.settle) {
                arrival = nil
                added = Self.demoMinute
            }
            director.carried = nil
            AudioHapticEngine.shared.playSelectionTick()
            director.mood = .cheering
            director.beat = GuideBuddy.Beat(kind: .jump, count: director.beat.count + 1)
            await director.pause(1.0)
            guard !Task.isCancelled else { return }

            withAnimation(PlannerMotion.quick) { added = nil }
            director.mood = .idle
            await director.leap(to: besidePlus)
            guard !Task.isCancelled else { return }
            director.caption = "Your turn. Drag the + onto the circle at the time you want, then name it."
            director.awaitTurn(hint: hint)
        }
    }

    /// After a quiet spell: the guide looks up at the +, which gets a ring and gives two little
    /// bounces.
    private func hint() async {
        guard plusFrame.width > 0 else { return }
        director.remind("Hold the + and drag it down onto the circle.")
        await director.attend(to: CGPoint(x: plusFrame.midX, y: plusFrame.midY))
        guard !Task.isCancelled else { return }
        plusRinged = true
        defer { plusRinged = false }
        if !reduceMotion {
            plusBounces += 1
            await director.pause(0.5)
            guard !Task.isCancelled else { return }
            plusBounces += 1
        }
        await director.pause(0.9)
        guard !Task.isCancelled else { return }
        director.mood = .idle
        director.look = .zero
    }

    private func dragged(to point: CGPoint) {
        guard !director.isDone else { return }
        let place = director.onStage(point)
        if draggedAt == nil {
            showing?.cancel()
            director.stirred(holding: true)
            withAnimation(PlannerMotion.quick) {
                added = nil
                named = nil
                namedTitle = nil
            }
            director.carried = nil
            director.mood = .watching
            director.caption = "Let go on the circle, at the time you want."
            withAnimation(PlannerMotion.quick) { draggedAt = place }
        } else {
            draggedAt = place
        }
        if let dial {
            director.look = CGSize(width: max(-1, min(1, (place.x - director.position.x) / dial.diameter * 2)), height: -0.5)
        }
        let next = arrival(at: place)
        if next?.startMinute != arrival?.startMinute {
            if next != nil { AudioHapticEngine.shared.playSelectionTick() }
            withAnimation(PlannerMotion.quick) { arrival = next }
        }
    }

    private func dropped() {
        guard draggedAt != nil else { return }
        withAnimation(PlannerMotion.quick) { draggedAt = nil }
        guard let landing = arrival, dial != nil else {
            director.mood = .idle
            director.caption = "Let go over the circle, to add it there."
            director.stirred()
            return
        }
        withAnimation(PlannerMotion.settle) {
            arrival = nil
            added = landing.startMinute
        }
        director.mood = .watching
        openSheet(at: landing.startMinute)
    }
}

extension DayDialPill {
    /// The angle on the dial, clockwise from the top, of a minute of the day, among these pills.
    static func degrees(atMinute minute: Double, among pills: [DayDialPill]) -> Double {
        DayDialLayout(tasks: pills.map {
            DayDialLayout.Task(id: $0.id, start: Double($0.startMinute), end: Double(max($0.endMinute, $0.startMinute + 1)))
        }, face: .day24).resting().angle(at: minute)
    }
}

// MARK: - Tick

struct GuideTickPage: View {
    @Environment(GuideDirector.self) private var director
    @Environment(\.colorScheme) private var colorScheme

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var ticked: Set<String> = []
    @State private var tickFrames: [String: CGRect] = [:]
    /// Counts the walk's tick bounces, as the hint after a quiet spell.
    @State private var tickBounces = 0
    /// A ring round the walk's tick, as the hint after a quiet spell.
    @State private var tickRinged = false
    @State private var showing: Task<Void, Never>?

    private static let diameter: CGFloat = 220

    /// Breakfast and the walk have had their time and wait in color for a tick, which fades them.
    private var pills: [DayDialPill] {
        [
            GuideSample.breakfast(lit: true, colorScheme),
            GuideSample.walk(lit: true, colorScheme),
            GuideSample.reading(colorScheme),
        ].map { pill in
            var pill = pill
            if ticked.contains(pill.id) { pill.state = .done }
            return pill
        }
    }

    var body: some View {
        VStack(spacing: 20) {
            DayDial(pills: pills, wakeMinute: GuideSample.wake, sleepMinute: GuideSample.sleep, diameter: Self.diameter, face: .day24) { _ in
                VStack(spacing: 2) {
                    Text("\(ticked.count) of 3")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("done")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PlannerTheme.inkSecondary)
                }
                .animation(PlannerMotion.quick, value: ticked)
            }

            VStack(spacing: 0) {
                row("breakfast", title: "Breakfast", time: "8:00 to 8:30", symbol: "cup.and.saucer.fill", color: .butter)
                Divider().padding(.leading, 58)
                row("walk", title: "Walk", time: "14:00 to 15:00", symbol: "figure.walk", color: .sky)
            }
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 20)

            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { show() }
        .onDisappear { showing?.cancel() }
    }

    /// A row as the list under the circle has it, with its tick.
    private func row(_ id: String, title: String, time: String, symbol: String, color: TaskPaletteColor) -> some View {
        let style = TaskColorStyle(token: color.rawValue)
        let isDone = ticked.contains(id)
        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                .frame(width: 30, height: 40)
                .background(style.badgeColor.opacity(isDone ? 0.5 : 1), in: .capsule)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isDone ? PlannerTheme.inkSecondary : PlannerTheme.inkPrimary)
                    .strikethrough(isDone)
                Text(time)
                    .font(.caption)
                    .foregroundStyle(PlannerTheme.inkSecondary)
            }
            Spacer(minLength: 0)
            Button {
                tapped(id)
            } label: {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isDone ? style.badgeColor : Color(uiColor: .tertiaryLabel))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, options: .nonRepeating, value: id == "walk" ? tickBounces : 0)
                    .overlay {
                        Circle()
                            .stroke(style.badgeColor, lineWidth: 2)
                            .padding(-5)
                            .opacity(id == "walk" && tickRinged ? 1 : 0)
                            .animation(.easeInOut(duration: 0.3), value: tickRinged)
                    }
                    .contentShape(.circle.inset(by: -10))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isDone ? "Mark \(title) incomplete" : "Mark \(title) complete")
            .onStageFrame { tickFrames[id] = $0 }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .animation(PlannerMotion.quick, value: isDone)
    }

    private func spot(beside id: String) -> CGPoint? {
        tickFrames[id].map { CGPoint(x: $0.minX - 34, y: $0.midY - 2) }
    }

    private func show() {
        showing?.cancel()
        director.replay = {
            ticked = []
            show()
        }
        director.isDone = false
        director.stopHints()
        director.caption = "When a task is done, tick it. Its pill fades, as its row does."
        showing = Task { @MainActor in
            director.isShowing = true
            defer { director.isShowing = false }
            await director.settleLayout()
            guard !Task.isCancelled, let place = spot(beside: "breakfast"), let tick = tickFrames["breakfast"] else { return }
            await director.appear(at: place, height: 46)
            guard !Task.isCancelled else { return }
            director.mood = .watching
            director.look = CGSize(width: 0.9, height: 0)
            await director.pause(0.4)
            guard !Task.isCancelled else { return }

            // A little hop onto the tick, and back.
            await director.hop(to: CGPoint(x: tick.midX - 14, y: place.y))
            guard !Task.isCancelled else { return }
            withAnimation(PlannerMotion.quick) { _ = ticked.insert("breakfast") }
            AudioHapticEngine.shared.playCompletionFeedback()
            await director.hop(to: place)
            director.stand()
            director.mood = .cheering
            director.look = CGSize(width: 0, height: -0.9)
            await director.pause(0.9)
            guard !Task.isCancelled else { return }
            director.mood = .idle
            director.look = .zero
            director.caption = "Your turn. Tick the walk."
            director.awaitTurn(hint: hint)
        }
    }

    /// After a quiet spell: the guide looks at the walk's tick, which gets a ring and bounces.
    private func hint() async {
        guard let tick = tickFrames["walk"], !ticked.contains("walk") else { return }
        director.remind("Tap the circle beside Walk to tick it.")
        await director.attend(to: CGPoint(x: tick.midX, y: tick.midY))
        guard !Task.isCancelled else { return }
        tickRinged = true
        defer { tickRinged = false }
        if !reduceMotion {
            tickBounces += 1
            await director.pause(0.5)
            guard !Task.isCancelled else { return }
            tickBounces += 1
        }
        await director.pause(0.9)
        guard !Task.isCancelled else { return }
        director.mood = .idle
        director.look = .zero
    }

    private func tapped(_ id: String) {
        let ticking = !ticked.contains(id)
        withAnimation(PlannerMotion.quick) {
            if ticking { ticked.insert(id) } else { ticked.remove(id) }
        }
        if ticking { AudioHapticEngine.shared.playCompletionFeedback() } else { AudioHapticEngine.shared.playSelectionTick() }
        director.stirred()
        guard id == "walk", ticking, !director.isDone else { return }
        showing?.cancel()
        director.caption = "Done. A swipe to the right on a row ticks it too."
        director.isDone = true
        showing = Task { @MainActor in
            if let place = spot(beside: "walk") { await director.walk(to: place) }
            await director.cheer()
        }
    }
}

// MARK: - Ready

struct GuideReadyPage: View {
    @Environment(GuideDirector.self) private var director
    @State private var frame: CGRect = .zero
    @State private var showing: Task<Void, Never>?

    var body: some View {
        Color.clear
            .onStageFrame { frame = $0 }
            .onAppear(perform: start)
            .onDisappear { showing?.cancel() }
    }

    private func start() {
        director.replay = nil
        director.isDone = true
        director.caption = "Those are the four moves. They are here in Settings whenever you want them again."
        showing = Task { @MainActor in
            director.carried = nil
            director.mood = .idle
            await director.settleLayout()
            await director.leap(to: CGPoint(x: frame.midX, y: frame.midY + 20), height: 92)
            guard !Task.isCancelled else { return }
            await director.cheer(times: 1)
            guard !Task.isCancelled else { return }
            director.mood = .waving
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

#Preview {
    GuideTour(onFinish: {})
}
