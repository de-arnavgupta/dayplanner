import SwiftUI
import TipKit

struct DragPlusFABTip: Tip {
    var title: Text {
        Text("Drag + directly onto your timeline")
    }

    var message: Text? {
        Text("Hold and drag + onto any time slot, All-Day, or Inbox.")
    }

    var image: Image? {
        Image(systemName: "hand.draw.fill")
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
