import SwiftUI
import SafariServices

// Ports of WorkoutInfoSheet, WorkoutNotesSheet, ExerciseListOptions (reorder),
// LibraryMaintenance (archives), the catalog detail, ExerciseOptionsSheet, ExerciseMusclesSheet,
// RestSettingsSheet and StreakSheet.

private let workoutColors: [String] = ["#ff453a", "#ff9900", "#ffd600", "#00d94c", "#ff2d55", "#0088ff", "#af52de", "#8e8e93"]

struct WorkoutInfoSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let workoutId: String
    var deleted: () -> Void = {}
    @State private var initial: WorkoutRecord?
    @State private var name = ""
    @State private var description = ""
    @State private var color = "#00d94c"
    @State private var confirming = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        Image(systemName: "book.closed.fill").font(.system(size: 30)).foregroundStyle(Color(hexString: color))
                            .frame(width: 65, height: 65).background(Color(hexString: color).opacity(0.25), in: .circle)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section("Name") { TextField("Name", text: $name).accessibilityLabel("Workout name") }
                Section("Description") { TextField("Description", text: $description, axis: .vertical) }
                Section {
                    // Original: eight swatches, then the system color picker for a custom color.
                    // All nine items share the card width equally, so the row never overflows.
                    HStack(spacing: 0) {
                        ForEach(workoutColors, id: \.self) { hex in
                            Button { Haptics.selection(); color = hex } label: {
                                Circle().fill(Color(hexString: hex)).frame(width: 30, height: 30)
                                    // The ring is an overlay: it does not change the item's layout size.
                                    .overlay { if color.lowercased() == hex { Circle().strokeBorder(Color.inkText, lineWidth: 2.5).padding(-4) } }
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(hex)
                            .accessibilityAddTraits(color.lowercased() == hex ? .isSelected : [])
                        }
                        ColorPicker("Custom color", selection: Binding(
                            get: { Color(hexString: color) },
                            set: { color = $0.hexString }
                        ), supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 30, height: 30)
                        .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .frame(maxWidth: .infinity)
                }
                Section {
                    Button("Delete Workout", role: .destructive) { confirming = true }.disabled(busy)
                        // Anchored to the button: on iOS 26 the dialog opens beside it, as in the original.
                        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
                        .confirmationDialog("Delete this workout?", isPresented: $confirming, titleVisibility: .visible) {
                            Button("Delete workout", role: .destructive) { delete() }
                        }
                        .tint(.primary)
                } footer: {
                    Text("Deleting removes this workout and its exercise list. Exercises and every logged set stay in My Exercises.")
                }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle("Workout Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.disabled(busy).accessibilityLabel("Cancel").tint(.primary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { save() } label: { ConfirmMark() }
                        .buttonStyle(.glassProminent).tint(Theme.green)
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel("Done")
                }
            }
            .onAppear {
                guard initial == nil, let w = app.data.workout(workoutId) else { return }
                initial = w; name = w.name; description = w.description; color = w.color ?? "#00d94c"
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save() {
        guard let initial else { return }
        let name = name, description = description, color = color
        submit($busy, $error) {
            try await app.run { d, clock in try d.saveWorkoutInfo(initial.id, name: name, description: description, color: color, expected: initial, clock) }
            dismiss()
        }
    }

    private func delete() {
        guard let initial else { return }
        submit($busy, $error) {
            try await app.run { d, _ in try d.deleteWorkout(initial.id, expected: initial) }
            dismiss()
            deleted()
        }
    }
}

struct WorkoutNotesSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let workoutId: String
    @State private var workout: WorkoutRecord?
    @State private var members: [WorkoutExerciseRecord] = []
    @State private var description = ""
    @State private var notes: [String: String] = [:]
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if app.data.preferences.exerciseLists?[ListKey.make(workoutId)]?.showHelp == true,
                   !app.data.preferences.dismissedTipIds.contains("workout-notes") {
                    TipCard(id: "workout-notes", title: "Add Useful Notes", text: "Set goals or targets, list instructions, or add reminders.")
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                Section("\(workout?.name ?? "") Description") {
                    TextField("Add workout note", text: $description, axis: .vertical).accessibilityLabel("Workout note")
                }
                Section {
                    ForEach(members, id: \.id) { member in
                        let name = app.data.exercise(member.exerciseId)?.name ?? "Unavailable exercise"
                        VStack(alignment: .leading, spacing: 4) {
                            Text(name).font(.subheadline.weight(.semibold))
                            TextField("Add note", text: Binding(get: { notes[member.id] ?? "" }, set: { notes[member.id] = String($0.prefix(200)) }), axis: .vertical)
                                .accessibilityLabel("Workout note for \(name)")
                        }
                    }
                } header: { Text("Exercises") } footer: { Text("These notes will only appear in this Workout.") }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy).tint(.primary) }
                ToolbarItem(placement: .confirmationAction) { Button(busy ? "Saving…" : "Save") { save() }.disabled(busy).tint(.primary) }
            }
            .onAppear {
                guard workout == nil, let w = app.data.workout(workoutId) else { return }
                workout = w; description = w.description
                members = app.data.members(of: workoutId)
                notes = Dictionary(members.map { ($0.id, $0.prescriptionText) }, uniquingKeysWith: { a, _ in a })
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save() {
        guard let workout else { return }
        let description = String(description.prefix(500)), notes = notes, members = members
        submit($busy, $error) {
            try await app.run { d, clock in
                try d.saveWorkoutNotes(workout.id, description: description, notes: notes, expected: workout, expectedMembers: members, clock)
            }
            dismiss()
        }
    }
}

/// Manual order for a workout's exercises, or for the whole library.
struct ExerciseReorderSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let workoutId: String?
    @State private var expected: [String]?
    @State private var ids: [String] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Exercises") {
                    ForEach(ids, id: \.self) { id in Text(name(id)) }
                        .onMove { ids.move(fromOffsets: $0, toOffset: $1) }
                }
                if let error { ErrorText(text: error) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy).tint(.primary) }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(busy).tint(.primary) }
            }
            .onAppear {
                guard expected == nil else { return }
                let current = workoutId.map { app.data.members(of: $0).map(\.id) } ?? app.data.exercises.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
                expected = current; ids = current
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func name(_ id: String) -> String {
        let exerciseId = workoutId == nil ? id : (app.data.workoutExercises.first { $0.id == id }?.exerciseId ?? id)
        return app.data.exercise(exerciseId)?.name ?? "Archived exercise"
    }

    private func save() {
        guard let expected else { return }
        let ids = ids, workoutId = workoutId
        submit($busy, $error) {
            try await app.run { d, clock in try d.saveExerciseOrder(workoutId: workoutId, ids: ids, expected: expected, clock) }
            dismiss()
        }
    }
}

