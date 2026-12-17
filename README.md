# Daywright

A native iOS day planner that finds the right time for each task. It pulls your calendars and other scheduling information into one place and shows your day as a clear, easy-to-read timeline.

---

## Vision

The app should be **easy to use**, and it should do more than add tasks and display them on a timeline.

**Smart scheduling.** When you create a task without a time, the app should look at the rest of your day and suggest when the task would fit best. That means:

- taking into account **your energy and preferences at different times of day**, for example:
  > Say that in the morning a person focuses heavily on performance, the afternoon is pretty chill, and the evening is laid back.
- suggesting **a suitable day and time** for the task
- recommending **moving or replacing other tasks** when that makes room for something more important

**One place for everything.** Calendars and other scheduling sources should feed straight into the timeline. **Calendar integration still needs to be done properly** (see [Where things stand](#where-things-stand)).

**Email integration (possible later addition).** The app could spot relevant items in your email and suggest when to prepare for them, for example:
> There's an email about my university exam next Sunday. Instead of me adding it to my calendar, the app adds it directly and suggests when to schedule preparation.

---

## Where things stand

| Goal area | What exists today | Gap to the goal |
|---|---|---|
| **Visual day timeline** | ✅ Day, week and month views. Drag and drop to reschedule, an all-day strip, an Inbox for unscheduled tasks, and free-time gaps with a "What's free?" prompt. | — |
| **Easy task entry** | ✅ Task editor with a natural-language parser: typing "gym 6pm 1h tomorrow" fills in the time, duration and day. Icons are suggested from the title. | — |
| **Calendar integration** | 🟡 **Partial, one-way import only.** Apple Calendar events and Apple Reminders from yesterday through the next two weeks are copied in as tasks when the app opens. | Nothing is written back to Calendar or Reminders. Events deleted in Calendar aren't removed. The two-week window is fixed. Changes aren't picked up live. You can't choose which calendars to include. Reminders completed in the app don't sync back. |
| **Energy awareness** | 🟡 Each task has a fixed energy rating, from "Deep Recharge" to "Heavy Effort". The app adds up a daily total and warns when you go over a limit. Wake and sleep times are collected during onboarding. | There's no **time-of-day energy profile** (intense mornings, relaxed evenings). Energy is only totalled; it isn't used to make decisions. |
| **Smart scheduling suggestions** | ❌ Not started. The Catch Up sheet only offers manual actions for overdue tasks: mark done, move to today, move to Inbox, or delete. | No suggestion of a best day or time for a task, and no recommendation to move or replace other tasks. |
| **Email integration** | ❌ Not started. | A possible later addition. |

**Also built:** Home Screen widgets (timeline, single task, Inbox), a focus timer with a Live Activity, Control Center buttons, Siri/App Shortcuts, notifications, Spotlight search, repeating tasks, subtasks, and JSON backup and restore.

---

## Pending work

1. **Energy and preferences profile.** Let users describe how their energy changes across the day (e.g. focused mornings, relaxed afternoons, laid-back evenings).
2. **Smart scheduling suggestions.** For tasks without a time, suggest a suitable day and time based on the day's existing tasks and the energy profile.
3. **Rearranging suggestions.** Recommend moving or replacing other tasks when that makes room.
4. **Full calendar integration.** Turn the current one-way import into proper integration (see the gaps in the table above).
5. **Email integration** *(later, optional).* Find relevant items such as upcoming exams and suggest when to schedule preparation.

---

## The name

Daywright is the public name, and it is one build setting: `APP_DISPLAY_NAME` in the project. Inside the code the app is simply `Planner` (targets, folders, type prefixes, and the bundle ID `com.arnavgupta.dayplanner`), so the public name can change without renaming anything.

## Tech stack

- **SwiftUI**, iOS 18+ (uses iOS 26 Liquid Glass when available)
- **SwiftData** for storage, shared with widgets through an App Group
- **EventKit** for the Calendar and Reminders import
- **WidgetKit / ActivityKit / App Intents** for widgets, the Live Activity, Control Center buttons and shortcuts
- **Swift Testing** for unit tests

## Project layout

```
Planner/             The app
  Models/            PlannerTask & TaskSubtask (SwiftData)
  Features/          Timeline, Inbox, TaskEditor, Focus, Energy, CatchUp, Settings, Onboarding, Navigation
  Services/          Timeline layout, calendar import, notifications, title parser, backups, Spotlight
  DesignSystem/      Theme, typography, motion, haptics, glass styling
PlannerShared/       Code shared by the app and widgets (snapshot store, intents, Live Activity model)
PlannerWidgets/      Widget extension
PlannerTests/        Unit tests
Support/             Entitlements and the widget Info.plist
```

## Running it

1. Open `Planner.xcodeproj` in Xcode.
2. Select the **Planner** scheme and an iPhone simulator, then press **Run** (⌘R).
3. Run the tests with **⌘U**.

In debug builds, add the launch argument `-demoTimeline` (Product → Scheme → Edit Scheme → Arguments) to start with sample tasks in memory.
