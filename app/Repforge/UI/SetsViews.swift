import SwiftUI

// Sets tab. Ports of WorkoutsPage.tsx, ExerciseLibraryPage.tsx and CreationSheets.tsx.

enum SetsRoute: Hashable {
    case library
    case workout(String)
    case history(exerciseId: String, workoutId: String?)
    case editSet(setId: String, workoutId: String?)
}

/// Opens the set-entry sheet (openQuickEntry()).
struct EntryRequest: Identifiable, Hashable {
    let id = UUID()
    let exerciseId: String
    let workoutId: String?
    var repeatId: String? = nil
    /// After a save, open the exercise's page (set when recording from a workout plan's list).
    var openAfterSave = false
}

enum CreationKind: Identifiable, Hashable {
    case workout
    case exercise(workoutId: String?, name: String)
    var id: String {
        switch self {
        case .workout: "workout"
        case .exercise(let w, let n): "exercise:\(w ?? ""):\(n)"
        }
    }
}

struct SetsTab: View {
    @Environment(AppModel.self) private var app
    @State private var path: [SetsRoute] = []
    @State private var entry: EntryRequest?
    @State private var creating: CreationKind?
    @State private var openAfterEntry: SetsRoute?

    var body: some View {
        NavigationStack(path: $path) {
            WorkoutsView(path: $path, creating: $creating)
                .navigationDestination(for: SetsRoute.self) { route in
                    switch route {
                    case .library:
                        ExerciseListView(workoutId: nil, path: $path, entry: $entry, creating: $creating)
                    case .workout(let id):
                        ExerciseListView(workoutId: id, path: $path, entry: $entry, creating: $creating)
                            .onAppear { WatchLink.shared.show(id) }
                    case .history(let exerciseId, let workoutId):
                        HistoryView(exerciseId: exerciseId, workoutId: workoutId, path: $path, entry: $entry)
                    case .editSet(let setId, let workoutId):
                        EditSetView(setId: setId, workoutId: workoutId, path: $path, entry: $entry)
                    }
                }
        }
        .sheet(item: $entry, onDismiss: {
            // Push only after the sheet has closed: a push during the close animation can be lost.
            if let route = openAfterEntry { path.append(route) }
            openAfterEntry = nil
        }) { request in
            EntrySheet(request: request) {
                // Recording from a workout plan's list opens that exercise's page above the plan.
                guard request.openAfterSave else { return }
                openAfterEntry = .history(exerciseId: request.exerciseId, workoutId: request.workoutId)
            }
        }
        // Runs on first appear too, so a request made before this tab was built still opens.
        .task(id: app.openExercise) {
            guard let request = app.openExercise else { return }
            entry = nil
            // Back from the exercise returns to its workout plan, not to My Workouts.
            let exercisePage = SetsRoute.history(exerciseId: request.exerciseId, workoutId: request.workoutId)
            path = request.workoutId.map { [SetsRoute.workout($0), exercisePage] } ?? [exercisePage]
            app.openExercise = nil
        }
        .sheet(item: $creating) { kind in
            CreationSheet(kind: kind) { newWorkoutId in
                if let newWorkoutId { path.append(.workout(newWorkoutId)) }
            }
        }
    }
}

// MARK: My Workouts

struct WorkoutsView: View {
    @Environment(AppModel.self) private var app
    @Binding var path: [SetsRoute]
    @Binding var creating: CreationKind?
    @State private var editMode: EditMode = .inactive
    @State private var showSettings = false
    @State private var showStreaks = false
    @State private var infoId: String?
    @State private var archiving: WorkoutRecord?
    @State private var busy = false
    @State private var error: String?

    private var data: BackupData { app.data }