/// Archived workouts and exercises, with Restore (LibraryMaintenance archives mode).
/// The web app's bulk "assign to workout" flow is not part of the native app yet.
struct OrganizeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let workoutId: String?
    @State private var busy = false
    @State private var error: String?
    @State private var showReorder = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Reorder exercises") { showReorder = true }
                } footer: {
                    Text(workoutId == nil ? "Sets the manual order of My Exercises." : "Sets the manual order of this workout's exercises.")
                }
                let archivedWorkouts = app.data.workouts.filter { $0.archivedAt != nil }
                let archivedExercises = app.data.exercises.filter { $0.archivedAt != nil }
                Section {
                    if archivedWorkouts.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(archivedWorkouts, id: \.id) { w in
                        HStack { Text(w.name); Spacer(); Button("Restore workout") { restore(workout: w) }.disabled(busy) }
                    }
                } header: { Text("Archived Workouts") }
                Section {
                    if archivedExercises.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(archivedExercises, id: \.id) { e in
                        HStack { Text(e.name); Spacer(); Button("Restore exercise") { restore(exercise: e) }.disabled(busy) }
                    }
                } header: { Text("Archived Exercises") } footer: {
                    Text("Archived items keep their identity, memberships and all history. Restore to use them in active lists again.")
                }
                if let error { ErrorText(text: error) }
            }
            .buttonStyle(.borderless)
            .navigationTitle("Manage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(busy).tint(.primary) } }
            .sheet(isPresented: $showReorder) { ExerciseReorderSheet(workoutId: workoutId) }
        }
    }

    private func restore(workout: WorkoutRecord) {
        submit($busy, $error) { try await app.run { d, clock in try d.archive(workout: workout.id, archived: false, expected: workout, clock) } }
    }

    private func restore(exercise: ExerciseRecord) {
        submit($busy, $error) { try await app.run { d, clock in try d.archive(exercise: exercise.id, archived: false, expected: exercise, clock) } }
    }
}

/// A bundled catalog template: add it, or link it to a confirmed existing exercise.
struct CatalogDetailSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let catalogId: String
    let workoutId: String?
    @State private var linkId = ""
    @State private var confirmed = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let entry = Catalog.entry(catalogId) {
                    let matches = Catalog.matches(entry, app.data.exercises)
                    let linked = app.data.exercises.first { $0.catalogId == entry.id }
                    if let info = entry.info {
                        Section { ExerciseMotion(exercise: info).listRowInsets(EdgeInsets()) }
                    }
                    Section(entry.name) {
                        LabeledContent("Primary", value: entry.primary.joined(separator: ", "))
                        LabeledContent("Secondary", value: entry.secondary.isEmpty ? "None listed" : entry.secondary.joined(separator: ", "))
                        LabeledContent("Equipment", value: entry.equipment)
                    }
                    if entry.id == "Plank" {
                        Text("Duration logging is not implemented. This template adds metadata only.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let linked {
                        Section {
                            Text(linked.archivedAt != nil ? "Already in your archived exercises. Restore it from Exercise list options → Sort By → Organize Exercises." : "Already saved in My Exercises.")
                            if let workoutId, linked.archivedAt == nil, !app.data.members(of: workoutId).contains(where: { $0.exerciseId == linked.id }) {
                                Button("Add to workout") {
                                    submit($busy, $error) {
                                        try await app.run { d, _ in try d.setMembership(workoutId: workoutId, exerciseId: linked.id, included: true) }
                                        dismiss()
                                    }
                                }
                                .disabled(busy)
                            }
                        }
                    } else if !matches.isEmpty {
                        Section {
                            Picker("Existing exercise", selection: $linkId) {
                                Text("Choose a match").tag("")
                                ForEach(matches, id: \.id) { e in
                                    Text(e.name + (e.archivedAt != nil ? " (archived; restore first)" : "")).tag(e.id)
                                        .selectionDisabled(e.catalogId != nil || e.archivedAt != nil)
                                }
                            }
                            .onChange(of: linkId) { confirmed = false }
                            if !linkId.isEmpty {
                                Toggle("This metadata describes “\(app.data.exercise(linkId)?.name ?? "")”. Keep its name and history.", isOn: $confirmed)
                            }
                            Button("Confirm metadata link") {
                                let link = linkId, ok = confirmed
                                submit($busy, $error) {
                                    _ = try await app.run { d, clock in try d.saveCatalogExercise(entry.id, existingId: link, confirmed: ok, workoutId: workoutId, clock) }
                                    dismiss()
                                }
                            }
                            .disabled(!confirmed || linkId.isEmpty || busy)
                        } footer: {
                            Text("Possible saved matches. Choose and confirm before linking metadata. Your exercise name, history and workout assignments stay intact.")
                        }
                    } else {
                        Button(workoutId != nil ? "Add to workout" : "Add to My Exercises") {
                            submit($busy, $error) {
                                _ = try await app.run { d, clock in try d.saveCatalogExercise(entry.id, existingId: nil, confirmed: false, workoutId: workoutId, clock) }
                                dismiss()
                            }
                        }
                        .disabled(busy)
                    }
                    if let info = entry.info {
                        Section { Text(info.about) }
                        LibraryGuide(exercise: info)
                        Section { LibraryCredit() }
                    } else {
                        Section {
                            Text("Catalog source: free-exercise-db (Unlicense), github.com/yuhonas/free-exercise-db").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let error { ErrorText(text: error) }
                }
            }
            .navigationTitle("Exercise Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(busy).tint(.primary) } }
        }
    }
}

// MARK: Exercise options (ExerciseOptionsSheet.tsx)

enum ExerciseOption: String, Identifiable { case edit, rest, properties, muscles, about; var id: String { rawValue } }

struct ExerciseOptionsMenu: View {
    @Environment(AppModel.self) private var app
    let exercise: ExerciseRecord
    @Binding var option: ExerciseOption?

