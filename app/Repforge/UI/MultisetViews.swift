import SwiftUI

// Multisets: saved sequences of sets that are logged together. Copied from the original app's
// screens (captures in the scratchpad "o26" folder). Templates live on this device only, in
// UserDefaults, and are not part of backups yet. Recording uses the normal set store.

// MARK: Model

struct MultisetTemplate: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Hashable, Sendable {
        case superset, dropset, checkmark, custom

        var title: String {
            switch self {
            case .superset: "Superset"
            case .dropset: "Dropset"
            case .checkmark: "Checkmark"
            case .custom: "Custom"
            }
        }
        var symbol: String {
            switch self {
            case .superset: "point.3.filled.connected.trianglepath.dotted"
            case .dropset: "arrow.down.right"
            case .checkmark: "checkmark"
            case .custom: "square.3.layers.3d.down.right"
            }
        }
        var color: Color {
            switch self {
            case .superset: Theme.red
            case .dropset: Theme.blue
            case .checkmark: Theme.green
            case .custom: Theme.red
            }
        }
        var blurb: String {
            switch self {
            case .superset: "Two or more exercises back to back, minimal rest between."
            case .dropset: "One exercise, dropping the weight each set, minimal rest between."
            case .checkmark: "A sequence of sets you check off, resting between each."
            case .custom: "Start from scratch."
            }
        }
    }

    struct Step: Codable, Hashable, Sendable {
        var id: String
        var exerciseId: String
        var reps: String
        var weight: String
        var unit: WeightUnit
    }

    var id: String
    var name: String
    var kind: Kind
    var icon: Kind
    var steps: [Step]
    /// Rest between sets in seconds: nil = Default (the app's rest setting), 0 = None.
    var betweenSeconds: Int?
    /// Rest after the whole multiset: nil = Default, 0 = None.
    var afterSeconds: Int?
    var checkOff: Bool
    var createdAt: Int64

    /// The name, or the template name when no name was typed.
    var title: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? kind.title : name }

    static func make(kind: Kind) -> MultisetTemplate {
        MultisetTemplate(id: IDs.make(), name: "", kind: kind, icon: kind, steps: [],
                         betweenSeconds: (kind == .superset || kind == .dropset) ? 5 : nil,
                         afterSeconds: nil, checkOff: kind == .checkmark, createdAt: Dates.now())
    }
}

/// Saved templates, as JSON in UserDefaults.
@MainActor @Observable
final class MultisetLibrary {
    static let shared = MultisetLibrary()
    private static let key = StoredNames.multisetsKey