    var body: some View {
        let workouts = data.activeWorkouts
        List {
            Section {
                Button { creating = .workout } label: {
                    Label("New Workout...", systemImage: "plus").foregroundStyle(Theme.green)
                }
                Button { app.show("Custom plans are unavailable.") } label: {
                    Label("New Custom Plan...", systemImage: "wand.and.sparkles").foregroundStyle(Theme.green)
                }
                NavigationLink(value: SetsRoute.library) {
                    CountRow(icon: "books.vertical", iconColor: Theme.green, title: "My Exercises", subtitle: nil,
                             count: data.activeExercises.count)
                }
                .deleteDisabled(true).moveDisabled(true)
                ForEach(workouts, id: \.id) { workout in
                    NavigationLink(value: SetsRoute.workout(workout.id)) {
                        HStack {
                            CountRow(icon: "book.closed", iconColor: Color(hexString: workout.color), title: workout.name,
                                     subtitle: workout.description.isEmpty ? nil : workout.description,
                                     count: memberCount(workout.id))
                            if editMode.isEditing {
                                Button { infoId = workout.id } label: { Image(systemName: "info.circle") }
                                    .buttonStyle(.borderless).accessibilityLabel("Edit \(workout.name)")
                            }
                        }
                    }
                }
                .onMove { from, to in move(workouts, from, to) }
                .onDelete { offsets in if let i = offsets.first { archiving = workouts[i] } }
            } header: {
                Text("My Workouts").font(.headline).foregroundStyle(.secondary).textCase(nil)
            }
            if let error { Section { ErrorText(text: error) } }
            if workouts.isEmpty && !editMode.isEditing {
                Section {
                    ContentUnavailableView {
                        Label("Your next workout starts here", systemImage: "book")
                    } description: {
                        Text("Create a workout, add your exercises, and log your first set.")
                    } actions: {
                        Button("Create a workout") { creating = .workout }
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.editMode, $editMode)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }.tint(.primary).accessibilityLabel("Settings")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { Haptics.selection(); showStreaks = true } label: { Image(systemName: "flame") }.tint(.primary).accessibilityLabel("Streaks")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode.isEditing ? "Done" : "Edit") {
                    withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    error = nil
                }
                .tint(.primary)
                .disabled(busy)
            }
        }
        .sheet(isPresented: $showSettings) { SettingsSheet() }
        .sheet(isPresented: $showStreaks) { StreakSheet() }
        .sheet(item: Binding(get: { infoId.map(IdBox.init) }, set: { infoId = $0?.id })) { box in
            WorkoutInfoSheet(workoutId: box.id) { }
        }
        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
        .confirmationDialog("Archive Workout", isPresented: Binding(get: { archiving != nil }, set: { if !$0 { archiving = nil } }),
                            titleVisibility: .visible, presenting: archiving) { workout in
            Button("Confirm archive workout", role: .destructive) { archive(workout) }
        } message: { workout in
            Text("Archive “\(workout.name)”? Its exercises, memberships and all logged history will remain. Restore it from Settings → Archived Workouts.")
        }
        .tint(.primary)
    }

    private func memberCount(_ workoutId: String) -> Int {
        let active = Set(data.activeExercises.map(\.id))
        return data.workoutExercises.filter { $0.workoutId == workoutId && active.contains($0.exerciseId) }.count
    }

    private func move(_ shown: [WorkoutRecord], _ from: IndexSet, _ to: Int) {
        var ids = shown.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        let archived = data.workouts.filter { $0.archivedAt != nil }.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
        let expected = data.workouts.sorted { $0.sortOrder < $1.sortOrder }
        let order = ids + archived
        submit($busy, $error) {
            try await app.run { d, _ in try d.reorderWorkouts(order, expected: expected) }
        }
    }

    private func archive(_ workout: WorkoutRecord) {
        submit($busy, $error) {
            try await app.run { d, clock in try d.archive(workout: workout.id, archived: true, expected: workout, clock) }
        }
    }
}

struct IdBox: Identifiable { let id: String }