    var body: some View {
        Menu {
            Section {
                Button { option = .edit } label: { Label("Edit Exercise", systemImage: "pencil") }
                Button { option = .rest } label: { Label("Interset Rest", systemImage: "timer") }
                Button { option = .properties } label: { Label("Properties", systemImage: "slider.horizontal.3") }
                Button { option = .muscles } label: { Label("Muscles", systemImage: "figure.arms.open") }
            }
            Menu {
                Picker("Set Order", selection: Binding(get: { exercise.setOrder ?? "oldest" }, set: { setOrder($0) })) {
                    Text("Oldest First (1, 2, 3...)").tag("oldest")
                    Text("Newest First (5, 4, 3...)").tag("newest")
                }
            } label: { Label("Set Order", systemImage: "arrow.up.arrow.down") }
            Button { option = .about } label: { Label("About Exercise", systemImage: "questionmark.circle") }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Exercise options")
    }

    private func setOrder(_ order: String) {
        let exercise = exercise
        Task {
            do { try await app.run { d, clock in try d.saveExerciseSettings(exercise.id, expected: exercise, clock) { $0.setOrder = order } } }
            catch { app.show(error.localizedDescription) }
        }
    }
}

struct ExerciseOptionSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let exerciseId: String
    let option: ExerciseOption

    @State private var initial: ExerciseRecord?
    @State private var name = ""
    @State private var description = ""
    @State private var rest = "default"
    @State private var seconds = 120
    @State private var metrics = TrackedMetrics(reps: true, weight: true, duration: false)
    @State private var confirming = false
    @State private var busy = false
    @State private var error: String?
    @State private var showDefaultRest = false
    @State private var showSearch = false
    @State private var showLibrary = false

    /// Pictures and instructions of this exercise, when the library has it.
    private var library: LibraryExercise? { app.data.exercise(exerciseId).flatMap { Catalog.entry(for: $0)?.info } }

