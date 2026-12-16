import SwiftUI

struct FreeTimeGapRow: View {
    let gap: FreeTimeGap
    let density: TimelineDensityMode
    let accentColor: Color
    let onTapGap: () -> Void

    @State private var isPressed = false

    var body: some View {
        HStack(spacing: 0) {
            if density != .minimal {
                Spacer().frame(width: 54)
            }

            // Dotted vertical spine across free time
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: 22, y: 0))
                    path.addLine(to: CGPoint(x: 22, y: gap.height))
                }
                .stroke(
                    StructTheme.spineLine,
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4])
                )
            }
            .frame(width: 44, height: gap.height)
            .padding(.trailing, 10)

            if density == .full {
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    onTapGap()
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Text("\(DayKeyFormatter.formatDuration(minutes: gap.durationMinutes))—")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(StructTheme.inkSecondary)
                            + Text("What's free?")
                                .font(.caption.weight(.regular))
                                .foregroundStyle(StructTheme.inkTertiary)
                        }
                        // Knock out the now-line where it crosses the label (it runs beneath the rows).
                        .background {
                            StructTheme.paperCanvas
                                .padding(.horizontal, -4)
                                .padding(.vertical, -2)
                        }

                        if gap.height >= 54 {
                            Label("Add Task", systemImage: "plus.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(StructTheme.secondarySurface, in: .capsule)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .scaleEffect(isPressed ? 0.98 : 1.0)
                }
                .buttonStyle(.plain)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in isPressed = true }
                        .onEnded { _ in isPressed = false }
                )
                .accessibilityLabel("Schedule task in \(DayKeyFormatter.formatDuration(minutes: gap.durationMinutes)) free time starting at \(DayKeyFormatter.formatTime(minuteOfDay: gap.startMinute))")
            } else {
                Spacer()
            }
        }
        .frame(height: gap.height)
        .padding(.trailing, 16)
        .padding(.leading, density == .minimal ? 10 : 8)
    }
}