    private(set) var items: [MultisetTemplate]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([MultisetTemplate].self, from: data) {
            items = decoded
        } else {
            items = []
        }
    }

    func upsert(_ template: MultisetTemplate) {
        if let i = items.firstIndex(where: { $0.id == template.id }) { items[i] = template } else { items.append(template) }
        save()
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

// MARK: Shared look and helpers

private enum MSStyle {
    static let background = Color(dark: 0x1C1C1D, light: 0xF2F2F7)
    static let card = Color(dark: 0x2C2C2E, light: 0xFFFFFF)
}

private func restLabel(_ seconds: Int?) -> String {
    guard let seconds else { return "Default" }
    return seconds == 0 ? "None" : Format.rest(seconds)
}

private func setsLabel(_ n: Int) -> String { n == 1 ? "1 set" : "\(n) sets" }

private extension BackupData {
    /// A new row for an exercise: its most recent set, else 1 rep and weight 0 in the app's unit.
    func defaultStep(exerciseId: String) -> MultisetTemplate.Step {
        let last = sets.filter { $0.exerciseId == exerciseId }.max { $0.performedAtMs < $1.performedAtMs }
        return MultisetTemplate.Step(id: IDs.make(), exerciseId: exerciseId,
                                     reps: (last?.reps ?? 0) > 0 ? String(last?.reps ?? 1) : "1",
                                     weight: last?.weightValue ?? "0",
                                     unit: last?.weightUnit ?? preferences.unit)
    }

    func isUsable(exerciseId: String) -> Bool { exercise(exerciseId).map { $0.archivedAt == nil } ?? false }
}

// MARK: Multisets list sheet

/// The "Multisets" sheet. With an exercise id it lists the multisets that include it.
struct MultisetSheet: View {
    let exerciseId: String?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    private let library = MultisetLibrary.shared
    @State private var showAdd = false
    @State private var editing: MultisetTemplate?

    private var shown: [MultisetTemplate] {
        library.items
            .filter { t in exerciseId.map { id in t.steps.contains { $0.exerciseId == id } } ?? true }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private var emptyText: String {
        if let name = exerciseId.flatMap({ app.data.exercise($0)?.name }) {
            return "Build a superset, dropset, or multiset with \(name) and log every set together."
        }
        return "Build a superset, dropset, or multiset and log every set together."
    }

    private struct MSGroup: Identifiable {
        var id: String
        var items: [MultisetTemplate]
    }

    /// With an exercise: "Only Includes <name>" and "Related Multisets". Without: one "All Multisets" group.
    private var groups: [MSGroup] {
        guard let id = exerciseId else {
            return shown.isEmpty ? [] : [MSGroup(id: "All Multisets", items: shown)]
        }
        let name = app.data.exercise(id)?.name ?? "Exercise"
        let only = shown.filter { t in t.steps.allSatisfy { $0.exerciseId == id } }
        let related = shown.filter { t in t.steps.contains { $0.exerciseId != id } }
        var result: [MSGroup] = []
        if !only.isEmpty { result.append(MSGroup(id: "Only Includes \(name)", items: only)) }
        if !related.isEmpty { result.append(MSGroup(id: "Related Multisets", items: related)) }
        return result
    }

    private func rowTitle(_ t: MultisetTemplate) -> String {
        let trimmed = t.name.trimmingCharacters(in: .whitespaces)
        var ids: [String] = []
        for step in t.steps where !ids.contains(step.exerciseId) { ids.append(step.exerciseId) }
        let names = ids.map { app.data.exercise($0)?.name ?? "Exercise" }
        if ids.count >= 2 { return trimmed.isEmpty ? names.joined(separator: " + ") : trimmed }
        let base = trimmed.isEmpty ? (names.first ?? t.kind.title) : trimmed
        return "\(base) · \(setsLabel(t.steps.count))"
    }

    var body: some View {
        NavigationStack {
            Group {
                if shown.isEmpty {
                    // Original empty state: layers icon, "No Multisets", text naming the exercise.
                    VStack(spacing: 8) {
                        Image(systemName: "square.3.layers.3d").font(.system(size: 40)).foregroundStyle(Theme.secondary)
                            .padding(.bottom, 8)
                        Text("No Multisets").font(.title3.bold())
                        Text(emptyText).foregroundStyle(Theme.secondary).padding(.horizontal, 24)
                        Button("Add Multiset") { showAdd = true }
                            .buttonStyle(.glassProminent).tint(Theme.red).controlSize(.large)
                            .padding(.top, 24)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.items) { t in
                                    Button { editing = t } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: t.icon.symbol).foregroundStyle(t.icon.color).frame(width: 28)
                                            Text(rowTitle(t)).font(.body)
                                            Spacer(minLength: 4)
                                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.tertiary)
                                        }
                                        .contentShape(.rect)
                                    }
                                    .buttonStyle(.plain)
                                    .listRowBackground(MSStyle.card)
                                }
                            } header: {
                                Text(group.id).textCase(nil).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(MSStyle.background)
            .navigationTitle("Multisets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close").tint(.primary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(Theme.red)
                        .accessibilityLabel("Add Multiset")
                }
            }
            .sheet(isPresented: $showAdd) {
                AddMultisetSheet(currentExerciseId: exerciseId) { dismiss() }
            }
            .fullScreenCover(item: $editing) { template in
                MultisetEditor(template: template) { dismiss() }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(MSStyle.background)
    }
}

// MARK: Add Multiset (template list)

private enum AddRoute: Hashable {
    case superset
    case dropset
}

private struct AddMultisetSheet: View {
    let currentExerciseId: String?
    let finish: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    private let library = MultisetLibrary.shared
    @State private var path: [AddRoute] = []
    @State private var editing: MultisetTemplate?
    /// The "New Multiset" form (Checkmark and Custom). Nothing is saved until Save.
    @State private var newDraft: MultisetTemplate?
    /// Set by the form's Save; opens the editor once the form has closed.
    @State private var savedFromForm: MultisetTemplate?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(MultisetTemplate.Kind.allCases, id: \.self) { kind in
                        Button { choose(kind) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: kind.symbol).font(.title3).foregroundStyle(kind.color).frame(width: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(kind.title).font(.headline)
                                    Text(kind.blurb).font(.subheadline).foregroundStyle(Theme.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.tertiary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(MSStyle.card)
                    }
                } header: {
                    Text("Template").textCase(nil).foregroundStyle(Theme.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(MSStyle.background)
            .navigationTitle("Add Multiset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Cancel").tint(.primary)
                }
            }
            .navigationDestination(for: AddRoute.self) { route in
                switch route {
                case .superset:
                    SupersetPicker { ids in create(.superset, exerciseIds: ids) }
                case .dropset:
                    DropsetPicker(initial: usableCurrentId) { id, count in
                        create(.dropset, exerciseIds: [id], count: count)
                    }
                }
            }
        }
        .presentationBackground(MSStyle.background)
        .fullScreenCover(item: $editing, onDismiss: { dismiss() }) { template in
            MultisetEditor(template: template, onFinish: finish)
        }
        .sheet(item: $newDraft, onDismiss: {
            // Open the editor after the form has closed.
            if let saved = savedFromForm {
                savedFromForm = nil
                editing = saved
            }
        }) { draft in
            MultisetSettings(draft: draft, isNew: true, onSave: { saved in
                library.upsert(saved)
                savedFromForm = saved
            }, onDelete: {})
        }
    }

    private var usableCurrentId: String? {
        guard let id = currentExerciseId, app.data.isUsable(exerciseId: id) else { return nil }
        return id
    }

    private func choose(_ kind: MultisetTemplate.Kind) {
        Haptics.selection()
        switch kind {
        case .superset: path.append(.superset)
        case .dropset: path.append(.dropset)
        case .checkmark:
            var t = MultisetTemplate.make(kind: .checkmark)
            t.betweenSeconds = nil
            t.afterSeconds = 0
            t.checkOff = true
            if let id = usableCurrentId { t.steps = (0..<3).map { _ in app.data.defaultStep(exerciseId: id) } }
            newDraft = t
        case .custom:
            var t = MultisetTemplate.make(kind: .custom)
            t.betweenSeconds = 30
            t.afterSeconds = nil
            t.checkOff = true
            newDraft = t
        }
    }

    /// Saves the new template, then opens its editor. Dropset rows default to 3; Superset has one row per exercise.
    private func create(_ kind: MultisetTemplate.Kind, exerciseIds: [String], count: Int = 3) {
        var t = MultisetTemplate.make(kind: kind)
        switch kind {
        case .superset: t.steps = exerciseIds.map { app.data.defaultStep(exerciseId: $0) }
        case .dropset, .checkmark:
            if let id = exerciseIds.first { t.steps = (0..<count).map { _ in app.data.defaultStep(exerciseId: id) } }
        case .custom: break
        }
        library.upsert(t)
        editing = t
    }
}