    var body: some View {
        if option == .muscles {
            ExerciseMusclesSheet(exerciseId: exerciseId)
        } else {
            NavigationStack {
                Form { content }
                    .navigationTitle(option == .about ? (app.data.exercise(exerciseId)?.name ?? title) : title)
                    .navigationBarTitleDisplayMode(option == .edit ? .large : .inline)
                    .toolbar {
                        // Original: title with the exercise name below, round X and a green check.
                        if option == .rest || option == .properties {
                            ToolbarItem(placement: .principal) {
                                VStack(spacing: 1) {
                                    Text(title).font(.headline)
                                    if let name = app.data.exercise(exerciseId)?.name {
                                        Text(name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                        }
                        ToolbarItem(placement: .cancellationAction) {
                            Button { dismiss() } label: { Image(systemName: "xmark") }
                                .disabled(busy).accessibilityLabel(option == .about ? "Done" : "Cancel").tint(.primary)
                        }
                        if option == .about {
                            ToolbarItem(placement: .confirmationAction) {
                                Button { showSearch = true } label: { Image(systemName: "safari") }
                                    .accessibilityLabel("Search").tint(.primary)
                            }
                        }
                        if option != .about {
                            ToolbarItem(placement: .confirmationAction) {
                                Button { save() } label: { ConfirmMark() }
                                    .buttonStyle(.glassProminent).tint(Theme.green)
                                    .disabled(busy || !canSave).accessibilityLabel("Save")
                            }
                        }
                    }
                    .onAppear(perform: prepare)
                    .sheet(isPresented: $showDefaultRest) { RestDefaultSheet() }
                    .sheet(isPresented: $showLibrary) { LibraryPickerSheet(exerciseId: exerciseId) }
                    .fullScreenCover(isPresented: $showSearch) {
                        if let url = searchURL { SafariView(url: url).ignoresSafeArea() }
                    }
            }
            .interactiveDismissDisabled(busy)
            // Original: Properties is a half-height sheet.
            .presentationDetents((option == .properties || (option == .about && library == nil)) ? Set<PresentationDetent>([.medium, .large]) : [.large])
            .presentationDragIndicator(option == .about ? .visible : .automatic)
        }
    }

    private var searchURL: URL? {
        let name = app.data.exercise(exerciseId)?.name ?? ""
        var comps = URLComponents(string: "https://www.google.com/search")
        comps?.queryItems = [URLQueryItem(name: "q", value: "Exercise: " + name)]
        return comps?.url
    }

    private var title: String {
        switch option {
        case .edit: "Edit Exercise"
        case .rest: "Rest Timer"
        case .properties: "Properties"
        case .muscles: "Muscles"
        case .about: "About Exercise"
        }
    }

    private var canSave: Bool {
        guard let initial else { return false }
        if option == .edit { return !name.trimmingCharacters(in: .whitespaces).isEmpty && (name != initial.name || description != (initial.description ?? "")) }
        return true
    }

    @ViewBuilder private var content: some View {
        let defaultRest = app.data.preferences.restSeconds ?? 120
        switch option {
        case .edit:
            Section("Name") { TextField("Name", text: $name).accessibilityLabel("Exercise name") }
            Section {
                TextField("Add note or description", text: $description, axis: .vertical).accessibilityLabel("Exercise description")
            } header: { Text("Description") } footer: { Text("Visible across all Workouts") }
            Section {
                if initial?.archivedAt != nil {
                    Button("Restore exercise") { archive() }.disabled(busy)
                } else {
                    Button(role: .destructive) { confirming = true } label: { DeleteLabel(title: "Delete") }.disabled(busy)
                        // Anchored to the button: on iOS 26 the dialog opens beside it, as in the original.
                        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
                        .confirmationDialog("Remove this exercise?", isPresented: $confirming, titleVisibility: .visible) {
                            Button("Confirm removal", role: .destructive) { archive() }
                            Button("Keep exercise", role: .cancel) {}
                        } message: {
                            Text("Remove this exercise from active lists in every workout? All logged sets and memberships stay saved. You can restore it through Exercise list options → Sort By → Organize Exercises.")
                        }
                        .tint(.primary)
                }
            }
        case .rest:
            let exerciseName = app.data.exercise(exerciseId)?.name ?? "This exercise"
            Section {
                // Two separate buttons in one row, so the ⓘ tap does not also select Default.
                HStack(spacing: 8) {
                    Button { Haptics.selection(); rest = "default" } label: {
                        HStack(spacing: 8) {
                            checkMark(rest == "default")
                            Text("Default").foregroundStyle(.primary)
                            Spacer()
                            Text(clock(defaultRest)).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.borderless).tint(.primary)
                    Button { showDefaultRest = true } label: {
                        Image(systemName: "info.circle").foregroundStyle(Theme.green)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Change your default rest")
                }
            } footer: {
                if rest == "default" { Text("\(exerciseName) rests for your default time.") }
            }
            Section {
                Button { Haptics.selection(); rest = "custom" } label: {
                    HStack(spacing: 8) {
                        checkMark(rest == "custom")
                        Text("Custom").foregroundStyle(.primary)
                        Spacer()
                        if rest == "custom" { Text(clock(seconds)).foregroundStyle(.secondary) }
                    }
                }
                .buttonStyle(.borderless).tint(.primary)
                Button { Haptics.selection(); rest = "off" } label: {
                    HStack(spacing: 8) {
                        checkMark(rest == "off")
                        Text("Off").foregroundStyle(.primary)
                        Spacer()
                    }
                }
                .buttonStyle(.borderless).tint(.primary)
            } header: { Text("Exercise Specific Preference") }
            if rest == "custom" {
                Section {
                    RestDial(seconds: $seconds)
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
            }
            let adviceSeconds: Int? = rest == "default" ? (defaultRest > 0 ? defaultRest : nil) : rest == "custom" ? seconds : nil
            if let adviceSeconds {
                Section {
                    RestAdviceCard(seconds: adviceSeconds)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
        case .properties:
            Section {
                Toggle(isOn: $metrics.duration) { metricLabel("Duration", "stopwatch") }
                Toggle(isOn: $metrics.reps) { metricLabel("Repetitions", "number") }
                Toggle(isOn: $metrics.weight) { metricLabel("Weight", "scalemass") }
            } header: {
                Text("Tracked Metrics")
            } footer: {
                Text("Only the metrics you enable are captured when recording sets, and they shape what's shown in this exercise's history and analytics.")
            }
        case .muscles:
            EmptyView()
        case .about:
            if let e = app.data.exercise(exerciseId) {
                if let library {
                    Section { ExerciseMotion(exercise: library).listRowInsets(EdgeInsets()) }
                }
                if let d = e.description, !d.isEmpty {
                    Section { Text(d) }
                }
                if let library { LibraryGuide(exercise: library) }
                Section {
                    if muscleNames(e).isEmpty {
                        Text("None").foregroundStyle(.secondary)
                    } else {
                        ChipFlow(spacing: 8) {
                            ForEach(muscleNames(e), id: \.self) { chip($0) }
                        }
                    }
                } header: {
                    aboutHeader("Muscles")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Section {
                    ChipFlow(spacing: 8) {
                        ForEach(trackingNames(e), id: \.self) { chip($0) }
                    }
                } header: {
                    aboutHeader("Tracking")
                } footer: {
                    Text("This exercise and its set history are shared across your workouts.")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if !ExerciseLibrary.exercises.isEmpty {
                    Section {
                        Button(library == nil ? "Choose from the Library" : "Choose Another Exercise") { showLibrary = true }
                    } footer: {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(library.map { "Pictures and steps: \($0.name). Your name, sets and notes stay the same if you change it." }
                                 ?? "Adds pictures and steps. Your name, sets and notes stay the same.")
                            if library != nil { LibraryCredit() }
                        }
                    }
                }
            }
        }
        if let error { ErrorText(text: error) }
    }

    /// Original Rest Timer shows times as m:ss (1:59).
    private func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func checkMark(_ on: Bool) -> some View {
        Image(systemName: "checkmark").foregroundStyle(Theme.green).opacity(on ? 1 : 0)
            .frame(width: 24, alignment: .leading)
    }

    private func aboutHeader(_ text: String) -> some View {
        Text(text).font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color(.tertiarySystemFill), in: Capsule())
    }

    private func muscleNames(_ e: ExerciseRecord) -> [String] {
        let all = Anatomy.allMuscles(app.data.customMuscles)
        let own = e.muscleIds ?? []
        return (own.isEmpty ? library?.muscleIds ?? [] : own).compactMap { id in all.first { $0.id == id }?.name }
    }

    private func trackingNames(_ e: ExerciseRecord) -> [String] {
        let m = e.trackedMetrics ?? TrackedMetrics(reps: true, weight: true, duration: false)
        var out: [String] = []
        if m.weight { out.append("Weight") }
        if m.reps { out.append("Reps") }
        if m.duration { out.append("Duration") }
        return out
    }

    /// Original: green icon, white text.
    private func metricLabel(_ text: String, _ symbol: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(Theme.green) }
    }

    private func prepare() {
        guard initial == nil, let e = app.data.exercise(exerciseId) else { return }
        initial = e
        name = e.name
        description = e.description ?? ""
        rest = e.restSeconds == nil ? "default" : e.restSeconds == 0 ? "off" : "custom"
        seconds = (e.restSeconds ?? 0) > 0 ? e.restSeconds! : (app.data.preferences.restSeconds ?? 120)
        if seconds == 0 { seconds = 120 }
        seconds = min(max(seconds, 5), 600)
        metrics = e.trackedMetrics ?? TrackedMetrics(reps: true, weight: true, duration: false)
    }

    private func save() {
        guard let initial else { return }
        let name = name, description = description, rest = rest, seconds = seconds, metrics = metrics, option = option
        submit($busy, $error) {
            switch option {
            case .edit:
                try await app.run { d, clock in
                    try d.editExercise(initial.id, name: name, prescription: initial.defaultPrescriptionText, description: description, expected: initial, clock)
                }
            case .rest:
                try await app.run { d, clock in
                    try d.saveExerciseSettings(initial.id, expected: initial, clock) { $0.restSeconds = rest == "default" ? nil : rest == "off" ? 0 : seconds }
                }
            case .properties:
                try await app.run { d, clock in try d.saveExerciseSettings(initial.id, expected: initial, clock) { $0.trackedMetrics = metrics } }
            default: break
            }
            dismiss()
        }
    }

    private func archive() {
        guard let initial else { return }
        submit($busy, $error) {
            try await app.run { d, clock in try d.archive(exercise: initial.id, archived: initial.archivedAt == nil, expected: initial, clock) }
            dismiss()
        }
    }
}

/// Simple wrapping layout for chips.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    private func arrange(_ maxWidth: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - spacing)
        }
        return (CGSize(width: width, height: y + rowHeight), points)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(bounds.width, subviews)
        for (i, sub) in subviews.enumerated() {
            sub.place(at: CGPoint(x: bounds.minX + result.points[i].x, y: bounds.minY + result.points[i].y), proposal: .unspecified)
        }
    }
}

private let muscleOrder = ["chest", "back", "shoulders", "biceps", "triceps", "abs", "glutes", "calves", "forearms", "quads",
                           "hamstrings", "adductors", "abductors", "tibialis-anterior", "obliques", "serratus-anterior"]

struct ExerciseMusclesSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let exerciseId: String
    @State private var initial: [String]?
    @State private var selected: Set<String> = []
    @State private var adding = false
    @State private var newName = ""
    @State private var customId = IDs.make()
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Muscles") {
                    ForEach(muscles, id: \.id) { muscle in row(muscle.id, muscle.name) }
                }
                Section {
                    Button { error = nil; customId = IDs.make(); newName = ""; adding = true } label: { Label("Add Custom Muscle", systemImage: "plus") }
                        .disabled(busy)
                }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle(app.data.exercise(exerciseId)?.name ?? "Muscles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Original: the exercise name as a small title and a green check, no X.
                ToolbarItem(placement: .principal) {
                    Text(app.data.exercise(exerciseId)?.name ?? "Muscles").font(.subheadline).lineLimit(1)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { save() } label: { ConfirmMark() }
                        .buttonStyle(.glassProminent).tint(Theme.green).disabled(busy).accessibilityLabel("Done")
                }
            }
            .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
            .alert("Add Custom Muscle", isPresented: $adding) {
                TextField("Muscle name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Add") { addMuscle() }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .tint(.primary)
            .onAppear {
                guard initial == nil else { return }
                let ids = app.data.exercise(exerciseId)?.muscleIds ?? []
                initial = ids; selected = Set(ids)
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private var muscles: [(id: String, name: String)] {
        Anatomy.allMuscles(app.data.customMuscles).sorted { a, b in
            let i = muscleOrder.firstIndex(of: a.id) ?? 99
            let j = muscleOrder.firstIndex(of: b.id) ?? 99
            return i < j
        }
    }

    private func row(_ id: String, _ name: String) -> some View {
        let on = selected.contains(id)
        return Button {
            Haptics.selection()
            if on { selected.remove(id) } else { selected.insert(id) }
        } label: {
            // Original: green disc with a check, or a grey disc with a green plus; then the muscle icon.
            HStack(spacing: 14) {
                Image(systemName: on ? "checkmark" : "plus")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(on ? Color.white : Theme.green)
                    .frame(width: 26, height: 26)
                    .background(on ? Theme.green : Color(white: 0.24), in: .circle)
                MuscleIcon(id: id).frame(width: 24)
                Text(name).foregroundStyle(.primary)
            }
        }
        .disabled(busy)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func addMuscle() {
        let id = customId, name = newName
        submit($busy, $error) {
            let created = try await app.run { d, clock in try d.createMuscle(id: id, name: name, clock) }
            selected.insert(created)
        }
    }

    private func save() {
        guard let initial else { return }
        let ids = Array(selected), exerciseId = exerciseId
        submit($busy, $error) {
            try await app.run { d, _ in try d.assignExerciseMuscles(exerciseId, muscleIds: ids, expected: initial) }
            dismiss()
        }
    }
}

/// Default Interset Rest (RestSettingsSheet.tsx).
struct RestDefaultSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var enabled = true
    /// The default rest in seconds. A saved time above the dial's 10:00 stays as it is until the ring is turned.
    @State private var seconds = 120
    @State private var prepared = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section { Toggle(isOn: $enabled) { Label("Timer", systemImage: "timer") } }
                if enabled {
                    Section {
                        RestDial(seconds: Binding(get: { min(max(seconds, RestScale.minSeconds), RestScale.maxSeconds) },
                                                  set: { seconds = $0 }))
                            .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                    Section {
                        RestAdviceCard(seconds: seconds)
                    } footer: { Text("Starts automatically after a new set saves successfully.") }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle("Default Interset Rest")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy).tint(.primary) }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(busy).tint(.primary) }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                let current = app.data.preferences.restSeconds ?? 120
                enabled = current > 0
                seconds = current > 0 ? current : 120
            }
        }
    }

    private func save() {
        let total = enabled ? seconds : 0
        if enabled && !(1...3600).contains(total) { error = "Choose a duration from 1 second to 60 minutes."; return }
        submit($busy, $error) {
            try await app.run { d, clock in try d.savePreferences(rest: total, clock) { $0.restSeconds = total } }
            dismiss()
        }
    }
}

// MARK: Workout Streak (StreakSheet.tsx)

struct StreakSheet: View {
    @State private var pillShown = false
    /// Drives the staggered fade-in and the rest-day bars (timed from a 59 fps recording of the original).
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Layout and colors measured from the original on the iPhone (2026-12-10, Display P3):
    // gauge card with a dotted background, two stat cards, and a month calendar.
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var month = String(Clock.current().today.prefix(7))
    @State private var help = false

