import SwiftUI

struct FreeTimeGapRow: View {
    let gap: FreeTimeGap
    let density: TimelineDensityMode
    let accentColor: Color
    /// Share of the gap already behind "now": that part of the spine is drawn solid in the accent.
    var elapsedFraction: Double = 0
    /// Today's current minute, or nil on other days.
    var nowMinute: Int? = nil
    let onTapGap: () -> Void

    @State private var isPressed = false

    var body: some View {
        HStack(spacing: 0) {
            if density != .minimal {
                Spacer().frame(width: 54)
            }

            // Spine across free time: solid accent for time already passed, dotted grey for time ahead.
            // Solid vs dotted keeps past/future readable without relying on colour alone.
            ZStack {
                let splitY = gap.height * elapsedFraction
                if splitY > 0 {
                    Path { path in
                        path.move(to: CGPoint(x: 22, y: 0))
                        path.addLine(to: CGPoint(x: 22, y: splitY))
                    }
                    .stroke(accentColor.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                if splitY < gap.height {
                    Path { path in
                        path.move(to: CGPoint(x: 22, y: splitY))
                        path.addLine(to: CGPoint(x: 22, y: gap.height))
                    }
                    .stroke(
                        StructTheme.spineLine,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4])
                    )
                }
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
        .overlay(alignment: .topLeading) {
            if let nowMinute, elapsedFraction > 0, elapsedFraction < 1 {
                NowMarker(minute: nowMinute, showsTime: density != .minimal, showsDot: true)
                    .offset(y: gap.height * elapsedFraction)
            }
        }
        .padding(.trailing, 16)
        .padding(.leading, density == .minimal ? 10 : 8)
    }
}

/// "Now" on the timeline: a bold time in the time column, plus a dot on the spine with a short tick.
/// Drawn inside the row that contains the current time so it always meets the spine's colour change.
/// Laid out against a row's leading edge (time column 54pt wide, spine centred 22pt after it).
struct NowMarker: View {
    let minute: Int
    let showsTime: Bool
    let showsDot: Bool

    var body: some View {
        HStack(spacing: 0) {
            if showsTime {
                Text(DayKeyFormatter.formatTime(minuteOfDay: minute))
                    .font(.caption2.weight(.heavy).monospacedDigit())
                    .foregroundStyle(StructTheme.liveIndicator)
                    .padding(.horizontal, 3)
                    .background(StructTheme.paperCanvas, in: .rect(cornerRadius: 4))
                    .frame(width: 46, alignment: .trailing)
                    .padding(.trailing, 8)
            }
            if showsDot {
                Circle()
                    .fill(StructTheme.liveIndicator)
                    .frame(width: 10, height: 10)
                    .padding(.leading, 17)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [StructTheme.liveIndicator.opacity(0.6), StructTheme.liveIndicator.opacity(0)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 36, height: 1.5)
            }
        }
        .frame(height: 16)
        .offset(y: -8)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now, \(DayKeyFormatter.formatTime(minuteOfDay: minute))")
    }
}