// MARK: Exercise pickers

/// Superset: tap exercises in order; the badges show the order.
private struct SupersetPicker: View {
    let onNext: ([String]) -> Void

    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var selected: [String] = []

    private var exercises: [ExerciseRecord] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return app.data.activeExercises
            .filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            Section {
                ForEach(exercises, id: \.id) { exercise in
                    Button { toggle(exercise.id) } label: {
                        HStack(spacing: 12) {
                            Text(exercise.name).font(.body)
                            Spacer(minLength: 4)
                            badge(selected.firstIndex(of: exercise.id))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(MSStyle.card)
                    .accessibilityLabel(exercise.name)
                    .accessibilityValue(selected.firstIndex(of: exercise.id).map { "Selected, number \($0 + 1)" } ?? "Not selected")
                }
            } header: {
                Text("Select exercises (in order)").textCase(nil).foregroundStyle(Theme.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(MSStyle.background)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .navigationTitle("Superset")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Next") { onNext(selected) }
                    .disabled(selected.count < 2).tint(.primary)
            }
        }
    }

    @ViewBuilder private func badge(_ index: Int?) -> some View {
        if let index {
            Text("\(index + 1)").font(.footnote.weight(.bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Theme.green, in: .circle)
        } else {
            Circle().strokeBorder(Theme.tertiary, lineWidth: 1.5).frame(width: 22, height: 22)
        }
    }

    private func toggle(_ id: String) {
        Haptics.selection()
        if let i = selected.firstIndex(of: id) { selected.remove(at: i) } else { selected.append(id) }
    }
}

/// Dropset: a number of sets, then one exercise.
private struct DropsetPicker: View {
    let onNext: (String, Int) -> Void

    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var selected: String?
    @State private var count = 3

    init(initial: String?, onNext: @escaping (String, Int) -> Void) {
        _selected = State(initialValue: initial)
        self.onNext = onNext
    }

    private var exercises: [ExerciseRecord] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return app.data.activeExercises
            .filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            Section {
                Stepper("\(count) Sets", value: $count, in: 1...20)
                    .listRowBackground(MSStyle.card)
            }
            Section {
                ForEach(exercises, id: \.id) { exercise in
                    Button { Haptics.selection(); selected = exercise.id } label: {
                        HStack(spacing: 12) {
                            Text(exercise.name).font(.body)
                            Spacer(minLength: 4)
                            if selected == exercise.id {
                                Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.white)
                                    .frame(width: 24, height: 24).background(Theme.green, in: .circle)
                            } else {
                                Circle().strokeBorder(Theme.tertiary, lineWidth: 1.5).frame(width: 22, height: 22)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(MSStyle.card)
                    .accessibilityLabel(exercise.name)
                    .accessibilityValue(selected == exercise.id ? "Selected" : "Not selected")
                }
            } header: {
                Text("Select an exercise").textCase(nil).foregroundStyle(Theme.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(MSStyle.background)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .navigationTitle("Dropset")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Next") { if let selected { onNext(selected, count) } }
                    .disabled(selected == nil).tint(.primary)
            }
        }
    }
}

/// One exercise per tap, with a small green plus at the right.
private struct ExerciseChooser: View {
    let title: String
    let showsPlus: Bool
    let onPick: (String) -> Void

    @Environment(AppModel.self) private var app
    @State private var search = ""

    private var exercises: [ExerciseRecord] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return app.data.activeExercises
            .filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            ForEach(exercises, id: \.id) { exercise in
                Button { onPick(exercise.id) } label: {
                    HStack {
                        Text(exercise.name).font(.body)
                        Spacer(minLength: 4)
                        if showsPlus { Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(Theme.green) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .listRowBackground(MSStyle.card)
                .accessibilityLabel(showsPlus ? "Add \(exercise.name)" : exercise.name)
            }
        }
        .scrollContentBackground(.hidden)
        .background(MSStyle.background)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The "Add Exercise" sheet of the editor and of the settings.
private struct AddExerciseSheet: View {
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ExerciseChooser(title: "Add Exercise", showsPlus: true) { id in
                onPick(id)
                dismiss()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close").tint(.primary)
                }
            }
        }
        .presentationBackground(MSStyle.background)
    }
}

// MARK: Editor

private struct MultisetEditor: View {
    let onFinish: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    private let library = MultisetLibrary.shared
    @State private var t: MultisetTemplate
    /// Rows already recorded one by one with their check circle.
    @State private var done: Set<String> = []
    @State private var busy = false
    @State private var error: String?
    @State private var showSettings = false
    @State private var showAddExercise = false
    /// Index in t.steps where the next picked exercise goes; nil appends at the end.
    @State private var insertAt: Int?
    @State private var deleted = false
    @State private var cleaned = false

    init(template: MultisetTemplate, onFinish: @escaping () -> Void) {
        _t = State(initialValue: template)
        self.onFinish = onFinish
    }

    private struct Block: Identifiable { var id: String; var stepIds: [String] }

    /// One card per exercise, in order of first appearance.
    private var blocks: [Block] {
        var result: [Block] = []
        for step in t.steps {
            if let i = result.firstIndex(where: { $0.id == step.exerciseId }) { result[i].stepIds.append(step.id) }
            else { result.append(Block(id: step.exerciseId, stepIds: [step.id])) }
        }
        return result
    }

    private var pending: [MultisetTemplate.Step] { t.steps.filter { !done.contains($0.id) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if t.steps.isEmpty {
                        Text("No sets yet. Tap + to add an exercise.").foregroundStyle(Theme.secondary).padding(.top, 24)
                    }
                    ForEach(blocks) { block in card(block) }
                    Button { insertAt = nil; showAddExercise = true } label: {
                        Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(Color.inkText).frame(width: 52, height: 52)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .padding(.top, 4)
                    .accessibilityLabel("Add exercise")
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(MSStyle.background)
            .navigationTitle(t.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.disabled(busy).accessibilityLabel("Cancel").tint(.primary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .disabled(busy).accessibilityLabel("Edit Multiset").tint(.primary)
                }
            }
            .safeAreaInset(edge: .bottom) { recordBar }
            .sheet(isPresented: $showSettings) {
                MultisetSettings(draft: t, onSave: { t = $0 }, onDelete: deleteTemplate)
            }
            .sheet(isPresented: $showAddExercise, onDismiss: { insertAt = nil }) {
                AddExerciseSheet { id in
                    let step = app.data.defaultStep(exerciseId: id)
                    if let at = insertAt {
                        t.steps.insert(step, at: min(max(at, 0), t.steps.count))
                    } else {
                        t.steps.append(step)
                    }
                    insertAt = nil
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .presentationBackground(MSStyle.background)
        .onAppear {
            // Skip rows whose exercise was deleted or archived since the template was saved.
            guard !cleaned else { return }
            cleaned = true
            t.steps.removeAll { !app.data.isUsable(exerciseId: $0.exerciseId) }
        }
        // Reps and weights typed here are kept for the next time.
        .onChange(of: t) { _, new in if !deleted { library.upsert(new) } }
    }

    // MARK: Cards

    private func card(_ block: Block) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(app.data.exercise(block.id)?.name ?? "Exercise").font(.headline).lineLimit(2)
                Spacer(minLength: 8)
                Menu {
                    Button("Add Set", systemImage: "plus") { t.steps.append(app.data.defaultStep(exerciseId: block.id)) }
                    Divider()
                    Menu {
                        Button("Above", systemImage: "arrow.up") {
                            insertAt = t.steps.firstIndex(where: { $0.exerciseId == block.id }) ?? t.steps.count
                            showAddExercise = true
                        }
                        Button("Below", systemImage: "arrow.down") {
                            insertAt = (t.steps.lastIndex(where: { $0.exerciseId == block.id }) ?? (t.steps.count - 1)) + 1
                            showAddExercise = true
                        }
                    } label: {
                        Label("Add Exercise", systemImage: "rectangle.badge.plus")
                    }
                    Button("Remove Exercise", systemImage: "rectangle.badge.minus", role: .destructive) { removeExercise(block) }
                } label: {
                    Image(systemName: "ellipsis").font(.title3).frame(width: 36, height: 28).contentShape(.rect)
                }
                .accessibilityLabel("More for \(app.data.exercise(block.id)?.name ?? "exercise")").tint(.primary)
            }
            ForEach(Array(block.stepIds.enumerated()), id: \.element) { index, stepId in
                row(index: index + 1, stepId: stepId)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MSStyle.card, in: .rect(cornerRadius: 24))
    }

    private func row(index: Int, stepId: String) -> some View {
        let unit = t.steps.first { $0.id == stepId }?.unit ?? app.unit
        let isDone = done.contains(stepId)
        return HStack(spacing: 10) {
            Text("\(index)").font(.body.monospacedDigit()).foregroundStyle(Theme.secondary).frame(width: 22, alignment: .leading)
            valueField(repsBinding(stepId), unit: "rep", keyboard: .numberPad, label: "Repetitions")
            valueField(weightBinding(stepId), unit: unit.rawValue, keyboard: .decimalPad, label: "Weight")
            if t.checkOff {
                Button { checkOff(stepId) } label: {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                        .font(.title).foregroundStyle(isDone ? Theme.green : Theme.tertiary)
                }
                .buttonStyle(.plain)
                .disabled(busy || isDone)
                .accessibilityLabel(isDone ? "Set \(index) recorded" : "Record set \(index)")
            }
        }
    }

    private func valueField(_ text: Binding<String>, unit: String, keyboard: UIKeyboardType, label: String) -> some View {
        HStack(spacing: 4) {
            TextField("0", text: text)
                .keyboardType(keyboard).multilineTextAlignment(.trailing).font(.body)
                .accessibilityLabel(label)
            Text(unit).font(.footnote).foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 12).frame(height: 44)
        .background(Color(dark: 0x3A3A3C, light: 0xD1D1D6), in: .rect(cornerRadius: 12))
    }

    private func repsBinding(_ id: String) -> Binding<String> {
        Binding(get: { t.steps.first { $0.id == id }?.reps ?? "" },
                set: { v in if let i = t.steps.firstIndex(where: { $0.id == id }) { t.steps[i].reps = v } })
    }

    private func weightBinding(_ id: String) -> Binding<String> {
        Binding(get: { t.steps.first { $0.id == id }?.weight ?? "" },
                set: { v in if let i = t.steps.firstIndex(where: { $0.id == id }) { t.steps[i].weight = v } })
    }

    /// Removes every row of this exercise (blocks group all rows of one exercise).
    private func removeExercise(_ block: Block) {
        let ids = Set(block.stepIds)
        t.steps.removeAll { ids.contains($0.id) }
        done.subtract(ids)
    }

    // MARK: Record bar

    private var recordBar: some View {
        VStack(spacing: 6) {
            ErrorText(text: error)
            Button { recordAll() } label: {
                Group {
                    if busy { ProgressView().tint(.white) }
                    else { Text("Record Multiset (\(pending.count))").font(.headline) }
                }
                .frame(maxWidth: .infinity).frame(height: 50)
            }
            .buttonStyle(.glassProminent).buttonBorderShape(.capsule).tint(Theme.green)
            .disabled(busy || pending.isEmpty)
            .accessibilityLabel("Record Multiset, \(pending.count) sets")
        }
        .padding(.horizontal, 16).padding(.bottom, 8).padding(.top, 6)
    }

    // MARK: Recording

    /// Checks every row. Same limits as saveSet(): whole reps 1 to 10,000 and a valid weight.
    private func makeDrafts(_ steps: [MultisetTemplate.Step]) throws -> [SetDraft] {
        var drafts: [SetDraft] = []
        for (i, step) in steps.enumerated() {
            let reps = step.reps.trimmingCharacters(in: .whitespaces)
            guard reps.wholeMatch(of: /[0-9]+/) != nil, let n = Int(reps), (1...10_000).contains(n) else {
                throw StoreError(message: "Row \(i + 1): use whole repetitions from 1 to 10,000.")
            }
            let weight = step.weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            guard Units.isWeight(weight) else {
                throw StoreError(message: "Row \(i + 1): enter a weight from 0 to 1,000,000, with up to four decimal places.")
            }
            drafts.append(SetDraft(id: IDs.make(), exerciseId: step.exerciseId, workoutId: nil, reps: reps,
                                   weight: weight, unit: step.unit, notes: "", performedAtMs: nil))
        }
        return drafts
    }

    /// Saves the rows in one action. The last row is "now" and starts the normal rest timer; earlier
    /// rows are placed before it by the work of the next row (3 s per rep) plus the rest between sets.
    private func save(_ drafts: [SetDraft], applyAfterRest: Bool) async throws {
        guard !drafts.isEmpty else { return }
        let between = t.betweenSeconds ?? (app.preferences.restSeconds ?? 120)
        let after: Int? = applyAfterRest ? t.afterSeconds : nil
        try await app.run { d, clock -> Void in
            let n = drafts.count
            var times = [Int64?](repeating: nil, count: n)
            var cursor = clock.now
            if n > 1 {
                for i in stride(from: n - 2, through: 0, by: -1) {
                    let nextReps = Int(drafts[i + 1].reps) ?? 1
                    cursor -= Int64(max(1, 3 * nextReps + between)) * 1000   // always at least 1 s apart
                    times[i] = cursor
                }
            }
            for (i, original) in drafts.enumerated() {
                var draft = original
                draft.performedAtMs = times[i]   // nil for the last row: a live set that starts the rest timer
                _ = try d.saveSet(draft, clock)
            }
            if let after, let lastId = drafts.last?.id {
                d.updatePreferences(clock) { p in
                    guard var timer = p.restTimer, timer.setId == lastId else { return }
                    if after == 0 { p.restTimer = nil }
                    else {
                        timer.endsAtMs = timer.startedAtMs + Int64(after) * 1000
                        p.restTimer = timer
                    }
                }
            }
        }
    }

    private func recordAll() {
        let rows = pending
        submit($busy, $error) {
            let drafts = try makeDrafts(rows)
            try await save(drafts, applyAfterRest: true)
            done.formUnion(rows.map(\.id))
            Haptics.success()
            Sounds.play(.saved)
            app.show("Multiset recorded · \(setsLabel(drafts.count))")
            onFinish()
        }
    }

    /// The check circle: records this one row now.
    private func checkOff(_ stepId: String) {
        guard let step = t.steps.first(where: { $0.id == stepId }) else { return }
        submit($busy, $error) {
            let drafts = try makeDrafts([step])
            try await save(drafts, applyAfterRest: false)
            done.insert(stepId)
            Haptics.success()
            Sounds.play(.saved)
        }
    }

    private func deleteTemplate() {
        deleted = true
        library.remove(t.id)
        showSettings = false
        dismiss()
    }
}

// MARK: Edit Multiset (gear)

private struct MultisetSettings: View {
    let onSave: (MultisetTemplate) -> Void
    let onDelete: () -> Void
    /// A new multiset: title "New Multiset", no Delete, and Save needs at least one step.
    let isNew: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MultisetTemplate
    @State private var editMode: EditMode = .inactive
    @State private var showAddExercise = false
    @State private var confirmDelete = false

    init(draft: MultisetTemplate, isNew: Bool = false, onSave: @escaping (MultisetTemplate) -> Void, onDelete: @escaping () -> Void) {
        _draft = State(initialValue: draft)
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Name (optional)", text: $draft.name)
                        .listRowBackground(MSStyle.card)
                }

                Section {
                    ForEach(Array(draft.steps.enumerated()), id: \.element.id) { index, step in
                        HStack(spacing: 12) {
                            Text("\(index + 1)").foregroundStyle(Theme.secondary).frame(width: 22, alignment: .leading)
                            Text(app.data.exercise(step.exerciseId)?.name ?? "Exercise")
                        }
                    }
                    .onMove { draft.steps.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { draft.steps.remove(atOffsets: $0) }
                    .listRowBackground(MSStyle.card)
                    Button { showAddExercise = true } label: { Label("Add exercise", systemImage: "plus") }
                        .foregroundStyle(Theme.green)
                        .listRowBackground(MSStyle.card)
                } header: {
                    HStack {
                        Text("Steps").foregroundStyle(Theme.secondary)
                        Spacer()
                        Button(editMode == .active ? "Done" : "Edit") {
                            withAnimation { editMode = editMode == .active ? .inactive : .active }
                        }
                        .foregroundStyle(Theme.green)
                        .disabled(draft.steps.isEmpty)
                    }
                    .textCase(nil)
                }

                Section {
                    NavigationLink {
                        MultisetRestPicker(title: "Between sets", value: $draft.betweenSeconds,
                                           presets: MultisetRestPicker.betweenPresets, noneNote: nil)
                    } label: { valueRow("Between sets", restLabel(draft.betweenSeconds)) }
                    .listRowBackground(MSStyle.card)
                    NavigationLink {
                        MultisetRestPicker(title: "After the Multiset", value: $draft.afterSeconds,
                                           presets: MultisetRestPicker.afterPresets,
                                           noneNote: "Default uses your app default rest time.")
                    } label: { valueRow("After the Multiset", restLabel(draft.afterSeconds)) }
                    .listRowBackground(MSStyle.card)
                } header: {
                    Text("Rest").textCase(nil).foregroundStyle(Theme.secondary)
                } footer: {
                    Text("Set times are spaced by work, about 3s per rep or its duration, plus rest.")
                }

                Section {
                    Toggle("Check off each set", isOn: $draft.checkOff).tint(Theme.green)
                        .listRowBackground(MSStyle.card)
                } header: {
                    Text("Logging").textCase(nil).foregroundStyle(Theme.secondary)
                } footer: {
                    Text(draft.checkOff ? "Check off each set as you go." : "No checkmarks. Fill in your sets, then Record.")
                }

                Section {
                    HStack(spacing: 12) {
                        ForEach(MultisetTemplate.Kind.allCases, id: \.self) { kind in
                            Button { draft.icon = kind; Haptics.selection() } label: {
                                Image(systemName: kind.symbol).font(.title3)
                                    .foregroundStyle(draft.icon == kind ? Color.white : Theme.secondary)
                                    .frame(width: 56, height: 56)
                                    .background(draft.icon == kind ? Theme.blue : Color(dark: 0x3A3A3C, light: 0xD1D1D6), in: .rect(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(kind.title) icon")
                            .accessibilityAddTraits(draft.icon == kind ? .isSelected : [])
                        }
                        Spacer(minLength: 0)
                    }
                    .listRowBackground(MSStyle.card)
                } header: {
                    Text("Icon").textCase(nil).foregroundStyle(Theme.secondary)
                }

                if !isNew {
                    Section {
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Multiset", systemImage: "trash") }.tint(.red)
                            // Anchored to the button: on iOS 26 the dialog opens beside it, as in the original.
                            .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
                            .confirmationDialog("Delete Multiset?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Cancel", role: .cancel) {}
                                Button("Delete", role: .destructive) { onDelete() }
                            } message: {
                                Text("This permanently deletes the multiset.")
                            }
                            .tint(.primary)
                            .listRowBackground(MSStyle.card)
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .scrollContentBackground(.hidden)
            .background(MSStyle.background)
            .navigationTitle(isNew ? "New Multiset" : "Edit Multiset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Cancel").tint(.primary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { onSave(draft); dismiss() } label: { ConfirmMark() }
                        .buttonStyle(.glassProminent).tint(Theme.green).accessibilityLabel("Save")
                        .disabled(isNew && draft.steps.isEmpty)
                }
            }
            .sheet(isPresented: $showAddExercise) {
                AddExerciseSheet { id in draft.steps.append(app.data.defaultStep(exerciseId: id)) }
            }
        }
        .presentationBackground(MSStyle.background)
    }

    private func valueRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: Rest picker

private struct MultisetRestPicker: View {
    let title: String
    @Binding var value: Int?
    let presets: [Int]
    /// Shown under the Default / None rows when set.
    let noneNote: String?

    static let betweenPresets = [5, 10, 15, 30, 60, 120, 180, 240, 300]
    static let afterPresets = [30, 60, 120, 180, 240, 300]
    @State private var askCustom = false
    @State private var customText = ""
    @State private var customError: String?

    private var customSelected: Bool {
        guard let value, value > 0 else { return false }
        return !presets.contains(value)
    }

    var body: some View {
        List {
            Section {
                choice("Default", nil)
                choice("None", 0)
            } footer: {
                if let noneNote { Text(noneNote) }
            }
            Section {
                Button {
                    customText = customSelected ? String(value ?? 0) : ""
                    customError = nil
                    askCustom = true
                } label: {
                    HStack {
                        Text("Custom")
                        Spacer()
                        if customSelected, let value {
                            Text(Format.rest(value)).foregroundStyle(Theme.secondary)
                            Image(systemName: "checkmark").foregroundStyle(Theme.green).fontWeight(.semibold)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } footer: {
                ErrorText(text: customError)
            }
            Section {
                ForEach(presets, id: \.self) { seconds in choice(Format.rest(seconds), seconds) }
            }
        }
        .listRowBackground(MSStyle.card)
        .scrollContentBackground(.hidden)
        .background(MSStyle.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
        .alert("Custom rest", isPresented: $askCustom) {
            TextField("Seconds", text: $customText).keyboardType(.numberPad)
            Button("Set") { applyCustom() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Whole seconds, 1 to 3600.")
        }
        .tint(.primary)
    }

    private func choice(_ label: String, _ seconds: Int?) -> some View {
        Button { value = seconds; Haptics.selection() } label: {
            HStack {
                Text(label)
                Spacer()
                if value == seconds { Image(systemName: "checkmark").foregroundStyle(Theme.green).fontWeight(.semibold) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(MSStyle.card)
    }

    private func applyCustom() {
        let text = customText.trimmingCharacters(in: .whitespaces)
        guard text.wholeMatch(of: /[0-9]+/) != nil, let n = Int(text), (1...3600).contains(n) else {
            customError = "Use whole seconds from 1 to 3600."
            return
        }
        customError = nil
        value = n
    }
}