    static let purple = Color(hex: 0x8B85F7)
    static let purpleText = Color(dark: 0xA8A3F9, light: 0x6C65E0)
    static let sheet = Color(dark: 0x0C0C0D, light: 0xF2F2F7)
    static let card = Color(dark: 0x18191A, light: 0xFFFFFF)
    static let cell = Color(dark: 0x141516, light: 0xFFFFFF)
    static let edge = Color(dark: 0x232425, light: 0xD1D1D6)

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                let today = Clock.current().today
                let summary = Streaks.summary(days: app.data.sets.map(\.performedLocalDate), today: today,
                                              goal: app.data.preferences.streakGoal ?? Streaks.weeklyGoal)
                let target = (summary.workoutDays / Streaks.milestone + 1) * Streaks.milestone
                ScrollView {
                    VStack(spacing: 16) {
                        // Original: sections fade in from the top, about 0.1 s apart, while the sheet rises.
                        gaugeCard(summary: summary, target: target)
                            .opacity(appeared ? 1 : 0)
                            .animation(fade(0.2), value: appeared)
                        HStack(spacing: 12) {
                            restCard(summary: summary, today: today)
                            extraCard(summary: summary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(appeared ? 1 : 0)
                        .animation(fade(0.35), value: appeared)
                        calendar(summary: summary, today: today)
                            .opacity(appeared ? 1 : 0)
                            .animation(fade(0.45), value: appeared)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .background(Self.sheet)
            }
            .navigationTitle("Workout Streak")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.tint(.primary).accessibilityLabel("Close")
                }
            }
            .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
            .alert("How Rest Days Work", isPresented: $help) {
                Button("Got it", role: .cancel) {}
            } message: {
                Text("Rest Days approximates how many days you can take off before dropping out of your current streak, based on your weekly goal and training frequency.\n\nExtra Rest Days are bonus days banked at streak milestones. They are spent automatically when your training dips below the streak threshold, keeping your streak alive.")
            }
            .tint(.primary)
        }
        .presentationDetents([.large])
        .presentationBackground(Self.sheet)
        .task { appeared = true }
    }

