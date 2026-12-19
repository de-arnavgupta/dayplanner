import AppIntents
import SwiftUI
import WidgetKit

struct NewTimelineTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PlannerNewTimelineTaskControl") {
            ControlWidgetButton(action: OpenNewTimelineTaskIntent()) {
                Label("Add Task", systemImage: "plus.circle.fill")
            }
        }
        .displayName("Add Task")
        .description("Adds a task to today at the next free time.")
    }
}

struct NewInboxTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "PlannerNewInboxTaskControl") {
            ControlWidgetButton(action: OpenNewInboxTaskIntent()) {
                Label("Add to Inbox", systemImage: "tray.and.arrow.down.fill")
            }
        }
        .displayName("Add to Inbox")
        .description("Adds a task to Inbox, without a day or time.")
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
        .description("Starts Focus on the task under way, or the next one.")
    }
}
