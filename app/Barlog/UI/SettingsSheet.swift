import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Reads a backup file away from the main thread. The file is only read, never written.
enum BackupFile {
    @concurrent static func read(_ url: URL) async throws -> Backup {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > BackupValidator.maxBytes {
            throw BackupError.invalid("file exceeds 20 MB.")
        }
        let data = try Data(contentsOf: url)
        try Task.checkCancellation()
        return try BackupValidator.parse(data)
    }
}

/// Import steps: read and check the file, ask the user, then replace the data in one save.
/// The busy state starts at once and always ends, on success, failure or cancel.
@Observable
@MainActor
final class ImportFlow {
    enum State {
        case idle
        case working(ImportStage)
        case confirm(Backup)
        case done(String)
        case failed(String)
    }

    var state: State = .idle
    private var task: Task<Void, Never>?

    var isWorking: Bool { if case .working = state { true } else { false } }

    func read(_ url: URL) {
        guard !isWorking else { return }
        state = .working(.reading)
        task = Task {
            do {
                let backup = try await BackupFile.read(url)
                state = .confirm(backup)
            } catch is CancellationError {
                state = .idle
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func apply(_ backup: Backup, store: BarlogStore, refresh: @escaping @MainActor () async -> Void) {
        guard !isWorking else { return }
        state = .working(.writing(done: 0, total: backup.data.recordCount))
        task = Task {
            do {
                try await store.replaceAll(with: backup) { stage in
                    Task { @MainActor [weak self] in self?.progress(stage) }
                }
                await refresh()
                let d = backup.data
                state = .done("Imported \(d.sets.count) sets, \(d.exercises.count) exercises, \(d.workouts.count) workouts and \(d.sessions.count) sessions.")
            } catch is CancellationError {
                state = .done("Import cancelled. Nothing was changed.")
            } catch {
                state = .failed("Import failed. Nothing was changed. \(error.localizedDescription)")
            }
        }
    }

    func cancel() { task?.cancel() }

    private func progress(_ stage: ImportStage) {
        if isWorking { state = .working(stage) }
    }
}

enum SettingsPage: Hashable { case account, profile, archives, shortcuts, display, streaks, reminders, help, versions, data }

/// A file made ready for the share sheet. It stays in the temporary folder until iOS removes it.
struct PreparedFile: Identifiable, Equatable {
    let url: URL
    let made: String
    var id: URL { url }
}

/// Writes backup and CSV exports off the main thread (SettingsSheet.tsx export steps).
enum ExportFile {
    @concurrent static func json(_ data: BackupData, appVersion: String) async throws -> PreparedFile {
        let exportedAt = Dates.isoTimestamp(Dates.now())
        let backup = Backup(format: BackupValidator.format, formatVersion: 10, schemaVersion: 10, appVersion: appVersion, exportedAt: exportedAt, data: data)
        try BackupValidator.validate(data: data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let bytes = try encoder.encode(backup)
        _ = try BackupValidator.parse(bytes)   // the file must import again before it is offered
        return try write(bytes, name: "\(StoredNames.base)-\(exportedAt.prefix(10)).json", made: exportedAt)
    }

    @concurrent static func csv(_ data: BackupData, sets: Bool) async throws -> PreparedFile {
        let exportedAt = Dates.isoTimestamp(Dates.now())
        func cell(_ value: Any?) -> String {
            let text: String
            switch value {
            case nil: text = ""
            case let v as String: text = v
            case let v as Int: text = String(v)
            case let v as Int64: text = String(v)
            case let v as WeightUnit: text = v.rawValue
            default: text = "\(value!)"
            }
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var lines: [String]
        if sets {
            lines = ["id,exerciseId,workoutId,sessionId,reps,weightValue,weightUnit,durationSeconds,performedAtMs,performedLocalDate,timeZoneOffsetMinutes,notes"]
            lines += data.sets.map { s in
                [cell(s.id), cell(s.exerciseId), cell(s.workoutId), cell(s.sessionId), cell(s.reps), cell(s.weightValue), cell(s.weightUnit),
                 cell(s.durationSeconds), cell(s.performedAtMs), cell(s.performedLocalDate), cell(s.timeZoneOffsetMinutes), cell(s.notes)].joined(separator: ",")
            }
        } else {
            lines = ["id,activityTypeId,status,startedAtMs,endedAtMs,startedLocalDate,pausedDurationMs,notes"]
            lines += data.sessions.map { s in
                [cell(s.id), cell(s.activityTypeId), cell(s.status), cell(s.startedAtMs), cell(s.endedAtMs), cell(s.startedLocalDate),
                 cell(s.pausedDurationMs), cell(s.notes)].joined(separator: ",")
            }
        }
        return try write(Data(lines.joined(separator: "\r\n").utf8), name: "\(StoredNames.base)-\(sets ? "sets" : "sessions")-\(exportedAt.prefix(10)).csv", made: exportedAt)
    }

    private static func write(_ bytes: Data, name: String, made: String) throws -> PreparedFile {
        let folder = FileManager.default.temporaryDirectory.appending(path: "exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try bytes.write(to: url, options: .atomic)
        return PreparedFile(url: url, made: made)
    }
}

struct SettingsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var flow = ImportFlow()
    @State private var path: [SettingsPage] = []
    @State private var restOpen = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    NavigationLink(value: SettingsPage.account) { Label("Account", systemImage: "person.crop.circle") }
                    unavailable("Plates Keyboard", "circle.circle")
                    Picker(selection: Binding(get: { app.unit }, set: { unit in save { $0.unit = unit } })) {
                        Text("Metric (kg/km)").tag(WeightUnit.kg)
                        Text("Imperial (lb/mi)").tag(WeightUnit.lb)
                    } label: { Label("Unit", systemImage: "scalemass") }
                    unavailable("Integrations", "applewatch")
                    NavigationLink(value: SettingsPage.shortcuts) { Label("Shortcuts", systemImage: "square.2.layers.3d") }
                    NavigationLink(value: SettingsPage.display) { Label("Display", systemImage: "iphone") }
                    NavigationLink(value: SettingsPage.streaks) { Label("Streaks", systemImage: "flame") }
                    unavailable("Record Celebrations", "trophy")
                }
                Section {
                    NavigationLink(value: SettingsPage.reminders) { Label("Workout Reminders", systemImage: "calendar") }
                    Button { restOpen = true } label: {
                        HStack { Label("Default Interset Rest", systemImage: "timer").foregroundStyle(.primary); Spacer(); Text(Format.rest(app.preferences.restSeconds ?? 120)).foregroundStyle(.secondary) }
                    }
                }
                Section {
                    NavigationLink(value: SettingsPage.help) { Label("Help & Feedback", systemImage: "questionmark.circle") }
                    NavigationLink(value: SettingsPage.versions) { Label("Version History", systemImage: "info.circle") }
                }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(flow.isWorking || busy) } }
            .navigationDestination(for: SettingsPage.self) { page in
                SettingsPageView(page: page, flow: flow, path: $path)
            }
            .sheet(isPresented: $restOpen) { RestDefaultSheet() }
        }
        .interactiveDismissDisabled(flow.isWorking || busy)
    }

