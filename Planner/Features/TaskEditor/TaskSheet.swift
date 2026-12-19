import SwiftUI

/// The sheet a task opens in: for a new task, the task sheet at its quick height; for one that
/// exists, a sheet to read it, with the same task sheet one tap away (MAJ-4.1).
struct TaskSheet: View {
    let presentation: TaskEditorPresentation
    var onSaved: ((_ dayKey: String?) -> Void)?

    var body: some View {
        if presentation.taskID == nil {
            TaskEditorSheet(presentation: presentation, onSaved: onSaved)
        } else {
            TaskReadSheet(presentation: presentation, onSaved: onSaved)
        }
    }
}
