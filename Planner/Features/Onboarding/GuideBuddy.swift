import SwiftUI

/// The little guide who shows how the app is used: a soft creature whose body is a pill, like the
/// tasks it carries. It is drawn here, not played from a film, so it can react to what the person
/// does as it happens: its eyes turn to what it is looking at, it hops when it walks, squashes
/// when it lands and cheers when the person gets it right.
///
/// It looks round and lit because of light, not detail: a lighter top, a shadow where the body
/// turns away, a bright highlight, a soft shadow on the ground that shrinks as it leaves it, and
/// a face that slides across the body when it looks aside, as if the body were turning.
struct GuideBuddy: View {
    enum Mood: Equatable {
        /// Standing, breathing, blinking now and then.
        case idle
        /// Leaning in to watch, arms half up.
        case watching
        /// Arms up, holding something over its head.
        case carrying
        /// Eyes shut with joy, arms up, mouth open.
        case cheering
    }

    /// Something to do once: a hop (as it walks), or a jump for joy.
    struct Beat: Equatable {
        enum Kind { case hop, jump }
        var kind: Kind = .hop
        var count = 0
    }

    var mood: Mood = .idle
    /// Where it looks, from -1 to 1 each way; zero is straight out at the person.
    var look: CGSize = .zero
    var beat = Beat()
    /// The height of its body, feet and arms aside.
    var height: CGFloat = 52

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var blinking = false

    private var width: CGFloat { height * 0.78 }

    // A sage a touch brighter than the app's own, so that it stands out from the pills.
    private static let skinLight = Color(hex: "A8DCBB")
    private static let skin = Color(hex: "6FB28A")
    private static let skinDark = Color(hex: "3F7A5A")
    private static let ink = Color(hex: "1B2A22")
    private static let blush = Color(hex: "F59A9A")

    var body: some View {
        KeyframeAnimator(initialValue: Bounce(), trigger: beat) { bounce in
            ZStack(alignment: .bottom) {
                groundShadow(lift: bounce.lift)
                creature
                    .scaleEffect(x: bounce.stretchX, y: bounce.stretchY, anchor: .bottom)
                    .offset(y: -bounce.lift)
            }
        } keyframes: { _ in
            // With Reduce Motion it stays on the ground and keeps its shape.
            Self.hop(height: reduceMotion ? 0 : beat.kind == .jump ? 26 : 12, give: reduceMotion ? 0 : 1)
        }
        // Just big enough for the creature, so that where it is placed is where it stands; a hop
        // and raised arms go past the frame.
        .frame(width: width * 1.6, height: height * 1.12, alignment: .bottom)
        .task(id: reduceMotion) { await blinkNowAndThen() }
        .accessibilityHidden(true)
    }

    // MARK: Moving

    private struct Bounce {
        var lift: CGFloat = 0
        var stretchX: CGFloat = 1
        var stretchY: CGFloat = 1
    }

    /// A crouch, a stretch on the way up, a squash on landing and a small spring back: the old
    /// rules of cartoon motion, which are what make a drawing feel as if it had weight.
    @KeyframesBuilder<Bounce>
    private static func hop(height: CGFloat, give: CGFloat) -> some Keyframes<Bounce> {
        KeyframeTrack(\.lift) {
            LinearKeyframe(0, duration: 0.07)
            CubicKeyframe(height, duration: 0.15)
            CubicKeyframe(0, duration: 0.13)
        }
        KeyframeTrack(\.stretchX) {
            CubicKeyframe(1 + 0.12 * give, duration: 0.07)
            CubicKeyframe(1 - 0.08 * give, duration: 0.12)
            CubicKeyframe(1.0, duration: 0.14)
            CubicKeyframe(1 + 0.16 * give, duration: 0.05)
            SpringKeyframe(1.0, duration: 0.3, spring: .bouncy)
        }
        KeyframeTrack(\.stretchY) {
            CubicKeyframe(1 - 0.12 * give, duration: 0.07)
            CubicKeyframe(1 + 0.1 * give, duration: 0.12)
            CubicKeyframe(1.0, duration: 0.14)
            CubicKeyframe(1 - 0.16 * give, duration: 0.05)
            SpringKeyframe(1.0, duration: 0.3, spring: .bouncy)
        }
    }