    private func unavailable(_ title: String, _ symbol: String) -> some View {
        HStack { Label(title, systemImage: symbol); Spacer(); Text("Unavailable").foregroundStyle(.secondary) }.foregroundStyle(.secondary)
    }

    private func save(_ change: @escaping @Sendable (inout SettingsRecord) -> Void) {
        submit($busy, $error) { try await app.run { d, clock in d.updatePreferences(clock, change) } }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (build \(build))"
    }
}

private struct SettingsPageView: View {
    @Environment(AppModel.self) private var app
    let page: SettingsPage
    let flow: ImportFlow
    @Binding var path: [SettingsPage]
    @State private var busy = false
    @State private var error: String?
    @State private var name = ""
    @State private var prepared: PreparedFile?
    @State private var stage: String?
    @State private var pickingJson = false

    var body: some View {
        List { content }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .disabled(flow.isWorking)
            .fileImporter(isPresented: $pickingJson, allowedContentTypes: [.json, .plainText, .data]) { result in
                switch result {
                case .success(let url): flow.read(url)
                case .failure(let error): flow.state = .failed("Could not open the file: \(error.localizedDescription)")
                }
            }
            .overlay { if case .working(let stage) = flow.state { BusyOverlay(stage: stage, onCancel: flow.cancel) } }
            .alert("Replace data on this device?", isPresented: confirmShown, presenting: pendingBackup) { backup in
                Button("Replace and import", role: .destructive) {
                    if let store = app.store { flow.apply(backup, store: store) { await app.reloadAfterImport() } }
                }
                Button("Cancel import", role: .cancel) { flow.state = .idle }
            } message: { backup in
                let d = backup.data
                Text("\(d.workouts.count) workouts · \(d.exercises.count) exercises · \(d.sets.count) sets · \(d.sessions.count) sessions\n\(d.customMuscles.count) custom muscles · \(d.bodyWeights.count) body weight entries\n\nExport your current data first. This replaces all current workouts, exercises, sets, sessions, muscle assignments, body weight entries and preferences, including any running timer.")
            }
            .alert(resultTitle, isPresented: resultShown) {
                Button("OK", role: .cancel) { flow.state = .idle }
            } message: { Text(resultMessage) }
    }

