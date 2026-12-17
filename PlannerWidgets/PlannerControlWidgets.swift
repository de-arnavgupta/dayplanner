import AppIntents
import SwiftUI
import WidgetKit

struct NewTimelineTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PlannerNewTimelineTaskControl") {
            ControlWidgetButton(action: OpenNewTimelineTaskIntent()) {
                Label("New Timeline Task", systemImage: "plus.circle.fill")
            }
        }
        .displayName("Add Timeline Task")
        .description("Quickly schedule a new block on today's timeline.")
    }
}

struct NewInboxTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PlannerNewInboxTaskControl") {
            ControlWidgetButton(action: OpenNewInboxTaskIntent()) {
                Label("New Inbox Task", systemImage: "tray.and.arrow.down.fill")
            }
        }
        .displayName("Add Inbox Task")
        .description("Capture a task directly into your Inbox.")
    }
}

struct StartFocusControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PlannerStartFocusControl") {
            ControlWidgetButton(action: StartFocusQuickIntent()) {
                Label("Focus Now", systemImage: "timer")
            }
        }
        .displayName("Focus Now")
        .description("Start the Focus Timer for your active or upcoming block.")
    }
}
