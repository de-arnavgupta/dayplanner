import SwiftUI
import WidgetKit

@main
struct PlannerWidgetsBundle: WidgetBundle {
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
