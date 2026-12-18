import SwiftUI

/// The app's few kinds of motion, as Apple's own guidance on springs sets them out: most changes
/// are a short spring with no bounce, as the system's controls move; bounce is kept for something
/// that was thrown or let go, where it carries the finger's momentum. Every spring can be caught
/// and turned round partway, and picks up from wherever the last one left off.
enum PlannerMotion {
    /// An everyday change: a row coming or going, a highlight, a choice made. No bounce.
    static let quick = Animation.smooth(duration: 0.3)
    /// Something let go that springs back or away: a card that was not swiped far enough.
    static let bouncy = Animation.bouncy(duration: 0.4)
    /// A larger change of what is on screen: a section opening, a step of setup.
    static let gentle = Animation.smooth(duration: 0.35)
    /// Something that was held is let go and comes to rest: a little give, no wobble.
    static let settle = Animation.spring(duration: 0.45, bounce: 0.16)
    /// A press: in at once, out as quickly.
    static let crispTap = Animation.snappy(duration: 0.2)

    /// With Reduce Motion, things change place with a short fade-like ease instead of a spring.
    static func run(_ animation: Animation, reduceMotion: Bool, _ updates: () -> Void) {
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.16), updates)
        } else {
            withAnimation(animation, updates)
        }
    }
}
