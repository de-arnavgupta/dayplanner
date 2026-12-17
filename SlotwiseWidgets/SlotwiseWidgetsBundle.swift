import SwiftUI
import WidgetKit

@main
struct SlotwiseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TimelineWidget()
        SingleTaskWidget()
        InboxWidget()
        FocusLiveActivityWidget()
        NewTimelineTaskControl()
        NewInboxTaskControl()
        StartFocusControl()
    }
}
