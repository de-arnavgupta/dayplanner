import SwiftData
import SwiftUI

/// Colours to pick by sight: a circle for each, the chosen one ticked, as Reminders picks a list's
/// colour. VoiceOver reads each by name.
struct ColorCircleGrid: View {
    let choices: [TaskPaletteColor]
    @Binding var selection: TaskPaletteColor

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // One even row for up to eight; more fill two rows equally, never leaving one alone.
        let perRow = choices.count <= 8 ? choices.count : (choices.count + 1) / 2
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: max(1, perRow)), spacing: 12) {
            ForEach(choices) { color in
                let isSelected = color == selection
                Button {
                    AudioHapticEngine.shared.playSelectionTick()
                    PlannerMotion.run(PlannerMotion.quick, reduceMotion: reduceMotion) { selection = color }
                } label: {
                    Circle()
                        .fill(TaskColorStyle(token: color.rawValue).badgeColor)
                        .frame(width: 30, height: 30)
                        .overlay {
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(.white)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        // The chosen one has a ring around it, so it reads without the tick too.
                        .padding(3)
                        .overlay {
                            Circle()
                                .strokeBorder(PlannerTheme.inkPrimary.opacity(isSelected ? 0.9 : 0), lineWidth: 2)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.colorName)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

extension TaskPaletteColor {
    /// The plain name VoiceOver reads for a colour circle.
    var colorName: String {
        switch self {
        case .coral: "Rose"
        case .peach: "Peach"
        case .butter: "Amber"
        case .sage: "Green"
        case .sky: "Blue"
        case .lavender: "Lilac"
        case .clay: "Clay"
        case .plum: "Plum"
        case .stone: "Stone"
        case .slate: "Slate"
        }
    }
}

/// Settings › Categories: the seven kinds of task, each with its colour and symbol, and how many
/// tasks are of that kind. A colour or symbol picked here reaches every task of the kind at once.
struct CategoriesSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var tasks: [PlannerTask]

    var body: some View {
        List {
            Section {
                ForEach(TaskCategory.allCases) { category in
                    NavigationLink {
                        CategoryDetailView(category: category) { apply() }
                    } label: {
                        LabeledContent {
                            Text(count(of: category), format: .number)
                                .monospacedDigit()
                        } label: {
                            Label {
                                Text(category.name)
                            } icon: {
                                CategoryBadge(category: category, size: 28)
                            }
                        }
                    }
                    .accessibilityValue(count(of: category) == 1 ? "1 task" : "\(count(of: category)) tasks")
                }
            } footer: {
                Text("Each kind of task keeps one color everywhere: on the dial, in the list and in widgets. A new task's kind is guessed from its title, and can be changed in the task.")
            }

            if CategoryStyle.isChanged {
                Section {
                    Button("Use the Standard Colors and Symbols") {
                        CategoryStyle.reset()
                        apply()
                    }
                }
            }
        }
        .id(CategoryStyleChanges.shared.count)
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func count(of category: TaskCategory) -> Int {
        tasks.filter { !$0.isBookendAnchor && !$0.isHiddenLocally && $0.category == category }.count
    }

    /// Every task takes its kind's colour as it now is.
    private func apply() {
        TaskCategorizing.assignMissing(tasks, in: modelContext)
        CategoryStyleChanges.shared.changed()
    }
}

/// A category's symbol in white on its colour.
struct CategoryBadge: View {
    let category: TaskCategory
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(TaskColorStyle(token: category.colorToken).badgeColor, in: .circle)
            .accessibilityHidden(true)
    }
}

/// One category: its colour, picked from the circles, and its symbol, picked from the symbols.
private struct CategoryDetailView: View {
    let category: TaskCategory
    let onChange: () -> Void

    @State private var color: TaskPaletteColor
    @State private var symbol: String
    @State private var showsSymbols = false

    init(category: TaskCategory, onChange: @escaping () -> Void) {
        self.category = category
        self.onChange = onChange
        _color = State(initialValue: category.palette)
        _symbol = State(initialValue: category.symbol)
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Spacer()
                    Image(systemName: symbol)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(TaskColorStyle(token: color.rawValue).badgeColor, in: .circle)
                        .contentTransition(.symbolEffect(.replace))
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .accessibilityHidden(true)
            }

            Section {
                ColorCircleGrid(choices: TaskPaletteColor.allCases, selection: $color)
            } header: {
                Text("Color")
            } footer: {
                Text("Picking a color another category has swaps the two, so a color still means one kind of task.")
            }

            Section {
                Button {
                    showsSymbols = true
                } label: {
                    LabeledContent("Symbol") {
                        Image(systemName: symbol)
                            .foregroundStyle(TaskColorStyle(token: color.rawValue).badgeColor.readable())
                    }
                }
                .tint(PlannerTheme.inkPrimary)
            } footer: {
                Text("Shown beside the name when you choose a task's category.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: color) { _, new in
            CategoryStyle.setColor(new, for: category)
            onChange()
        }
        .onChange(of: symbol) { _, new in
            CategoryStyle.setSymbol(new, for: category)
            onChange()
        }
        .sheet(isPresented: $showsSymbols) {
            IconPickerSheet(selectedSymbol: $symbol, accentColor: TaskColorStyle(token: color.rawValue).badgeColor)
        }
    }
}

/// Settings › Privacy: what the app keeps, where, and what it reads, in plain sentences.
struct PrivacyView: View {
    var body: some View {
        List {
            section("Your tasks stay on this iPhone",
                    "Everything you plan is kept on this iPhone, in the app's own storage. There is no account, and the app sends nothing to anyone.")
            section("Calendar and Reminders",
                    "Only after you allow it, events and reminders are read so they can be copied in. An event you move, rename or delete here is changed in Calendar too, which then syncs it as it always does. You can turn this off at any time in Settings.")
            section("Alerts",
                    "Alerts are set on this iPhone and delivered by iOS. Nothing is sent through a server.")
            section("Siri and widgets",
                    "Siri, Shortcuts and widgets read the day's tasks on this iPhone, to answer and to draw the day.")
            section("Backups",
                    "A copy of your tasks is saved each day in the app's own files. It goes wherever this iPhone is backed up. An exported file goes only where you send it.")
            section("No tracking",
                    "No analytics, no ads, no tracking.")
        }
        .scrollContentBackground(.hidden)
        .background(PlannerTheme.paperCanvas)
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, _ body: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(body).foregroundStyle(PlannerTheme.inkSecondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }
}