    private func fade(_ delay: Double) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.3).delay(delay)
    }

    private func gaugeCard(summary: Streaks.Summary, target: Int) -> some View {
        let toGo = max(0, target - summary.workoutDays)
        return VStack(spacing: 14) {
            StreakGauge(value: summary.workoutDays, target: target)
                .frame(height: 270)
            HStack(spacing: 10) {
                Image(systemName: "diamond.fill").font(.system(size: 11)).shadow(color: Self.purple.opacity(0.8), radius: 4)
                Text("\(toGo) workout\(toGo == 1 ? "" : "s") to an extra rest day").font(.system(size: 17))
            }
            .foregroundStyle(Self.purpleText)
            .padding(.horizontal, 18).padding(.vertical, 8)
            .background(Color(dark: 0x262635, light: 0xE4E3F5), in: .capsule)
            // Original: the pill fades and rises in about 1.6 s after the sheet opens.
            .opacity(pillShown ? 1 : 0)
            .offset(y: pillShown ? 0 : 8)
            .task {
                if reduceMotion { pillShown = true; return }
                try? await Task.sleep(for: .milliseconds(1450))
                withAnimation(.easeOut(duration: 0.3)) { pillShown = true }
            }
        }
        .padding(.top, 24).padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 34).fill(Self.card)
                .overlay { DotGrid().clipShape(.rect(cornerRadius: 34)) }
                .overlay { RoundedRectangle(cornerRadius: 34).strokeBorder(Color(dark: 0x262728, light: 0xD1D1D6), lineWidth: 1) }
        }
        .overlay(alignment: .topTrailing) {
            Button { Haptics.selection(); help = true } label: {
                Image(systemName: "info.circle").font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("How streaks and rest days work")
            .padding(6)
        }
        .accessibilityElement(children: .contain)
    }

    /// Rest days already spent this week (Sunday to yesterday) inside the current streak.
    private func usedThisWeek(_ summary: Streaks.Summary, today: String) -> Int {
        let weekday = (Int(Dates.format(today, "e")) ?? 1) - 1
        return (0..<weekday).filter { Streaks.kind(summary, Dates.addDays(today, $0 - weekday)) == .rest }.count
    }

    private func restCard(summary: Streaks.Summary, today: String) -> some View {
        let used = usedThisWeek(summary, today: today)
        let total = summary.restDaysLeft + used
        return statCard {
            HStack(spacing: 10) {
                Capsule().fill(Self.purple).frame(width: 14, height: 6).shadow(color: Self.purple.opacity(0.7), radius: 4)
                Text("Rest days").font(.system(size: 17))
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(summary.restDaysLeft)").font(.system(size: 40, weight: .semibold))
                Text("left this week").font(.system(size: 17)).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                let count = max(total, 1)
                ForEach(0..<count, id: \.self) { i in
                    // Original: the bars fill in one by one during the arc (0.5 s to 1.2 s after opening).
                    Capsule().fill(i < summary.restDaysLeft ? Self.purple : Color(dark: 0x3B3A63, light: 0xE4E3F5)).frame(height: 7)
                        .shadow(color: i < summary.restDaysLeft ? Self.purple.opacity(0.7) : .clear, radius: 4)
                        .scaleEffect(x: appeared ? 1 : 0.2, anchor: .leading)
                        .opacity(appeared ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18).delay(0.5 + 0.7 * Double(i) / Double(count)), value: appeared)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(summary.restDaysLeft) rest days left this week, \(used) used")
    }

    private func extraCard(summary: Streaks.Summary) -> some View {
        statCard {
            HStack(spacing: 10) {
                Image(systemName: "diamond.fill").font(.system(size: 11)).foregroundStyle(Self.purple)
                    .shadow(color: Self.purple.opacity(0.7), radius: 4)
                Text("Extra rest days").font(.system(size: 17))
            }
            Text("\(summary.extraRestDays)").font(.system(size: 40, weight: .semibold))
                .foregroundStyle(summary.extraRestDays == 0 ? Color.secondary : Color.primary)
            HStack(spacing: 6) {
                ForEach(0..<Streaks.maxBonusDays, id: \.self) { i in
                    Group {
                        if i < summary.extraRestDays {
                            Image(systemName: "diamond.fill").foregroundStyle(Self.purple)
                        } else if i == summary.extraRestDays {
                            Image(systemName: "circle.dotted").foregroundStyle(Self.purple)
                        } else {
                            Image(systemName: "diamond").foregroundStyle(Color(dark: 0x5E6167, light: 0xC4C4C7))
                        }
                    }
                    .font(.system(size: 10))
                    .shadow(color: i <= summary.extraRestDays ? Self.purple.opacity(0.7) : .clear, radius: 4)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Extra rest days: \(summary.extraRestDays)")
    }

    private func statCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Self.cell, in: .rect(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color(dark: 0x222324, light: 0xD1D1D6), lineWidth: 1) }
    }

    private func calendar(summary: Streaks.Summary, today: String) -> some View {
        let first = month + "-01"
        let weekday = Int(Dates.format(first, "e")) ?? 1   // 1 = Sunday (en_US)
        let offset = weekday - 1
        let count = Int(Dates.format(Dates.addDays(Dates.format(Dates.addDays(first, 32), "yyyy-MM") + "-01", -1), "d")) ?? 30
        let cells = Int((Double(offset + count) / 7).rounded(.up)) * 7
        let days = (0..<cells).map { Dates.addDays(first, $0 - offset) }
        let atCurrent = month >= String(today.prefix(7))
        return VStack(spacing: 12) {
            HStack {
                Text(Dates.format(first, "MMMM yyyy")).font(.system(size: 20))
                Spacer()
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous month")
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    .disabled(atCurrent).accessibilityLabel("Next month").padding(.leading, 24)
            }
            .font(.system(size: 17, weight: .medium))
            .tint(.primary)
            .padding(.horizontal, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 7), spacing: 7) {
                ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, label in
                    Text(label).font(.system(size: 15)).foregroundStyle(.secondary).padding(.bottom, 4)
                }
                ForEach(days, id: \.self) { day in dayCell(day, kind: Streaks.kind(summary, day), today: today) }
            }
        }
        .padding(.top, 20)
        .animation(.snappy, value: month)
    }

    private func dayCell(_ day: String, kind: Streaks.DayKind, today: String) -> some View {
        let inMonth = day.prefix(7) == month
        let isToday = day == today
        let number: Color = isToday ? Theme.green
            : kind == .workout ? Color.inkText
            : kind == .rest && inMonth ? Color.inkText
            : Color(dark: inMonth ? 0x5E6167 : 0x494B50, light: inMonth ? 0x8A8A8E : 0xC4C4C7)
        let fill: Color = kind == .workout ? Color(dark: 0x092016, light: 0xDDF5E6) : kind == .rest && inMonth ? Color(dark: 0x1F2022, light: 0xE5E5EA) : Self.cell
        let label = kind == .workout ? "Workout" : (kind == .rest ? "Rest day" : "No workout")
        return VStack(spacing: 6) {
            Text(Dates.format(day, "d")).font(.system(size: 17, weight: isToday ? .semibold : .regular)).foregroundStyle(number)
            Group {
                if kind == .workout {
                    Circle().fill(Theme.green).frame(width: 7, height: 7).shadow(color: Theme.green.opacity(0.8), radius: 4)
                } else if kind == .rest {
                    Capsule().fill(inMonth ? Self.purple : Color(dark: 0x3B3A63, light: 0xE4E3F5)).frame(width: 15, height: 5)
                        .shadow(color: inMonth ? Self.purple.opacity(0.7) : .clear, radius: 4)
                } else {
                    Color.clear.frame(width: 7, height: 7)
                }
            }
        }
        .frame(maxWidth: .infinity).frame(height: 50)
        .background(fill, in: .rect(cornerRadius: 12))
        .overlay {
            // Original: a dark line along the top edge of every day cell.
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor.black.withAlphaComponent(0.85) : UIColor.black.withAlphaComponent(0.1) }), lineWidth: 1.5)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3)))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isToday ? Theme.green : Self.edge, lineWidth: isToday ? 2 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Dates.format(day, "EEEE, MMMM d, yyyy")), \(label)\(isToday ? ", Today" : "")")
    }

    private func shift(_ direction: Int) {
        let first = month + "-01"
        let target = direction > 0 ? Dates.addDays(first, 32) : Dates.addDays(first, -1)
        month = String(target.prefix(7))
        Haptics.selection()
    }
}

