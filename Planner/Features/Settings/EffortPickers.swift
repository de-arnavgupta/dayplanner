import SwiftUI

/// Physical, Mental and Social, each none to heavy. All three are shown, the ones at none too, so the
/// person can say which kind something takes.
struct EffortPickers: View {
    @Binding var levels: [Int]

    var body: some View {
        ForEach(TaskTiming.Kind.allCases, id: \.rawValue) { kind in
            Picker(TaskTimingWords.name(kind), selection: level(kind)) {
                ForEach(0..<4, id: \.self) { level in
                    Text(TaskTimingWords.name(ofLevel: level)).tag(level)
                }
            }
        }
    }

    private func level(_ kind: TaskTiming.Kind) -> Binding<Int> {
        Binding {
            levels[kind.rawValue]
        } set: { new in
            var changed = levels
            changed[kind.rawValue] = new
            levels = changed
        }
    }
}
