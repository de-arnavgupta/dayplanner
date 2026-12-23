import SwiftUI

/// A day on the calendar and, for a timed task, its start: "Pick a Time" for a late task, and
/// "Plan" for an Inbox task. Opens on the next free time, so a confirm alone takes it.
///
/// Given an `advisor`, it opens on the time the timing engine puts first, and lists the engine's
/// options above the pickers when there is more to say than "the next free time". What the task is
/// taken to take is shown and can be changed, and the times are worked out again at once.
struct PickTimeSheet: View {
    /// What the sheet does: moves a late task, or plans an Inbox one.
    enum Purpose {
        case move, plan
    }

    /// An entry on the day whose guessed effort a reason rests on.
    private struct Entry: Equatable {
        var title: String
        var minutes: Int
        var levels: [Int]
    }

    let title: String
    /// False for an all-day task: only the day is picked.
    let pickTime: Bool
    var purpose: Purpose = .move
    let onPick: (_ day: Date, _ minute: Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var when: Date
    private let advisor: TaskTimingAdvisor?
    /// The engine's options over the days the app looks at, when the sheet was given a way to ask.
    @State private var answer: TaskTimingGatherer.Answer?
    /// The options for a day the person picked on the calendar, kept only while there is something
    /// to say about that day. Otherwise the app's own list stays, so the rows do not come and go
    /// under the calendar as days are tapped.
    @State private var dayAnswer: TaskTimingGatherer.Answer?
    /// The time the sheet put forward itself. While `when` is still this, the person has not
    /// picked a time, and a better one may take its place.
    @State private var putForward: Date
    /// What the task is taken to take: Body, Mind, People, each 0 to 3.
    @State private var levels: [Int]
    /// The person set the levels in this sheet.
    @State private var didSetLevels = false
    /// The sheet opened asking what the task takes.
    @State private var asked: Bool
    @State private var showsEffort: Bool
    /// The entry whose guessed effort a reason rests on, kept once shown so it does not jump away.
    @State private var entry: Entry?
    @State private var showsEntry = false
    @State private var question: TaskTiming.PatternQuestion?

    init(
        title: String,
        startingAt start: Date,
        pickTime: Bool,
        purpose: Purpose = .move,
        advisor: TaskTimingAdvisor? = nil,
        onPick: @escaping (_ day: Date, _ minute: Int) -> Void
    ) {
        self.title = title
        self.pickTime = pickTime
        self.purpose = purpose
        self.onPick = onPick
        let advisor = pickTime ? advisor : nil
        self.advisor = advisor
        let answer = advisor?.answer()
        // Nothing fits on any day looked at: the next free time, as before.
        let opening = answer.flatMap { answer in answer.options.first.map { answer.date(of: $0.time) } } ?? start
        _answer = State(initialValue: answer)
        _when = State(initialValue: opening)
        _putForward = State(initialValue: opening)
        _levels = State(initialValue: answer?.profile.levels ?? [0, 0, 0])
        _asked = State(initialValue: answer?.asks ?? false)
        _showsEffort = State(initialValue: answer?.asks ?? false)
        _entry = State(initialValue: answer.flatMap { Self.guessedEntry(in: $0, advisor: advisor) })
        _question = State(initialValue: advisor?.patternQuestion)
    }

    var body: some View {
        let today = Calendar.current.startOfDay(for: .now)

        NavigationStack {
            Form {
                if let shown = dayAnswer ?? answer, Self.hasSomethingToSay(shown) {
                    Section {
                        ForEach(Array(shown.options.enumerated()), id: \.offset) { index, option in
                            timeRow(option, reason: Self.reasons(in: shown) { advisor?.examples(on: $0) ?? [] }[index], in: shown)
                        }
                    }
                }
                if let ride = answer?.rideToAskAbout {
                    Section {
                        Text(TaskTimingWords.rideQuestion(ride))
                        Button("Yes") { answerRide(ride, hasRoom: true) }
                        Button("No") { answerRide(ride, hasRoom: false) }
                    } footer: {
                        Text("Asked once. If yes, calls can be suggested during it.")
                    }
                }
                if let answer, advisor != nil {
                    Section {
                        DisclosureGroup(isExpanded: $showsEffort) {
                            EffortPickers(levels: taskLevels)
                        } label: {
                            LabeledContent("What It Takes", value: TaskTimingWords.summary(of: didSetLevels ? TaskTiming.Profile(levels: levels) : answer.profile))
                        }
                        if let entry {
                            DisclosureGroup(isExpanded: $showsEntry) {
                                EffortPickers(levels: entryLevels)
                            } label: {
                                LabeledContent(entry.title, value: TaskTimingWords.summary(of: TaskTiming.Profile(levels: entry.levels)))
                            }
                        }
                    } footer: {
                        Text(didSetLevels ? "You set this. It is used for tasks with the same name." : TaskTimingWords.source(of: answer.profile, asks: answer.asks))
                    }
                }
                if let question {
                    Section {
                        Text(TaskTimingWords.patternQuestion(question))
                        Button("Yes") { answerPattern(.yes, question) }
                        Button("No") { answerPattern(.no, question) }
                        Button("Not Now") { answerPattern(nil, question) }
                        // A pattern has a rung, so it can be right for less, or for more, than was asked.
                        Menu("Something Else") {
                            if let only = TaskTimingWords.onlyThisOne(question) {
                                Button(only) { settle(question) { $0.narrow(question) } }
                            }
                            if let advisor, let wider = advisor.wider(than: question) {
                                Button(TaskTimingWords.moreThanThat(wider, examples: advisor.examples(on: wider))) {
                                    settle(question) { $0.widen(question) }
                                }
                            }
                            Button("Do Not Use This", role: .destructive) {
                                settle(question) { $0.doNotUse(question.found.pattern) }
                            }
                        }
                    } footer: {
                        Text("Counted from the times you gave tasks. Asked once.")
                    }
                }
                Section {
                    DatePicker("Day", selection: $when, in: today..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    if pickTime {
                        DatePicker("Starts", selection: $when, displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text(purpose == .move
                         ? "Moves \u{201C}\(title)\u{201D} here."
                         : "Plans \u{201C}\(title)\u{201D} here. It leaves the Inbox.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(PlannerTheme.paperCanvas)
            .onChange(of: Calendar.current.startOfDay(for: when)) { _, day in
                dayChanged(to: day)
            }
            .navigationTitle(purpose == .move ? "Pick a Time" : "Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if #available(iOS 26.0, *) {
                        Button("Cancel", systemImage: "xmark", role: .close) { dismiss() }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetConfirmButton(title: purpose == .move ? "Move" : "Plan") {
                        let calendar = Calendar.current
                        let day = calendar.startOfDay(for: when)
                        let minute = DayKeyFormatter.minuteOfDay(from: when)
                        if let advisor, let answer {
                            // What they chose among the times that were open is what the method learns from.
                            advisor.picked(day: day, minute: minute, in: answer)
                            if asked, !didSetLevels { advisor.wavedAway() }
                        }
                        onPick(day, minute)
                        dismiss()
                    }
                }
            }
        }
        .plannerSheetTint()
        .presentationDetents([.large])
    }

    // MARK: Suggested times

    /// One next free time with nothing known for or against it is what the sheet already opens on,
    /// so it is not listed: the sheet then looks as it always has.
    static func hasSomethingToSay(_ answer: TaskTimingGatherer.Answer) -> Bool {
        answer.options.count > 1 || answer.options.contains { $0.reason != nil }
    }

    /// What each option says, in order. Something in an option's favour is said once: a later
    /// option with the very same words goes without. A caution is said on every time it is about.
    static func reasons(in answer: TaskTimingGatherer.Answer, examples: (TaskTiming.Rung) -> [String] = { _ in [] }) -> [String?] {
        var said: Set<String> = []
        return answer.options.map { option in
            guard let reason = TaskTimingWords.reason(for: option, in: answer, examples: examples) else { return nil }
            if TaskTimingWords.isCaution(option) { return reason }
            return said.insert(reason).inserted ? reason : nil
        }
    }

    /// One time the engine offers: its day and time, where it sits, and what speaks for or against
    /// it. A tap picks it; the pickers below follow.
    private func timeRow(_ option: TaskTiming.Option, reason: String?, in answer: TaskTimingGatherer.Answer) -> some View {
        let date = answer.date(of: option.time)
        let isPicked = Calendar.current.isDate(date, equalTo: when, toGranularity: .minute)
        let isCaution = TaskTimingWords.isCaution(option)
        return Button {
            when = date
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(TaskTimingWords.title(of: option.time, in: answer))
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("\(TaskTimingWords.label(option.label)) \u{00B7} \(TaskTimingWords.place(of: option.time, in: answer))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let reason {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            if isCaution {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .accessibilityHidden(true)
                            }
                            Text(reason)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(isCaution ? "Caution: \(reason)" : reason)
                        }
                        .font(.footnote)
                    }
                }
                Spacer(minLength: 0)
                if isPicked {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    /// The person picked a day on the calendar that none of the options is on. If there is
    /// something to say about that day, the options become that day's; if not, the app's own list
    /// stays. Their time is left as they set it.
    private func dayChanged(to day: Date) {
        guard let advisor, let shown = dayAnswer ?? answer else { return }
        let calendar = Calendar.current
        let alreadyShown = shown.options.contains { calendar.isDate(shown.date(of: $0.time), inSameDayAs: day) }
        guard !alreadyShown else { return }
        let forDay = advisor.answer(chosenDay: day)
        withAnimation { dayAnswer = Self.hasSomethingToSay(forDay) ? forDay : nil }
    }

    // MARK: What it takes

    /// The entry a shown reason rests on, when that entry's effort is only a guess.
    private static func guessedEntry(in answer: TaskTimingGatherer.Answer, advisor: TaskTimingAdvisor?) -> Entry? {
        let causes = answer.options.compactMap(\.time.cause) + [answer.first?.cause].compactMap { $0 }
        guard let cause = causes.first(where: \.isGuessed), let advisor else { return nil }
        let profile = advisor.effort(ofEntryNamed: cause.title, minutes: cause.minutes)
        return Entry(title: cause.title, minutes: cause.minutes, levels: profile.levels)
    }

    /// The task's three levels. Setting one is the person's word on all three, and the times are
    /// worked out again at once.
    private var taskLevels: Binding<[Int]> {
        Binding {
            levels
        } set: { new in
            guard new != levels || !didSetLevels else { return }
            levels = new
            didSetLevels = true
            advisor?.setEffort(new)
            refresh()
        }
    }

    private var entryLevels: Binding<[Int]> {
        Binding {
            entry?.levels ?? [0, 0, 0]
        } set: { new in
            guard var changed = entry, new != changed.levels else { return }
            changed.levels = new
            entry = changed
            advisor?.setEffort(new, forEntryNamed: changed.title, minutes: changed.minutes)
            refresh()
        }
    }

    /// Something the person said changed what is known: the times are worked out again. If they
    /// have not picked a time themself, the sheet moves to the one now put first.
    private func refresh() {
        guard let advisor else { return }
        let untouched = when == putForward
        let fresh = advisor.answer()
        withAnimation {
            answer = fresh
            dayAnswer = nil
            if entry == nil { entry = Self.guessedEntry(in: fresh, advisor: advisor) }
            if untouched, let top = fresh.options.first {
                when = fresh.date(of: top.time)
                putForward = when
            }
        }
        // A time the person set themself stays, and its day's own options show if it has any.
        if !untouched {
            dayChanged(to: Calendar.current.startOfDay(for: when))
        }
    }

    // MARK: Questions

    private func answerRide(_ ride: String, hasRoom: Bool) {
        advisor?.setRoom(hasRoom, forEntryNamed: ride)
        refresh()
    }

    private func answerPattern(_ reply: TaskTiming.PatternAnswer?, _ asked: TaskTiming.PatternQuestion) {
        settle(asked) { $0.answerPattern(reply, to: asked.found.pattern) }
    }

    /// The question was answered one way or another: it goes, and the times are worked out again.
    private func settle(_ asked: TaskTiming.PatternQuestion, _ tell: (TaskTimingAdvisor) -> Void) {
        guard let advisor else { return }
        tell(advisor)
        withAnimation { question = nil }
        refresh()
    }
}

/// Body, Mind and People, each none to heavy. All three are shown, the ones at none too, so the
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