/// The dotted background of the original's streak card.
private struct DotGrid: View {
    var body: some View {
        Canvas { context, size in
            // Dots fade out behind the dial (middle) and toward the corners,
            // more at the bottom corners than at the top ones (original).
            let step: CGFloat = 12
            func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width {
                    let nx = Double(x / size.width) * 2 - 1, ny = Double(y / size.height) * 2 - 1
                    let d = (nx * nx + ny * ny).squareRoot()
                    let middle = smooth(0.2, 0.75, d)
                    let corner = 1 - (ny > 0 ? smooth(0.85, 1.3, d) : smooth(1.05, 1.4, d))
                    let alpha = middle * corner
                    context.fill(Path(ellipseIn: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8)),
                                 with: .color(Color(dark: 0x34363C, light: 0xC6C6C8).opacity(alpha)))
                    x += step
                }
                y += step
            }
        }
        .accessibilityHidden(true)
    }
}

/// The original's streak dial: a 270-degree hatched track, a glowing green arc that grows
/// on appear, a pulsing ring at its tip, step ticks, "0" at the start and the next
/// milestone (purple diamond) at the end. Motion is skipped with Reduce Motion.
struct StreakGauge: View {
    let value: Int
    let target: Int
    @State private var shown = 0.0
    @State private var ripple = false
    @State private var tipShown = false
    @State private var lighting = false
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let sweep = 270.0, start = 135.0, width: CGFloat = 15  // original bar ~15 pt