    private func blinkNowAndThen() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Double.random(in: 2.4...5.2)))
            withAnimation(.easeIn(duration: 0.06)) { blinking = true }
            try? await Task.sleep(for: .seconds(0.11))
            withAnimation(.easeOut(duration: 0.1)) { blinking = false }
        }
    }

    // MARK: Drawing

    private func groundShadow(lift: CGFloat) -> some View {
        let away = min(1, lift / 30)
        return Ellipse()
            .fill(Color.black.opacity(0.32 * (1 - away * 0.6)))
            .frame(width: width * (0.95 - away * 0.3), height: height * 0.13)
            .blur(radius: 2.5 + away * 2)
            .offset(y: height * 0.045)
    }

    private var creature: some View {
        ZStack {
            arms
            feet
            torso
            face
                .offset(x: look.width * width * 0.1, y: look.height * height * 0.06)
        }
        .frame(width: width, height: height)
        .padding(.bottom, height * 0.07)
        .phaseAnimator(reduceMotion ? [false] : [false, true]) { content, breathingIn in
            content.scaleEffect(x: 1, y: breathingIn ? 1.025 : 1, anchor: .bottom)
        } animation: { _ in
            .easeInOut(duration: 1.7)
        }
        .animation(.spring(duration: 0.4, bounce: 0.3), value: mood)
        .animation(.spring(duration: 0.35, bounce: 0.1), value: look)
    }

    private var torso: some View {
        Capsule()
            .fill(LinearGradient(colors: [Self.skinLight, Self.skin, Self.skinDark], startPoint: .top, endPoint: .bottom))
            // Where the body turns away from the light, up and to the left.
            .overlay {
                Capsule().fill(RadialGradient(
                    colors: [.clear, .clear, Self.skinDark.opacity(0.55)],
                    center: UnitPoint(x: 0.32, y: 0.28),
                    startRadius: 0,
                    endRadius: height * 0.82
                ))
            }
            // Light bouncing back up from the ground along the lower edge.
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(Self.skinLight.opacity(0.35))
                    .frame(width: width * 0.62, height: height * 0.09)
                    .blur(radius: 2.5)
                    .padding(.bottom, height * 0.035)
            }
            // The bright spot where the light lands.
            .overlay(alignment: .topLeading) {
                Ellipse()
                    .fill(Color.white.opacity(0.8))
                    .frame(width: width * 0.3, height: height * 0.15)
                    .rotationEffect(.degrees(-28))
                    .blur(radius: 1.6)
                    .offset(x: width * 0.16, y: height * 0.1)
            }
            .overlay(alignment: .topLeading) {
                Circle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: width * 0.07)
                    .offset(x: width * 0.44, y: height * 0.12)
            }
            .clipShape(Capsule())
    }

    private var face: some View {
        VStack(spacing: height * 0.035) {
            HStack(spacing: width * 0.24) {
                eye
                eye
            }
            mouth
        }
        .overlay {
            HStack(spacing: width * 0.5) {
                cheek
                cheek
            }
            .offset(y: height * 0.075)
        }
        .offset(y: -height * 0.06)
    }

    @ViewBuilder
    private var eye: some View {
        if mood == .cheering {
            // Shut with joy: an upturned arc.
            Arc(bulgesUp: true)
                .stroke(Self.ink, style: StrokeStyle(lineWidth: height * 0.04, lineCap: .round))
                .frame(width: width * 0.17, height: height * 0.07)
                .frame(height: height * 0.17)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else {
            Capsule()
                .fill(Self.ink)
                .frame(width: width * 0.15, height: height * (mood == .watching ? 0.19 : 0.17))
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: width * 0.065)
                        .offset(x: -width * 0.012 + look.width * width * 0.02, y: height * 0.025 + look.height * height * 0.015)
                }
                .scaleEffect(y: blinking ? 0.12 : 1)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var mouth: some View {
        switch mood {
        case .cheering:
            HalfDisc()
                .fill(Self.ink)
                .overlay(alignment: .bottom) {
                    HalfDisc().fill(Self.blush).frame(width: width * 0.12, height: height * 0.04)
                }
                .clipShape(HalfDisc())
                .frame(width: width * 0.2, height: height * 0.1)
        case .watching, .carrying:
            Ellipse()
                .fill(Self.ink)
                .frame(width: width * 0.09, height: height * 0.075)
        case .idle:
            Arc(bulgesUp: false)
                .stroke(Self.ink, style: StrokeStyle(lineWidth: height * 0.035, lineCap: .round))
                .frame(width: width * 0.16, height: height * 0.045)
        }
    }

    private var cheek: some View {
        Ellipse()
            .fill(Self.blush.opacity(0.45))
            .frame(width: width * 0.15, height: height * 0.065)
            .blur(radius: 0.8)
    }

    private var armAngle: Double {
        switch mood {
        case .idle: 22
        case .watching: 58
        case .carrying: 158
        case .cheering: 142
        }
    }

    private var arms: some View {
        // Each arm turns about its top, which is tucked under the side of the body at the
        // shoulder, so a raised arm stays joined on.
        HStack(spacing: width * 0.64) {
            arm.rotationEffect(.degrees(armAngle), anchor: .top)
            arm.rotationEffect(.degrees(-armAngle), anchor: .top)
        }
        .offset(y: height * 0.1)
    }

    private var arm: some View {
        Capsule()
            .fill(LinearGradient(colors: [Self.skin, Self.skinDark], startPoint: .top, endPoint: .bottom))
            .frame(width: width * 0.17, height: height * 0.3)
    }

    private var feet: some View {
        HStack(spacing: width * 0.14) {
            foot
            foot
        }
        .offset(y: height * 0.5)
    }

    private var foot: some View {
        Ellipse()
            .fill(LinearGradient(colors: [Self.skin, Self.skinDark], startPoint: .top, endPoint: .bottom))
            .frame(width: width * 0.32, height: height * 0.14)
    }
}

/// A shallow arc across a frame: a smile, or with `bulgesUp` an eye shut with joy.
private struct Arc: Shape {
    var bulgesUp: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if bulgesUp {
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.midX, y: rect.minY - rect.height))
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY + rect.height))
        }
        return path
    }
}

/// The lower half of an ellipse: an open mouth.
private struct HalfDisc: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY * 2 - rect.minY))
        path.closeSubpath()
        return path
    }
}

#Preview {
    HStack(spacing: 24) {
        GuideBuddy(mood: .idle)
        GuideBuddy(mood: .watching, look: CGSize(width: 1, height: 0))
        GuideBuddy(mood: .carrying)
        GuideBuddy(mood: .cheering)
    }
    .padding()
}
