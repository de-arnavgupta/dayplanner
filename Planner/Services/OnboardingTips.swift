import SwiftUI
import TipKit

/// The app's moves, each shown as a tip on Today when it is first of use, one at a time, and gone
/// for good once the move is made or the tip is closed. They follow a first launch only: someone who
/// was using the app before them is not taught it again.
enum MoveTips {
    @Parameter static var isNewcomer: Bool = false
    /// How many times the app has been come back to since setup. The moves that can wait do.
    @Parameter static var returns: Int = 0
    /// Today has a task still ahead, which could be moved.
    @Parameter static var hasTaskAhead: Bool = false
    /// Today has a task whose time has come, not ticked yet.
    @Parameter static var hasTaskToTick: Bool = false

    /// Setup is over. Someone who added their first task there has dragged or tapped the + already.
    static func begin(knowsDragPlus: Bool) {
        isNewcomer = true
        if knowsDragPlus { DragPlusTip().invalidate(reason: .actionPerformed) }
    }
}

struct TickTip: Tip {
    var title: Text { Text("Done? Tick it") }
    var message: Text? { Text("Tap the circle beside a task, or swipe its row to the right.") }
    var image: Image? { Image(systemName: "checkmark.circle") }
    var rules: [Rule] {
        #Rule(MoveTips.$isNewcomer) { $0 == true }
        #Rule(MoveTips.$hasTaskToTick) { $0 == true }
    }
}

struct GlideTip: Tip {
    var title: Text { Text("Change a task’s time") }
    var message: Text? { Text("Hold a task on the circle, then glide it round to a new time.") }
    var image: Image? { Image(systemName: "arrow.trianglehead.clockwise") }
    var rules: [Rule] {
        #Rule(MoveTips.$isNewcomer) { $0 == true }
        #Rule(MoveTips.$hasTaskAhead) { $0 == true }
    }
}

/// What gray and color mean on the circle. Nothing is done about it, so it goes by itself after a
/// few showings.
struct ColorTip: Tip {
    var title: Text { Text("Gray, then color") }
    var message: Text? { Text("On the circle a task is gray until its time comes. In the list it always has its color.") }
    var image: Image? { Image(systemName: "circle.lefthalf.filled") }
    var rules: [Rule] {
        #Rule(MoveTips.$isNewcomer) { $0 == true }
        #Rule(MoveTips.$hasTaskAhead) { $0 == true }
        #Rule(MoveTips.$returns) { $0 >= 1 }
    }
    var options: [any TipOption] { MaxDisplayCount(3) }
}

struct CarryTip: Tip {
    var title: Text { Text("Move a task to another day") }
    var message: Text? { Text("Hold a task on the circle, glide it out past the edge, and let go on a day above.") }
    var image: Image? { Image(systemName: "calendar") }
    var rules: [Rule] {
        #Rule(MoveTips.$isNewcomer) { $0 == true }
        #Rule(MoveTips.$hasTaskAhead) { $0 == true }
        #Rule(MoveTips.$returns) { $0 >= 2 }
    }
}

struct DragPlusTip: Tip {
    var title: Text { Text("Add at a time") }
    var message: Text? { Text("Drag + onto the circle, and let go at the time you want.") }
    var image: Image? { Image(systemName: "plus") }
    var rules: [Rule] {
        #Rule(MoveTips.$isNewcomer) { $0 == true }
        #Rule(MoveTips.$returns) { $0 >= 1 }
    }
}

struct TapSecondsHideTip: Tip {
    /// Set once a focus session has run for a little while, so the tip doesn't cover the
    /// ring the moment Focus opens.
    @Parameter
    static var hasRunFocusForAWhile: Bool = false

    var title: Text {
        Text("Hide the seconds")
    }

    var message: Text? {
        Text("Tap the timer for a calmer view.")
    }

    var image: Image? {
        Image(systemName: "timer")
    }

    var rules: [Rule] {
        #Rule(Self.$hasRunFocusForAWhile) { $0 == true }
    }
}
