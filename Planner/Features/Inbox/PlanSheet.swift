import SwiftUI

/// "Plan" for an Inbox task: one good time with one short reason, ready to take. Other times are
/// beneath it, "Not right?" finds a better one, and "Pick another time" opens the day's dial.
struct PlanSheet: View {
    private enum Page: Hashable { case dial }

    let plan: TaskPlan
    let onPlan: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var path: [Page] = []
    @State private var changing = false
    /// The height of what is in the sheet, so that it is no taller than it needs to be.
    @State private var listHeight: CGFloat = 522
    @State private var barHeight: CGFloat = 66

    private var fitted: CGFloat { listHeight + barHeight }

    var body: some View {
        NavigationStack(path: $path) {
            // The button is beneath the list and not over it, so the two heights add up.
            VStack(spacing: 0) {
                List {
                    Section { suggestion }
                        .listRowBackground(PlannerTheme.elevatedSurface)

                    Section {
                        Group {
                            ForEach(plan.others, id: \.time.id) { option in
                                otherTime(option)
                            }
                            NavigationLink("Pick another time", value: Page.dial)
                                .foregroundStyle(PlannerTheme.inkPrimary)
                        }
                        .listRowBackground(PlannerTheme.elevatedSurface)
                    } header: {
                        if !plan.others.isEmpty { Text("Other times") }
                    } footer: {
                        if plan.advisor.isNew { Text("Suggestions get better as you plan more tasks.") }
                    }
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(.compact)
                .contentMargins(.top, 8, for: .scrollContent)
                .scrollContentBackground(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    (geometry.contentSize.height + geometry.contentInsets.top).rounded(.up)
                } action: { _, height in
                    // The first readings come before the rows are laid out.
                    if height > 200 { listHeight = height }
                }
                PlanConfirmBar(plan: plan, action: confirm)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
            }
            .background(PlannerTheme.paperCanvas)
            .navigationTitle(plan.task.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if #available(iOS 26.0, *) {
                        Button("Cancel", systemImage: "xmark", role: .close) { dismiss() }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
                ToolbarItem(placement: .principal) { PlanTaskTitle(task: plan.task) }
            }
            .navigationDestination(for: Page.self) { _ in
                PlanDialPage(plan: plan, onPlan: confirm)
            }
        }
        .plannerSheetTint()
        // As tall as what is in it, and full height for the dial.
        .sheetHeight(path.isEmpty ? fitted : nil)
        .sheet(isPresented: $changing) { PlanChangeSheet(plan: plan) }
    }

    private func confirm() {
        onPlan()
        dismiss()
    }

    // MARK: The time put forward

    private var suggestion: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        let note = plan.note(at: plan.minute)

        return layout {
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.dayName)
                        .font(.headline)
                        .foregroundStyle(Color.plannerAppTint)
                    Text(plan.time)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(PlannerTheme.inkPrimary)
                        .contentTransition(.numericText())
                    PlanNote(text: note.text, isCaution: note.isCaution)
                        .font(.subheadline)
                }
                .accessibilityElement(children: .combine)

