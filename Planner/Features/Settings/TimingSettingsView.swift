import SwiftUI

/// Settings › Suggested Times: everything the timing method has learned of the person, in plain
/// words, each with a way to change it or remove it. A pattern is given as what was counted, with
/// the times behind it one tap away, and nothing is used that is not listed here.
struct TimingSettingsView: View {
    var store: TaskTimingStore = .shared
    /// The week an answer given here belongs to.
    var now: () -> Date = Date.init

    @State private var confirmsForget = false

    var body: some View {
        let learned = store.memory.learned
        List {
            if !learned.isEmpty {
                if !learned.efforts.isEmpty { effortSection(learned.efforts) }
                if !learned.rooms.isEmpty { roomSection(learned.rooms) }
                if !learned.patterns.isEmpty { patternSection(learned.patterns) }
                if !learned.leanings.isEmpty { leaningSection(learned.leanings, looked: learned.looked) }
                countingSection(learned)
                forgetSection
            }
        }
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .overlay {
            if learned.isEmpty {
                ContentUnavailableView(
                    "Nothing Learned Yet",
                    systemImage: "clock",
                    description: Text("When you plan a task from the Inbox, what you say it takes and the time you choose are kept here.")
                )
            }
        }
        .navigationTitle("Suggested Times")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: What tasks take

    private func effortSection(_ rows: [TaskTiming.Learned.EffortRow]) -> some View {
        Section {
            ForEach(rows) { row in
                DisclosureGroup {
                    EffortPickers(levels: Binding {
                        row.levels
                    } set: { levels in
                        store.change { $0.correct(levels, for: TaskTiming.ActivityFacts(title: row.title, minutes: 0)) }
                    })
                    Button("Forget This", role: .destructive) {
                        store.change { $0.forgetEffort(named: row.id) }
                    }
                } label: {
                    LabeledContent(row.title, value: TaskTimingWords.summary(of: TaskTiming.Profile(levels: row.levels)))
                }
            }
            .onDelete { offsets in
                let names = offsets.map { rows[$0].id }
                store.change { memory in names.forEach { memory.forgetEffort(named: $0) } }
            }
        } header: {
            Text("What Tasks Take").note()
        } footer: {
            Text("You set these. Each is used for tasks and events with the same name. Forget one and it is guessed from its name again.")
                .note()
        }
    }

    // MARK: Places for calls

    private func roomSection(_ rows: [TaskTiming.Learned.RoomRow]) -> some View {
        Section {
            ForEach(rows) { row in
                Picker(row.title, selection: Binding {
                    row.hasRoom
                } set: { hasRoom in
                    store.change { $0.setRoom(hasRoom, forEntryNamed: row.title) }
                }) {
                    Text(TaskTimingWords.room(true)).tag(true)
                    Text(TaskTimingWords.room(false)).tag(false)
                }
            }
            .onDelete { offsets in
                let names = offsets.map { rows[$0].id }
                store.change { memory in names.forEach { memory.forgetRoom(named: $0) } }
            }
        } header: {
            Text("Rides").note()
        } footer: {
            Text("A call can be suggested during one that is good for calls. Swipe one away and you are asked again when a call could go there.")
                .note()
        }
    }

    // MARK: Patterns

    /// Patterns sure enough to state, and those the person answered about.
    private func patternSection(_ rows: [TaskTiming.PatternRow]) -> some View {
        Section {
            ForEach(rows) { row in patternLink(row) }
        } header: {
            Text("What Your Choices Show").note()
        } footer: {
            Text("Counted from the times you gave tasks, against the other times that were open. Each is a count and not a rule, and may be given as a reason with its count. Open one to see the times behind it, or to change it.")
                .note()
        }
    }

    /// Patterns that only nudge the order of times.
    private func leaningSection(_ rows: [TaskTiming.PatternRow], looked: Int) -> some View {
        Section {
            DisclosureGroup("Not Sure Yet (\(rows.count))") {
                ForEach(rows) { row in patternLink(row) }
            }
        } footer: {
            Text("Out of \(TaskTimingWords.patternsLookedAt(looked)) looked at, these fit your choices a little. Some will be chance. They nudge the order of times and are never given as a reason.")
                .note()
        }
    }

    private func patternLink(_ row: TaskTiming.PatternRow) -> some View {
        NavigationLink {
            TimingPatternView(pattern: row.found.pattern, store: store, now: now)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(TaskTimingWords.patternTitle(row))
                Text(TaskTimingWords.patternNote(row))
                    .plannerText(.footnote)
                    .foregroundStyle(PlannerTheme.inkSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: How it counts

    private func countingSection(_ learned: TaskTiming.Learned) -> some View {
        Section {
            LabeledContent("Tiredness", value: TaskTimingWords.tiredness(usesOneNumber: learned.usesOneNumber))
            LabeledContent("Weights", value: TaskTimingWords.weights(learned.weights))
            LabeledContent("Times You Chose", value: TaskTimingWords.timesChosen(learned.episodes))
        } header: {
            Text("How It Counts").note()
        } footer: {
            Text(TaskTimingWords.tirednessNote(usesOneNumber: learned.usesOneNumber)
                + (TaskTimingWords.weightsNote(learned.weights).map { " " + $0 } ?? "")
                + " The last \(TaskTiming.Memory.Limit.episodesKept) times you gave a task are kept, each with the other times that were open, to learn from.")
                .note()
        }
    }

    private var forgetSection: some View {
        Section {
            Button("Forget Everything", role: .destructive) { confirmsForget = true }
                // On the button, so the system shows the question beside it.
                .confirmationDialog("Forget everything learned?", isPresented: $confirmsForget, titleVisibility: .visible) {
                    Button("Forget Everything", role: .destructive) {
                        store.change { $0.forgetEverything() }
                    }
                } message: {
                    Text("What you said tasks take, your answers, the times you chose and everything found in them are removed. Your tasks stay as they are.")
                }
        } footer: {
            Text("Suggestions start again from a task's name alone. Your tasks are not changed.")
                .note()
        }
    }
}

/// One pattern: what was counted, every time behind the count, and what the person can say of it.
struct TimingPatternView: View {
    let pattern: TaskTiming.Pattern
    var store: TaskTimingStore = .shared
    var now: () -> Date = Date.init

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let learned = store.memory.learned
        let row = (learned.patterns + learned.leanings).first { $0.found.pattern == pattern }
        let instances = store.memory.instances(of: pattern)
        List {
            if let row {
                Section {
                    Text(TaskTimingWords.patternTitle(row))
                        .font(.headline)
                    Text(TaskTimingWords.patternNote(row))
                        .foregroundStyle(PlannerTheme.inkSecondary)
                }
                Section {
                    choices(row)
                }
            }
            if !instances.isEmpty {
                Section {
                    ForEach(instances) { instance in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(instance.name)
                            Text("\(Date(timeIntervalSinceReferenceDate: instance.at).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) \u{00B7} \(TaskTimingWords.instance(instance))")
                                .plannerText(.footnote)
                                .foregroundStyle(PlannerTheme.inkSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("The Times Behind It").foregroundStyle(PlannerTheme.inkSecondary)
                } footer: {
                    Text("Each is a time you gave a task when a time like this was open and so were others.")
                        .foregroundStyle(PlannerTheme.inkSecondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .navigationTitle("Pattern")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func choices(_ row: TaskTiming.PatternRow) -> some View {
        let week = TaskTiming.week(of: now())
        switch row.standing {
        case .reliable, .confirmed, .saidNo:
            if row.standing != .confirmed {
                Button("That Is Right") { store.change { $0.answer(.yes, to: pattern, week: week) } }
            }
            if row.standing != .saidNo {
                Button("Not Right") { store.change { $0.answer(.no, to: pattern, week: week) } }
            }
            if row.standing != .saidNo, pattern.rung.level != .name, let example = row.examples.first {
                Button("Only \(example)") { store.change { $0.narrow(pattern, to: example, week: week) } }
            }
            if row.standing != .saidNo, let wider = store.memory.wider(than: pattern, example: row.examples.first) {
                Button(TaskTimingWords.moreThanThat(wider, examples: store.memory.examples(on: wider))) {
                    store.change { $0.widen(pattern, example: row.examples.first, week: week) }
                }
            }
            doNotUse
        case .unsure:
            doNotUse
        case .notUsed:
            Button("Use Again") { store.change { $0.useAgain(pattern) } }
        }
    }

    private var doNotUse: some View {
        Button("Do Not Use This", role: .destructive) {
            store.change { $0.doNotUse(pattern) }
            dismiss()
        }
    }
}

private extension View {
    /// Headings and footers in the app's secondary ink, as on the Settings list.
    func note() -> some View {
        foregroundStyle(PlannerTheme.inkSecondary)
    }
}