struct CountRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String?
    let count: Int

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(iconColor).frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Exercise lists (My Exercises and a workout's exercises)

struct ExerciseListView: View {
    @Environment(AppModel.self) private var app
    let workoutId: String?
    @Binding var path: [SetsRoute]
    @Binding var entry: EntryRequest?
    @Binding var creating: CreationKind?

    @State private var query = ""
    @State private var active = false
    @FocusState private var searchFocused: Bool
    @State private var busy = false
    @State private var error: String?
    @State private var catalogDetail: String?
    @State private var showNotes = false
    @State private var showMultiset = false
    @State private var showInfo = false
    @State private var showReorder = false
    @State private var showOrganize = false
    @State private var started = false

    private var data: BackupData { app.data }
    private var workout: WorkoutRecord? { data.workout(workoutId) }
    private var key: String { ListKey.make(workoutId) }
    private var preference: ExerciseListPreference {
        data.preferences.exerciseLists?[key] ?? ExerciseListPreference(sort: "recent", showHelp: false)
    }

    var body: some View {
        if workoutId != nil && workout == nil {
            ContentUnavailableView("Workout not found", systemImage: "questionmark.folder")
        } else {
            content
        }
    }

    private var content: some View {
        let latest = latestByExercise()
        let members = workoutId.map(data.members(of:)) ?? []
        let memberIds = Set(members.map(\.exerciseId))
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        var saved: [(ExerciseRecord, String)] = (workoutId != nil && !active)
            ? members.compactMap { m in data.exercise(m.exerciseId).flatMap { $0.archivedAt == nil ? ($0, m.prescriptionText) : nil } }
            : data.activeExercises.map { ($0, $0.defaultPrescriptionText) }
        saved = saved.filter { needle.isEmpty || $0.0.name.lowercased().contains(needle) }
        if !(workoutId != nil && active) {
            switch preference.sort {
            case "alphabetical": saved.sort { $0.0.name.localizedCompare($1.0.name) == .orderedAscending }
            case "recent": saved.sort { a, b in
                let la = latest[a.0.id] ?? .min, lb = latest[b.0.id] ?? .min
                return la != lb ? la > lb : a.0.name.localizedCompare(b.0.name) == .orderedAscending
            }
            default: if workoutId == nil { saved.sort { $0.0.sortOrder < $1.0.sortOrder } }
            }
        }
        let archivedWorkout = workout?.archivedAt != nil

        return List {
            if archivedWorkout {
                Text("Archived workout · History is preserved. Restore from Settings → Archived workouts.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if active, !needle.isEmpty {
                Button { creating = .exercise(workoutId: workoutId, name: String(query.trimmingCharacters(in: .whitespaces).prefix(120))) } label: {
                    Label("Create “\(query.trimmingCharacters(in: .whitespaces))”", systemImage: "plus").foregroundStyle(Theme.green)
                }
            }
            if preference.showHelp, !saved.isEmpty, !(workoutId != nil && active), !data.preferences.dismissedTipIds.contains("exercise-swipe") {
                TipCard(id: "exercise-swipe", title: "Quickly Log a Set", text: "Swipe right on an exercise to record.")
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if let workoutId, active {
                if !saved.isEmpty {
                    Section("My Exercises") {
                        ForEach(saved, id: \.0.id) { exercise, _ in
                            HStack(spacing: 12) {
                                MembershipToggle(included: memberIds.contains(exercise.id), name: exercise.name) {
                                    toggle(workoutId, exercise.id, !memberIds.contains(exercise.id))
                                }
                                .disabled(busy || archivedWorkout)
                                NavigationLink(value: SetsRoute.history(exerciseId: exercise.id, workoutId: workoutId)) { Text(exercise.name) }
                            }
                        }
                    }
                }
            } else if !saved.isEmpty {
                Section {
                    ForEach(saved, id: \.0.id) { exercise, prescription in
                        rowLink(exercise.id) {
                            ExerciseRow(exercise: exercise, prescription: workoutId == nil ? nil : prescription,
                                        last: latest[exercise.id], showHelp: preference.showHelp, bold: workoutId != nil)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            // Original: green "Record" button with text only.
                            Button { Haptics.selection(); entry = EntryRequest(exerciseId: exercise.id, workoutId: workoutId, openAfterSave: workoutId != nil) } label: {
                                Text("Record")
                            }
                            .tint(Theme.green)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { Haptics.selection(); remove(exercise) } label: {
                                Text(workoutId == nil ? "Archive" : "Remove")
                            }
                            .tint(Color(hex: 0xEB524D))
                        }
                    }
                } header: {
                    // Original: the description is a centred white 15 pt line just above the card.
                    if let description = workout?.description, !description.isEmpty {
                        Text(description).font(.system(size: 15)).foregroundStyle(.primary).textCase(nil)
                            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    }
                }
            }
            if workoutId == nil, !active, saved.isEmpty {
                ContentUnavailableView {
                    Label("No exercises yet", systemImage: "dumbbell")
                } description: { Text("Search for an exercise or create your own.") } actions: {
                    Button("Create an exercise") { creating = .exercise(workoutId: nil, name: "") }
                }
                .listRowBackground(Color.clear)
            }
            if active { catalogSection(memberIds: memberIds) }
            if let error, catalogDetail == nil { ErrorText(text: error) }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(workout?.name ?? "Exercises")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if workoutId != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { app.show("Workout sharing is not implemented. Use Settings to export your data.") } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .tint(.primary)
                    .accessibilityLabel("Share workout")
                }
            }
            ToolbarItem(placement: .topBarTrailing) { optionsMenu.tint(.primary) }
        }
        .safeAreaInset(edge: .bottom) { searchBar(archivedWorkout: archivedWorkout) }
        .onAppear {
            guard !started else { return }
            started = true
            // An empty workout opens with search active, like the web app.
            if let w = workout, w.archivedAt == nil, members.isEmpty { active = true }
        }
        .sheet(isPresented: $showNotes) { if let workoutId { WorkoutNotesSheet(workoutId: workoutId) } }
        .sheet(isPresented: $showMultiset) { MultisetSheet(exerciseId: nil) }
        .sheet(isPresented: $showInfo) {
            if let workoutId { WorkoutInfoSheet(workoutId: workoutId) { path.removeAll() } }
        }
        .sheet(isPresented: $showReorder) { ExerciseReorderSheet(workoutId: workoutId) }
        .sheet(isPresented: $showOrganize) { OrganizeSheet(workoutId: workoutId) }
        .sheet(item: Binding(get: { catalogDetail.map(IdBox.init) }, set: { catalogDetail = $0?.id })) { box in
            CatalogDetailSheet(catalogId: box.id, workoutId: workoutId)
        }
    }

    /// In a workout the original shows no row chevron: a hidden link behind the row keeps navigation.
    @ViewBuilder private func rowLink(_ exerciseId: String, @ViewBuilder row: () -> ExerciseRow) -> some View {
        let route = SetsRoute.history(exerciseId: exerciseId, workoutId: workoutId)
        if workoutId == nil {
            NavigationLink(value: route) { row() }
        } else {
            ZStack {
                NavigationLink(value: route) { EmptyView() }.opacity(0)
                row()
            }
        }
    }

    private var optionsMenu: some View {
        Menu {
            if workoutId != nil { Button { showInfo = true } label: { Label("Info", systemImage: "info.circle") } }
            Menu {
                Picker("Sort By", selection: Binding(get: { preference.sort }, set: { sort in setSort(sort) })) {
                    Label("Recently Done", systemImage: "clock").tag("recent")
                    Label("Alphabetical", systemImage: "textformat.abc").tag("alphabetical")
                    Label("Manual", systemImage: "list.number").tag("manual")
                }
                .pickerStyle(.inline)
                Divider()
                Button { showOrganize = true } label: { Label("Organize Exercises…", systemImage: "line.3.horizontal") }
            } label: {
                Label("Sort By", systemImage: "arrow.up.arrow.down")
                Text(["recent": "Recently Done", "alphabetical": "Alphabetical", "manual": "Manual"][preference.sort] ?? "")
            }
            if preference.sort == "manual" {
                Button { showReorder = true } label: { Label("Reorder", systemImage: "line.3.horizontal") }
            }
            Button {
                let show = !preference.showHelp
                submit($busy, $error) { try await app.run { d, clock in try d.saveListPreference(workoutId: workoutId, clock) { $0.showHelp = show } } }
            } label: { Label(preference.showHelp ? "Hide Help" : "Show Help", systemImage: preference.showHelp ? "questionmark.circle.fill" : "questionmark.circle") }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Exercise list options")
    }

    private func searchBar(archivedWorkout: Bool) -> some View {
        HStack(spacing: 10) {
            if workoutId != nil, !active {
                Button { showNotes = true } label: { Image(systemName: "note.text").font(.title3).frame(width: 48, height: 48) }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .disabled(archivedWorkout)
                    .accessibilityLabel("Workout notes")
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(workoutId != nil ? "Search or add/remove" : "Search or add", text: $query)
                    .focused($searchFocused)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .onSubmit { searchFocused = false }
                    .accessibilityLabel("Search exercises")
                if active, !query.isEmpty {
                    Button { query = ""; searchFocused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .accessibilityLabel("Clear exercise search")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .glassEffect(.regular.interactive(), in: .capsule)
            if active {
                Button {
                    query = ""; active = false; error = nil; searchFocused = false
                } label: { Image(systemName: "xmark").font(.title3).frame(width: 48, height: 48) }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Close exercise search")
            }
            if workoutId != nil, !active {
                Button { showMultiset = true } label: { Image(systemName: "plus.square.on.square").font(.title3).frame(width: 48, height: 48) }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .disabled(archivedWorkout)
                    .accessibilityLabel("Add Multiset")
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .onChange(of: searchFocused) { _, focused in if focused { withAnimation { active = true } } }
    }

    @ViewBuilder
    private func catalogSection(memberIds: Set<String>) -> some View {
        let results = Catalog.searchLibrary(query)
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        Section {
            ForEach(searching ? results : Array(results.prefix(Catalog.classic.count))) { catalogRow($0, memberIds: memberIds) }
            if results.isEmpty {
                Text(query.trimmingCharacters(in: .whitespaces).isEmpty ? "No catalog exercises." : "No matching catalog exercises. Create your own above.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Create an exercise") { creating = .exercise(workoutId: workoutId, name: "") }
            }
        } header: {
            // Original: gray "By Popularity" headline above the catalog card, not small caps.
            Text(searching ? "Exercise Library" : "By Popularity").font(.headline).foregroundStyle(Color(dark: 0x8D8D92, light: 0x8A8A8E)).textCase(nil)
        }
        if !searching, results.count > Catalog.classic.count {
            Section {
                ForEach(Array(results.dropFirst(Catalog.classic.count))) { catalogRow($0, memberIds: memberIds) }
            } header: {
                Text("All Exercises").font(.headline).foregroundStyle(Color(dark: 0x8D8D92, light: 0x8A8A8E)).textCase(nil)
            }
        }
    }

    @ViewBuilder
    private func catalogRow(_ template: CatalogEntry, memberIds: Set<String>) -> some View {
        let existing = data.exercises.first { $0.catalogId == template.id && $0.archivedAt == nil }
        let included = existing != nil && (workoutId == nil || memberIds.contains(existing!.id))
        if let existing, included {
            HStack(spacing: 12) {
                if let workoutId {
                    MembershipToggle(included: true, name: existing.name) { toggle(workoutId, existing.id, false) }.disabled(busy)
                } else {
                    Image(systemName: "checkmark").foregroundStyle(Theme.green)
                }
                NavigationLink(value: SetsRoute.history(exerciseId: existing.id, workoutId: workoutId)) { Text(existing.name) }
            }
        } else {
            HStack(spacing: 12) {
                // Original (measured 2026-12-11): thin green plus #60D26D in a gray circle #2C2C2F.
                Button { addTemplate(template.id, memberIds: memberIds) } label: {
                    Image(systemName: "plus").font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color(dark: 0x60D26D, light: 0x34C759))
                        .frame(width: 21, height: 21)
                        .background(Color(dark: 0x2C2C2F, light: 0xE5E5EA), in: .circle)
                }
                .buttonStyle(.borderless)
                .disabled(busy || workout?.archivedAt != nil)
                .accessibilityLabel("Add \(template.name)")
                if let info = template.info { LibraryThumb(exercise: info) }
                Button { catalogDetail = template.id } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(template.name).foregroundStyle(.primary)
                        Text(template.primary.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless).tint(.primary)
                Button { catalogDetail = template.id } label: {
                    Image(systemName: "questionmark.circle").foregroundStyle(Theme.secondary)
                }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("About \(template.name)")
            }
        }
    }

    private func latestByExercise() -> [String: Int64] {
        var map: [String: Int64] = [:]
        for set in data.sets { map[set.exerciseId] = max(map[set.exerciseId] ?? .min, set.performedAtMs) }
        return map
    }

    private func setSort(_ sort: String) {
        let wasManual = preference.sort == "manual"
        submit($busy, $error) {
            try await app.run { d, clock in try d.saveListPreference(workoutId: workoutId, clock) { $0.sort = sort } }
            if sort == "manual" && !wasManual { showReorder = true }
        }
    }

    private func toggle(_ workoutId: String, _ exerciseId: String, _ included: Bool) {
        submit($busy, $error) {
            try await app.run { d, _ in try d.setMembership(workoutId: workoutId, exerciseId: exerciseId, included: included) }
        }
    }

    private func addTemplate(_ id: String, memberIds: Set<String>) {
        if let workoutId, let existing = data.exercises.first(where: { $0.catalogId == id }), existing.archivedAt == nil {
            toggle(workoutId, existing.id, !memberIds.contains(existing.id))
        } else if let entry = Catalog.entry(id), !Catalog.matches(entry, data.exercises).isEmpty {
            catalogDetail = id
        } else {
            submit($busy, $error) {
                _ = try await app.run { d, clock in try d.saveCatalogExercise(id, existingId: nil, confirmed: false, workoutId: workoutId, clock) }
            }
        }
    }

    private func remove(_ exercise: ExerciseRecord) {
        let workoutId = workoutId
        submit($busy, $error) {
            if let workoutId {
                try await app.remove("Exercise removed") { d, _ in try d.setMembership(workoutId: workoutId, exerciseId: exercise.id, included: false) }
            } else {
                try await app.remove("Exercise archived") { d, clock in try d.archive(exercise: exercise.id, archived: true, expected: exercise, clock) }
            }
        }
    }
}

struct MembershipToggle: View {
    let included: Bool
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: included ? "checkmark" : "plus")
                .font(.footnote.weight(.bold))
                .foregroundStyle(included ? .black : Theme.green)
                .frame(width: 26, height: 26)
                .background(included ? AnyShapeStyle(Theme.green) : AnyShapeStyle(Color.clear), in: .circle)
                .overlay(Circle().stroke(Theme.green, lineWidth: included ? 0 : 1.5))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(included ? "Remove" : "Add") \(name) \(included ? "from" : "to") workout")
        .accessibilityAddTraits(included ? .isSelected : [])
    }
}

struct ExerciseRow: View {
    let exercise: ExerciseRecord
    let prescription: String?
    let last: Int64?
    let showHelp: Bool
    var bold = false

    var body: some View {
        HStack(spacing: 12) {
            if showHelp { Image(systemName: "dumbbell").font(.title3).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 1) {
                Text(exercise.name).fontWeight(bold ? .semibold : .regular).lineLimit(2)
                if let prescription, !prescription.isEmpty { Text(prescription).font(.system(size: 15)).foregroundStyle(bold ? .primary : .secondary) }
                if showHelp {
                    Text(exercise.catalogId.flatMap { Catalog.entry($0)?.primary.joined(separator: ", ") } ?? "Swipe right to log a set")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let last {
                // Recent rows tick every second, older rows every minute (LastLog in the web app).
                TimelineView(.periodic(from: .now, by: Dates.now() - last < 3_600_000 ? 1 : 60)) { _ in
                    Text(Dates.sinceLabel(ms: last, now: Dates.now())).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Create workout / exercise (CreationSheets.tsx)

struct CreationSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let kind: CreationKind
    let created: (String?) -> Void
    @State private var name = ""
    @State private var description = ""
    @State private var busy = false
    @State private var error: String?
    @State private var draftId = IDs.make()
    @FocusState private var focused: Bool

    private var isWorkout: Bool { if case .workout = kind { true } else { false } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField(isWorkout ? "Upper Body" : "Flat Dumbbell Press", text: $name)
                        .focused($focused)
                        .accessibilityLabel(isWorkout ? "Workout name" : "Exercise name")
                }
                Section(isWorkout ? "Description" : "Prescription") {
                    TextField(isWorkout ? "Chest, Biceps, Shoulders" : "3 x 8–12 reps", text: $description)
                }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle(isWorkout ? "New Workout" : "New Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy).tint(.primary) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Saving…" : "Create") { save() }
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty).tint(.primary)
                }
            }
            .onAppear {
                if case .exercise(_, let initial) = kind, name.isEmpty { name = initial }
                focused = true
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save() {
        let id = draftId, name = name, description = description, kind = kind
        submit($busy, $error) {
            switch kind {
            case .workout:
                _ = try await app.run { d, clock in try d.createWorkout(id: id, name: name, description: description, clock) }
                dismiss()
                created(id)
            case .exercise(let workoutId, _):
                _ = try await app.run { d, clock in try d.createExercise(id: id, name: name, prescription: description, workoutId: workoutId, clock) }
                dismiss()
                created(nil)
            }
        }
    }
}