                Button("Not right?") { changing = true }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .padding(.top, 8)
                    .accessibilityHint("Finds a better time")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            MiniDayDial(date: plan.day, allTasks: plan.tasksWithThisOne, diameter: 132, highlight: plan.task.id)
        }
        .padding(.vertical, 6)
    }

    private func otherTime(_ option: TaskTiming.Option) -> some View {
        Button {
            AudioHapticEngine.shared.playSelectionTick()
            PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) { plan.choose(option) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(TaskTimingWords.title(of: option.time, in: plan.answer))
                    .font(.body.weight(.medium))
                    .foregroundStyle(PlannerTheme.inkPrimary)
                PlanNote(text: plan.rowLine(for: option), isCaution: TaskTimingWords.isCaution(option))
                    .font(.footnote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Puts this time forward")
    }
}

extension TaskTiming.Candidate {
    /// Which time it is, for a list.
    var id: String { "\(daysAway)-\(start)-\(host ?? "")" }
}

extension TaskPlan {
    /// The saved tasks and this one at its chosen time, for drawing the day. The copy is never saved.
    var tasksWithThisOne: [PlannerTask] {
        let copy = PlannerTask(
            id: task.id, title: task.title, iconName: task.iconName, dayKey: DayKeyFormatter.string(from: day),
            startMinuteOfDay: minute, durationMinutes: task.durationMinutes
        )
        copy.colorToken = task.colorToken
        return tasks.filter { $0.id != task.id } + [copy]
    }
}

/// The task's pill, name and length, in the sheet's bar.
private struct PlanTaskTitle: View {
    let task: PlannerTask
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let style = TaskColorStyle(token: task.colorToken)
        HStack(spacing: 8) {
            Image(systemName: task.iconName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(style.onBadgeColor(colorScheme: colorScheme))
                .frame(width: 26, height: 34)
                .background(style.badgeColor, in: .capsule)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(task.title)
                    .font(.headline)
                    .foregroundStyle(PlannerTheme.inkPrimary)
                Text(DayKeyFormatter.formatDuration(minutes: task.durationMinutes))
                    .font(.caption)
                    .foregroundStyle(PlannerTheme.inkSecondary)
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// What is said of a time, with a mark when it speaks against it.
struct PlanNote: View {
    let text: String
    let isCaution: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if isCaution {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
            Text(text)
                .foregroundStyle(PlannerTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(isCaution ? "Caution: \(text)" : text)
        }
    }
}

/// "Plan for Today, 19:00", at the foot of the sheet and of the dial's page.
struct PlanConfirmBar: View {
    let plan: TaskPlan
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Plan for \(plan.dayName), \(plan.time)")
                .fontWeight(.semibold)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(Color.plannerAppTint.fillUnderWhite)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

/// "Not right?": what should change about the time, and how tiring the task is.
private struct PlanChangeSheet: View {
    let plan: TaskPlan

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var change: TaskPlan.Change?
    @State private var tiring: Int?
    @State private var kind: TaskTiming.Kind?

    /// What the task takes, when the person changed it here.
    private var levels: [Int]? {
        guard let tiring, tiring != plan.tiring else { return nil }
        return plan.levels(tiring: tiring, kind: kind)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Form {
                    Section {
                        ForEach(TaskPlan.Change.allCases, id: \.self) { one in
                            Button {
                                change = change == one ? nil : one
                            } label: {
                                HStack {
                                    Text(name(one)).foregroundStyle(plan.canChange(one) ? PlannerTheme.inkPrimary : PlannerTheme.inkSecondary)
                                    Spacer()
                                    if change == one {
                                        Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true)
                                    }
                                }
                                .contentShape(.rect)
                            }
                            .disabled(!plan.canChange(one))
                            .accessibilityAddTraits(change == one ? .isSelected : [])
                        }
                    }
                    .listRowBackground(PlannerTheme.elevatedSurface)

                    Section {
                        Picker("How tiring", selection: $tiring) {
                            ForEach(1..<4, id: \.self) { Text(TaskTimingWords.name(ofLevel: $0)).tag(Int?.some($0)) }
                        }
                        .pickerStyle(.segmented)
                        if plan.kind == nil, tiring != nil {
                            // The name says nothing of it, so which kind is asked and not guessed.
                            Picker("Kind of effort", selection: $kind) {
                                Text("Choose").tag(TaskTiming.Kind?.none)
                                ForEach(TaskTiming.Kind.allCases, id: \.rawValue) {
                                    Text(TaskTimingWords.name($0)).tag(TaskTiming.Kind?.some($0))
                                }
                            }
                        }
                    } header: {
                        Text("How tiring is \(plan.task.title)?").textCase(nil)
                    } footer: {
                        Text("Used for every task called \(plan.task.title).")
                    }
                    .listRowBackground(PlannerTheme.elevatedSurface)
                }
                .listSectionSpacing(.compact)
                .contentMargins(.top, 8, for: .scrollContent)
                .scrollContentBackground(.hidden)
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) { plan.change(change, levels: levels) }
                    dismiss()
                } label: {
                    Text("Find another time").fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .tint(Color.plannerAppTint.fillUnderWhite)
                .disabled(change == nil && levels == nil)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .background(PlannerTheme.paperCanvas)
            .navigationTitle("What should change?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if #available(iOS 26.0, *) {
                        Button("Cancel", systemImage: "xmark", role: .close) { dismiss() }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
        .plannerSheetTint()
        .presentationDetents([.medium, .large])
        .onAppear { tiring = plan.tiring }
    }

    private func name(_ change: TaskPlan.Change) -> String {
        switch change {
        case .earlier: "Earlier in the day"
        case .later: "Later in the day"
        case .otherDay: "A different day"
        }
    }
}