    var body: some View {
        let progress = target > 0 ? min(1, Double(value) / Double(target)) : 0
        GeometryReader { geo in
            let r = min(geo.size.width, geo.size.height) / 2 - 22
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                Canvas { context, _ in
                    let arc = Path { $0.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false) }
                    let band = arc.strokedPath(StrokeStyle(lineWidth: width))
                    context.fill(band, with: .color(Color(dark: 0x202124, light: 0xE5E5EA)))
                    var hatch = context
                    hatch.clip(to: band)
                    var x = c.x - r - width
                    while x < c.x + r + width + 2 * r {
                        var line = Path()
                        line.move(to: CGPoint(x: x, y: c.y - r - width))
                        line.addLine(to: CGPoint(x: x - 2 * r - 2 * width, y: c.y + r + width))
                        hatch.stroke(line, with: .color(Color(dark: 0x2E3034, light: 0xD1D1D6)), lineWidth: 1.5)
                        x += 5
                    }
                }
                Circle()
                    .trim(from: 0, to: sweep / 360 * shown)
                    // Measured on the original (P3): the gradient runs along the fill, from its start to its head.
                    .stroke(AngularGradient(gradient: Gradient(stops: [
                                .init(color: Color(hex: 0x377E41), location: 0),
                                .init(color: Color(hex: 0x3B8645), location: 0.10),
                                .init(color: Color(hex: 0x40914B), location: 0.25),
                                .init(color: Color(hex: 0x4AA656), location: 0.50),
                                .init(color: Color(hex: 0x55BA61), location: 0.75),
                                .init(color: Color(hex: 0x5CC968), location: 0.90),
                                .init(color: Color(hex: 0x5FD06C), location: 1)]),
                                            center: .center, startAngle: .degrees(0), endAngle: .degrees(max(1, sweep * shown))),
                            style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(start))
                    .frame(width: 2 * r, height: 2 * r)
                    .shadow(color: Color(hex: 0x60D26D).opacity(0.25), radius: 10)
                    .position(c)
                // Black dividers between the day segments, on top of the fill and the track,
                // at the same angles as the outer day ticks.
                Canvas { context, _ in
                    let steps = max(1, target)
                    for i in 1..<max(1, steps) {
                        let a = Angle.degrees(start + sweep * Double(i) / Double(steps)).radians
                        let dir = CGPoint(x: cos(a), y: sin(a))
                        var cut = Path()
                        cut.move(to: CGPoint(x: c.x + dir.x * (r - width / 2), y: c.y + dir.y * (r - width / 2)))
                        cut.addLine(to: CGPoint(x: c.x + dir.x * (r + width / 2), y: c.y + dir.y * (r + width / 2)))
                        context.stroke(cut, with: .color(Color(dark: 0x181919, light: 0xFFFFFF)), lineWidth: 2.25)
                    }
                }
                // Ticks as measured on the original (2026-12-11): gray #949E9C once the arc has passed them,
                // dark #34363A ahead of it, no glow.
                ForEach(0...max(1, target), id: \.self) { i in
                    let f = Double(i) / Double(max(1, target))
                    let lit = f <= progress && value > 0 && lighting
                    Capsule().fill(lit ? Color(dark: 0x949E9C, light: 0x6E6E73) : Color(dark: 0x34363A, light: 0xD1D1D6))
                        .frame(width: 2.5, height: 9)
                        .offset(y: -(r + width / 2 + 13))
                        .rotationEffect(.degrees(start + sweep * f + 90))
                        .position(c)
                        // Each tick lights when the growing arc reaches it.
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2).delay(progress > 0 ? 0.7 * f / progress : 0), value: lighting)
                }
                // Tip: appears when the arc has finished, a white dot with a ring that ripples out every 2 s.
                ZStack {
                    Circle().stroke(Theme.green, lineWidth: 3)
                        .frame(width: 22, height: 22)
                        .scaleEffect(ripple ? 2.1 : 1)
                        .opacity(ripple ? 0 : 0.9)
                    Circle().fill(Color.inkText).frame(width: 10, height: 10)
                        .shadow(color: Color.ink(0.8), radius: 4)
                }
                .scaleEffect(tipShown ? 1 : 0.2)
                .opacity(tipShown && value > 0 ? 1 : 0)
                .offset(y: -r)
                .rotationEffect(.degrees(start + sweep * shown + 90))
                .position(c)
                VStack(spacing: 2) {
                    Text("\(value)").font(.system(size: 84, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                    Text("day streak").font(.system(size: 17)).foregroundStyle(Color(dark: 0x9A9DA3, light: 0x8A8A8E))
                }
                .position(x: c.x, y: c.y - 6)
                label("0", angle: start, r: r, c: c, color: Color.secondary)
                VStack(spacing: 4) {
                    Image(systemName: "diamond.fill").font(.system(size: 9))
                        .foregroundStyle(StreakSheet.purpleText)
                        .frame(width: 26, height: 26)
                        .background(Color(dark: 0x272737, light: 0xE4E3F5), in: .rect(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(StreakSheet.purpleText, lineWidth: 2) }
                        .rotationEffect(.degrees(45))
                        .shadow(color: StreakSheet.purple.opacity(glow ? 0.9 : 0.35), radius: glow ? 11 : 5)
                        // Original: the diamond pops in with the tip, then its glow breathes.
                        .scaleEffect(tipShown ? 1 : 0.3)
                        .opacity(tipShown ? 1 : 0)
                    Text("\(target)").font(.system(size: 15, weight: .medium)).foregroundStyle(StreakSheet.purpleText)
                }
                .position(point(start + sweep, r: r, c: c, extra: 0, dy: 12))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) day streak, next extra rest day at \(target)")
        .task {
            // Timing copied from a 59 fps recording of the original (2026-12-10):
            // sections fade in 0.2-0.75 s, arc and rest bars 0.5 -> 1.2 s, pill at 1.45 s, tip and diamond at 1.75 s,
            // then the tip ring ripples every 2 s and the diamond glow breathes.
            if reduceMotion { shown = progress; tipShown = true; lighting = true; return }
            try? await Task.sleep(for: .milliseconds(500))
            withAnimation(.easeOut(duration: 0.7)) { shown = progress }
            lighting = true
            try? await Task.sleep(for: .milliseconds(1250))
            withAnimation(.spring(duration: 0.45, bounce: 0.35)) { tipShown = true }
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeOut(duration: 2.0).repeatForever(autoreverses: false)) { ripple = true }
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) { glow = true }
        }
        .onChange(of: progress) { _, new in withAnimation(.snappy) { shown = new } }
    }

    private func point(_ degrees: Double, r: CGFloat, c: CGPoint, extra: CGFloat, dy: CGFloat) -> CGPoint {
        let a = Angle.degrees(degrees).radians
        return CGPoint(x: c.x + cos(a) * (r + extra), y: c.y + sin(a) * (r + extra) + dy)
    }

    private func label(_ text: String, angle: Double, r: CGFloat, c: CGPoint, color: Color) -> some View {
        Text(text).font(.system(size: 15)).foregroundStyle(color)
            .position(point(angle, r: r, c: c, extra: 14, dy: 22))
    }
}

/// In-app browser (the original's compass button). Its Done/Close button closes the cover.
private struct SafariView: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        let close = dismiss  // DismissAction is Sendable; do not capture self.
        return Coordinator(onDone: { close() })
    }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    /// Not main-actor isolated: SFSafariViewControllerDelegate is a nonisolated protocol (Swift 6).
    /// UIKit calls it on the main thread, so the close action runs there.
    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let onDone: @MainActor @Sendable () -> Void
        init(onDone: @escaping @MainActor @Sendable () -> Void) { self.onDone = onDone }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            let done = onDone  // Sendable copy, so self is not sent to the main actor.
            MainActor.assumeIsolated { done() }
        }
    }
}