    private var title: String {
        switch page {
        case .account: "Account"
        case .profile: "Profile"
        case .archives: "Archived Workouts"
        case .shortcuts: "Shortcuts"
        case .display: "Display"
        case .streaks: "Streaks"
        case .reminders: "Workout Reminder"
        case .help: "Help & Feedback"
        case .versions: "Version History"
        case .data: "Data"
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .account: account
        case .profile: profile
        case .archives: archives
        case .shortcuts:
            Section {
                Text("Apple Shortcuts actions arrive with a later native build. The web app's shortcuts keep working until then.").foregroundStyle(.secondary)
            }
        case .display: display
        case .streaks: streaks
        case .reminders: reminders
        case .help: help
        case .versions:
            Section {
                LabeledContent("Version", value: SettingsSheet.version)
                Text("\(Brand.name) Native is a pre-1.0 rewrite of the \(Brand.name) web app. The release version is not a measure of completeness.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .data: EmptyView()
        }
        if let stage { Section { HStack { ProgressView(); Text(stage) } } }
        if let error { ErrorText(text: error) }
    }

    // MARK: Account, export and import

    @ViewBuilder private var account: some View {
        let profile = app.preferences.profile
        Section {
            HStack(spacing: 14) {
                avatar(profile?.photo).frame(width: 56, height: 56)
                VStack(alignment: .leading) {
                    Text(profile?.name.isEmpty == false ? profile!.name : "Username not set").font(.headline)
                    Text("Local profile").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        Section {
            Button(profile?.name.isEmpty == false ? "Edit Username" : "Create Username") { name = profile?.name ?? ""; path.append(.profile) }
            NavigationLink(value: SettingsPage.archives) { Label("Archived Workouts", systemImage: "clock.arrow.circlepath") }
        }
        Section("Export") {
            Button { export { try await ExportFile.csv($0, sets: true) } } label: { Label("Export Set Data", systemImage: "scalemass") }
            Button { export { try await ExportFile.csv($0, sets: false) } } label: { Label("Export Session Data", systemImage: "timer") }
        }
        Section {
            Button {
                let version = app.appVersion
                export { try await ExportFile.json($0, appVersion: version) }
            } label: { Label(stage?.hasPrefix("Prep") == true ? stage! : "Export JSON", systemImage: "square.and.arrow.down") }
            Button { pickingJson = true } label: { Label("Import JSON", systemImage: "doc.badge.arrow.up") }
                .disabled(app.store == nil)
            NavigationLink { CsvImportView() } label: { Label("Import from \(Brand.name) CSV", systemImage: "tablecells") }
        } header: { Text("Backup & Import") } footer: {
            Text("Import replaces all data in \(Brand.name) Native only. The web app and the backup file are not changed.")
        }
        if let prepared {
            Section("Backup ready") {
                Text("\(prepared.url.lastPathComponent)\n\(prepared.made)").font(.footnote)
                ShareLink(item: prepared.url) { Label("Share / Save to Files", systemImage: "square.and.arrow.up") }
                Text("Choose Save to Files in the share sheet. Confirm the file is present before closing Settings.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func avatar(_ photo: String?) -> some View {
        Group {
            if let photo, let comma = photo.firstIndex(of: ","), let data = Data(base64Encoded: String(photo[photo.index(after: comma)...])),
               let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
            }
        }
        .clipShape(.circle)
    }

    private func export(_ make: @escaping @Sendable (BackupData) async throws -> PreparedFile) {
        guard !busy else { return }
        busy = true
        error = nil
        stage = "Preparing backup…"
        let data = app.data
        Task {
            do { prepared = try await make(data) } catch { self.error = "Could not export your data. \(error.localizedDescription)" }
            stage = nil
            busy = false
        }
    }

    @ViewBuilder private var profile: some View {
        Section("Username") {
            TextField("Username", text: $name).onChange(of: name) { name = String(name.prefix(60)) }
        }
        Section {
            Button(busy ? "Saving…" : "Save") {
                let clean = name.trimmingCharacters(in: .whitespaces), photo = app.preferences.profile?.photo
                submit($busy, $error) {
                    try await app.run { d, clock in d.updatePreferences(clock) { $0.profile = Profile(name: clean, photo: photo) } }
                    path.removeLast()
                }
            }
            .disabled(busy)
            if app.preferences.profile?.photo != nil {
                Button("Remove Profile Image", role: .destructive) {
                    let current = app.preferences.profile?.name ?? ""
                    submit($busy, $error) { try await app.run { d, clock in d.updatePreferences(clock) { $0.profile = Profile(name: current, photo: nil) } } }
                }
            }
        }
    }

    @ViewBuilder private var archives: some View {
        let archived = app.data.workouts.filter { $0.archivedAt != nil }
        Section {
            if archived.isEmpty { Text("No archived workouts").foregroundStyle(.secondary) }
            ForEach(archived, id: \.id) { w in
                HStack {
                    Text(w.name)
                    Spacer()
                    Button("Restore") {
                        submit($busy, $error) { try await app.run { d, clock in try d.archive(workout: w.id, archived: false, expected: w, clock) } }
                    }
                    .buttonStyle(.borderless).disabled(busy)
                }
            }
        } footer: { Text("Archived workouts keep their exercises and all history.") }
    }

    // MARK: Display, streaks, reminders

    @ViewBuilder private var display: some View {
        Section {
            Picker(selection: Binding(get: { app.preferences.appearance ?? "dark" }, set: { value in save { $0.appearance = value } })) {
                Text("Match Device").tag("system")
                Text("Always Light").tag("light")
                Text("Always Dark").tag("dark")
            } label: { Label("Theme", systemImage: "paintpalette") }
            Picker(selection: Binding(get: { app.preferences.notepadMode == true }, set: { value in save { $0.notepadMode = value } })) {
                Text("On").tag(true)
                Text("Off").tag(false)
            } label: { Label("Notepad Mode", systemImage: "note.text") }
        } footer: { Text("Notepad Mode keeps the screen awake while \(Brand.name) is open.") }
    }

    @ViewBuilder private var streaks: some View {
        let goal = app.preferences.streakGoal ?? 3
        Section("Workout Goal") {
            Stepper("\(goal) workouts per week", value: Binding(get: { goal }, set: { value in save { $0.streakGoal = value } }), in: 1...7)
        }
        Section {
            Toggle("Streak Celebration", isOn: Binding(get: { app.preferences.streakCongratulations ?? false }, set: { on in
                withPermission(on) { $0.streakCongratulations = on }
            }))
        } header: { Text("Notifications") } footer: {
            Text("A notification right after the first set of the day that keeps your streak going.")
        }
    }

    @ViewBuilder private var reminders: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "calendar.badge.clock").font(.system(size: 56)).foregroundStyle(Theme.green)
                Text("Get a notification when it’s been a while since your last workout.").multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
        Section {
            Picker("Remind after", selection: Binding(get: { app.preferences.workoutReminderDays ?? 0 }, set: { days in
                withPermission(days > 0) { $0.workoutReminderDays = days }
            })) {
                Text("Off").tag(0)
                ForEach([1, 2, 3, 4, 5, 7, 14], id: \.self) { n in Text("\(n) \(n == 1 ? "day" : "days") inactive").tag(n) }
            }
        }
    }

    @ViewBuilder private var help: some View {
        Section("Sets") {
            Text("Swipe right on an exercise to log a set. Swipe right on a set to repeat it; swipe left to delete it. Undo appears for five seconds.")
            Text("The Weight chip fills in your latest body weight. The date chip backfills a set at another time.")
        }
        Section("Sessions") {
            Text("Start a session from the bar above the tabs. Sets you log while it runs are linked to it. After 10 minutes without a set, \(Brand.name) asks whether you are done; Finish Workout ends at your last set.")
        }
        Section("Data") {
            Text("Everything stays on this iPhone. Export JSON regularly and keep the file in Files or iCloud Drive.")
        }
    }

    private func save(_ change: @escaping @Sendable (inout SettingsRecord) -> Void) {
        submit($busy, $error) { try await app.run { d, clock in d.updatePreferences(clock, change) } }
    }

    /// Turning a notification on first asks iOS for permission (settingsNotifications in the web app).
    private func withPermission(_ needed: Bool, _ change: @escaping @Sendable (inout SettingsRecord) -> Void) {
        submit($busy, $error) {
            if needed, !(try await Notifier.requestPermission()) {
                throw StoreError(message: "Notifications are disabled in iPhone Settings.")
            }
            try await app.run { d, clock in d.updatePreferences(clock, change) }
        }
    }

    // MARK: Import alerts

    private var pendingBackup: Backup? { if case .confirm(let backup) = flow.state { backup } else { nil } }
    private var confirmShown: Binding<Bool> {
        Binding(get: { pendingBackup != nil }, set: { if !$0, pendingBackup != nil { flow.state = .idle } })
    }
    private var resultShown: Binding<Bool> {
        Binding(get: { switch flow.state { case .done, .failed: true; default: false } }, set: { if !$0 { flow.state = .idle } })
    }
    private var resultTitle: String { if case .failed = flow.state { "Import failed" } else { "Import" } }
    private var resultMessage: String {
        switch flow.state {
        case .done(let message), .failed(let message): message
        default: ""
        }
    }
}

/// Import from the original app's set-export CSV, with the same review rules as the web app.
struct CsvImportView: View {
    @Environment(AppModel.self) private var app
    @State private var picking = false
    @State private var document: BarlogCsv.Document?
    @State private var offsetText = Self.deviceOffset
    @State private var column: WeightUnit = .lb
    @State private var choices = BarlogCsv.Choices()
    @State private var preview: BarlogCsv.Preview?
    @State private var baseline: [String] = []
    @State private var busy = false
    @State private var error: String?
    @State private var result: String?

    static var deviceOffset: String {
        let m = -Dates.offsetMinutes(at: Dates.now())
        return String(format: "%@%02d:%02d", m < 0 ? "-" : "+", abs(m) / 60, abs(m) % 60)
    }

    var body: some View {
        List {
            Section {
                Button { picking = true } label: { Label(busy && document == nil ? "Checking CSV…" : "Choose CSV file", systemImage: "doc") }
                    .disabled(busy)
            } footer: { Text("Choose the original \(Brand.name) set-export CSV without editing its columns.") }
            if document != nil {
                Section {
                    LabeledContent("UTC offset") {
                        TextField("+08:00", text: $offsetText).multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
                    }
                    Picker("Weight column", selection: $column) {
                        Text("Weight (lb)").tag(WeightUnit.lb)
                        Text("Weight (kg)").tag(WeightUnit.kg)
                    }
                } footer: {
                    Text("The export has no time zone and does not identify the originally entered unit. The selected column is stored exactly; both original weight strings are kept.")
                }
                .onChange(of: offsetText) { refresh() }
                .onChange(of: column) { refresh() }
            }
            if let p = preview { previewSections(p) }
            if let result { Section { Label(result, systemImage: "checkmark.circle").foregroundStyle(Theme.green) } }
            if let error { ErrorText(text: error) }
        }
        .navigationTitle("Import CSV")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText, .data]) { r in
            if case .success(let url) = r { read(url) } else if case .failure(let e) = r { error = e.localizedDescription }
        }
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder private func previewSections(_ p: BarlogCsv.Preview) -> some View {
        Section("Preview") {
            LabeledContent("Source records", value: "\(p.actions.count)")
            LabeledContent("New sets", value: "\(p.newSets)")
            LabeledContent("New exercises", value: "\(p.newExercises)")
            LabeledContent("Matched exercises", value: "\(p.matchedExercises)")
            LabeledContent("Skipped or already imported", value: "\(p.skipped)")
            LabeledContent("Invalid", value: "\(p.invalid)")
            LabeledContent("Needs review", value: "\(p.unresolved)")
            if p.document.kind == "sessions" { Text("Session records are not supported yet. No session data will be imported.").foregroundStyle(.secondary) }
            ForEach(p.errors, id: \.self) { Text($0).foregroundStyle(Theme.red) }
        }
        let review = p.exercises.filter { $0.needsReview || p.choices.exercises[$0.name] != nil }
        if !review.isEmpty {
            Section("Exercise names") {
                ForEach(review) { m in
                    Picker(m.name, selection: Binding(get: { choices.exercises[m.name] ?? "" }, set: { choices.exercises[m.name] = $0.isEmpty ? nil : $0; refresh() })) {
                        Text("Choose…").tag("")
                        Text("New exercise").tag("new")
                        ForEach(m.candidates, id: \.id) { e in Text(e.name + (e.archivedAt != nil ? " (archived)" : "")).tag(e.id) }
                    }
                }
            }
        }
        let rows = p.actions.filter { $0.status == .review || (choices.rows[$0.id] != nil) }
        if !rows.isEmpty {
            Section {
                ForEach(rows) { a in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Row \(a.row.number): \(a.exerciseName) · \(a.row.cells[1]) · \(a.row.cells[2]) rep").font(.subheadline)
                        if let reason = a.reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
                        Picker("Decision", selection: Binding(get: { choices.rows[a.id] ?? "" }, set: { choices.rows[a.id] = $0.isEmpty ? nil : $0; refresh() })) {
                            Text("Review").tag("")
                            Text("Import").tag("add")
                            Text("Skip").tag("skip")
                        }
                        .pickerStyle(.segmented)
                    }
                }
            } header: { Text("Rows to review") }
        }
        if p.invalid > 0 {
            Section {
                Toggle("Import valid rows and leave \(p.invalid) invalid rows out", isOn: Binding(get: { choices.acceptInvalid }, set: { choices.acceptInvalid = $0; refresh() }))
            }
        }
        Section {
            Button(busy ? "Importing…" : "Import") { commit(p) }.disabled(!p.canImport || busy)
        } footer: {
            Text("Repeat imports of the same export are skipped using saved import receipts. Overlaps and existing sets at the same time need an explicit decision.")
        }
    }

    private func read(_ url: URL) {
        busy = true
        error = nil
        result = nil
        Task {
            do {
                document = try await Self.load(url)
                choices = BarlogCsv.Choices()
                refresh()
            } catch { self.error = error.localizedDescription; document = nil; preview = nil }
            busy = false
        }
    }

    @concurrent private static func load(_ url: URL) async throws -> BarlogCsv.Document {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard data.count <= BarlogCsv.maxBytes else { throw StoreError(message: "CSV exceeds the 20 MB limit.") }
        guard let text = String(data: data, encoding: .utf8) else { throw StoreError(message: "The CSV is not UTF-8 text.") }
        return try BarlogCsv.document(text)
    }

    private func refresh() {
        guard let document else { return }
        do {
            let options = BarlogCsv.Options(offsetMinutes: try BarlogCsv.parseOffset(offsetText.trimmingCharacters(in: .whitespaces)), weightPreference: column)
            preview = try BarlogCsv.plan(document, options, choices, app.data)
            baseline = BarlogCsv.baseline(app.data)
            error = nil
        } catch {
            preview = nil
            self.error = error.localizedDescription
        }
    }

    private func commit(_ p: BarlogCsv.Preview) {
        let baseline = baseline
        submit($busy, $error) {
            let r = try await app.run { d, clock in try d.importCsv(p, baseline: baseline, clock) }
            result = "Imported \(r.added) sets, created \(r.createdExercises) exercises, skipped \(r.skipped), left out \(r.rejected) invalid."
            Haptics.success()
            document = nil
            preview = nil
        }
    }
}

/// Blocks the screen while an import runs and shows the real stage and record count.
struct BusyOverlay: View {
    let stage: ImportStage
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(spacing: 14) {
                switch stage {
                case .reading:
                    ProgressView()
                    Text("Reading and checking the file…")
                case .writing(let done, let total):
                    ProgressView(value: Double(done), total: Double(max(total, 1)))
                    Text("Writing records: \(done) of \(total)").monospacedDigit()
                case .saving:
                    ProgressView()
                    Text("Saving…")
                }
                if stage != .saving {
                    Button("Cancel", role: .cancel, action: onCancel)
                }
            }
            .padding(24)
            .frame(maxWidth: 300)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
        }
        .accessibilityElement(children: .contain)
    }
}
