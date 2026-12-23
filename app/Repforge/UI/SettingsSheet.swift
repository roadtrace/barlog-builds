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

    func apply(_ backup: Backup, store: RepforgeStore, refresh: @escaping @MainActor () async -> Void) {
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

enum SettingsPage: Hashable { case account, profile, archives, shortcuts, display, streaks, reminders, rest, help, versions, data }

/// A row label with a colored icon. The title keeps the surrounding text style (so a dimmed row stays dimmed).
private func iconLabel(_ title: String, _ symbol: String, _ color: Color = Color(dark: 0x9E9EA5, light: 0x8A8A8E)) -> some View {
    Label {
        Text(title)
    } icon: {
        Image(systemName: symbol).foregroundStyle(color)
    }
}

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
    @AppStorage(Celebrations.recordKey) private var recordCelebrations = true
    @AppStorage(Sounds.enabledKey) private var sounds = true
    @AppStorage(NextTarget.enabledKey) private var nextTarget = true
    @AppStorage(NextTarget.stepLbKey) private var stepLb = NextTarget.defaultStepLb
    @AppStorage(NextTarget.stepKgKey) private var stepKg = NextTarget.defaultStepKg
    @AppStorage(NextTarget.setsKey) private var targetSets = NextTarget.defaultSets
    @AppStorage(NextTarget.repsKey) private var targetReps = NextTarget.defaultReps
    private let plateGyms = PlateGymStore.shared
    @State private var flow = ImportFlow()
    @State private var path: [SettingsPage] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    NavigationLink(value: SettingsPage.account) { iconLabel("Account", "person.crop.circle") }
                    NavigationLink {
                        PlatesSettingsPage()
                    } label: {
                        HStack {
                            iconLabel("Plates Keyboard", "circle.circle")
                            Spacer()
                            Text(plateGyms.defaultGym?.name ?? "Off").foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Picker(selection: Binding(get: { app.unit }, set: { unit in save { $0.unit = unit } })) {
                        Text("Imperial (lb/mi)").tag(WeightUnit.lb)
                        Text("Metric (kg/km)").tag(WeightUnit.kg)
                    } label: { iconLabel("Unit", "scalemass") }
                    .tint(Theme.secondary)
                    unavailable("Integrations", "heart.text.square")
                    NavigationLink(value: SettingsPage.shortcuts) { iconLabel("Shortcuts", "square.2.layers.3d") }
                    NavigationLink(value: SettingsPage.display) { iconLabel("Display", "iphone") }
                    NavigationLink(value: SettingsPage.streaks) { iconLabel("Streaks", "flame") }
                    Toggle(isOn: $recordCelebrations) { iconLabel("Record Celebrations", "trophy") }
                        .tint(Theme.green)
                    // Plays through earphones even in Silent mode; the phone speaker follows the switch.
                    Toggle(isOn: $sounds) { iconLabel("Sounds", "speaker.wave.2") }
                        .tint(Theme.green)
                }
                Section {
                    NavigationLink(value: SettingsPage.reminders) { iconLabel("Workout Reminders", "calendar") }
                    NavigationLink(value: SettingsPage.rest) {
                        HStack {
                            iconLabel("Default Interset Rest", "timer")
                            Spacer()
                            Text(Format.rest(app.preferences.restSeconds ?? 120)).foregroundStyle(.secondary)
                        }
                    }
                }
                nextTargetSection
                Section {
                    NavigationLink(value: SettingsPage.help) { iconLabel("Help & Feedback", "questionmark.circle") }
                    NavigationLink(value: SettingsPage.versions) { iconLabel("Version History", "info.circle") }
                }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(.white)
                            .frame(width: 32, height: 32).background(Theme.green, in: .circle)
                    }
                    .accessibilityLabel("Done")
                    .disabled(flow.isWorking || busy)
                }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                SettingsPageView(page: page, flow: flow, path: $path)
            }
        }
        .interactiveDismissDisabled(flow.isWorking || busy)
    }

    private var stepChoices: [Double] { app.unit == .lb ? [1, 2.5, 5, 10] : [0.5, 1, 2.5, 5] }

    /// Own feature (NextTarget.swift). Kept on this device only, like Sounds.
    private var nextTargetSection: some View {
        Section {
            Toggle(isOn: $nextTarget) { iconLabel("Next Target", "target") }
                .tint(Theme.green)
            if nextTarget {
                Picker(selection: $targetSets) {
                    ForEach(1...6, id: \.self) { Text("\($0)").tag($0) }
                } label: { iconLabel("Working Sets", "square.stack.3d.up") }
                .tint(Theme.secondary)
                Picker(selection: $targetReps) {
                    ForEach(NextTarget.repRanges, id: \.self) { Text($0).tag($0) }
                } label: { iconLabel("Reps", "number") }
                .tint(Theme.secondary)
                Picker(selection: app.unit == .lb ? $stepLb : $stepKg) {
                    ForEach(stepChoices, id: \.self) { step in
                        Text("\(Units.numberString(step)) \(app.unit.rawValue)").tag(step)
                    }
                } label: { iconLabel("Weight Step", "plusminus") }
                .tint(Theme.secondary)
            }
        } footer: {
            Text("Suggests your next set. When every working set reaches the top of the reps, the weight goes up one step. Lighter warm-up sets don’t count. A note in the workout, such as “3 x 5-8”, is used instead of these sets and reps.")
        }
    }

    private func unavailable(_ title: String, _ symbol: String) -> some View {
        HStack { iconLabel(title, symbol); Spacer(); Text("Unavailable") }.foregroundStyle(.secondary)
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
    @State private var restSeconds: Int?

    var body: some View {
        Group {
            switch page {
            case .reminders: ScrollView { reminders }
            case .rest: ScrollView { rest }
            default: List { content }
            }
        }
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
            .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
            .alert("Replace data on this device?", isPresented: confirmShown, presenting: pendingBackup) { backup in
                Button("Replace and import", role: .destructive) {
                    if let store = app.store { flow.apply(backup, store: store) { await app.reloadAfterImport() } }
                }
                Button("Cancel import", role: .cancel) { flow.state = .idle }
            } message: { backup in
                let d = backup.data
                Text("\(d.workouts.count) workouts · \(d.exercises.count) exercises · \(d.sets.count) sets · \(d.sessions.count) sessions\n\(d.customMuscles.count) custom muscles · \(d.bodyWeights.count) body weight entries\n\nExport your current data first. This replaces all current workouts, exercises, sets, sessions, muscle assignments, body weight entries and preferences, including any running timer.")
            }
            .tint(.primary)
            .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
            .alert(resultTitle, isPresented: resultShown) {
                Button("OK", role: .cancel) { flow.state = .idle }
            } message: { Text(resultMessage) }
            .tint(.primary)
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
        case .rest: "Rest Timer"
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
        case .reminders, .rest: EmptyView()
        case .help: help
        case .versions:
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(SettingsSheet.version).font(.headline)
                        Spacer()
                        Text("Current").foregroundStyle(.secondary)
                    }
                    Text("\(Brand.name) Native is a pre-1.0 rewrite of the \(Brand.name) web app. The release version is not a measure of completeness.")
                }
                .padding(.vertical, 6)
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
            } label: { iconLabel("Theme", "paintpalette", Theme.green) }
            .tint(Theme.secondary)
        }
        Section {
            Picker(selection: Binding(get: { app.preferences.notepadMode == true }, set: { value in save { $0.notepadMode = value } })) {
                Text("On").tag(true)
                Text("Off").tag(false)
            } label: { iconLabel("Notepad Mode", "lock.slash", Theme.green) }
            .tint(Theme.secondary)
        } footer: { Text("Keeps the screen awake for faster logging. Battery impact may vary.") }
    }

    @ViewBuilder private var streaks: some View {
        let goal = app.preferences.streakGoal ?? 3
        Section {
            Stepper("\(goal) workouts per week", value: Binding(get: { goal }, set: { value in save { $0.streakGoal = value } }), in: 1...7)
        } header: { Text("Workout Goal") } footer: {
            Text("Your target weekly workout frequency. The streak threshold adapts towards this goal as your streak grows.")
        }
        Section {
            Toggle("Daily Congratulations", isOn: Binding(get: { app.preferences.streakCongratulations ?? false }, set: { on in
                withPermission(on) { $0.streakCongratulations = on }
            }))
            .tint(Theme.green)
        } header: { Text("Notifications") } footer: {
            Text("Celebrate every new streak day.")
        }
    }

    // MARK: Workout Reminder (look of the original's day ruler; a tap list replaces the scroll ruler)

    private static let reminderDays = [14, 7, 5, 4, 3, 2, 1, 0]
    private static let phases: [(name: String, range: String, color: Color)] = [
        ("Building", "D0–1", Color(hex: 0x77C5F5)), ("Ready", "D2–3", Color(hex: 0x60D26D)), ("Holding", "D4–20", Color(hex: 0xF3CE49)),
        ("Size dips", "W3", Color(hex: 0xED974F)), ("Slides", "W4+", Color(hex: 0xE16861)),
    ]
    private static let offGray = Color(dark: 0x8E8E93, light: 0x8A8A8E)

    private static func phaseIndex(_ days: Int) -> Int? {
        switch days {
        case 1: 0
        case 2, 3: 1
        case 4...20: 2
        default: nil
        }
    }

    @ViewBuilder private var reminders: some View {
        let days = app.preferences.workoutReminderDays ?? 0
        let phase = Self.phaseIndex(days)
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(days == 0 ? "REMINDERS OFF" : "REMINDERS ON").font(.footnote.monospaced()).tracking(1.5).foregroundStyle(.secondary)
                Text("What time off does").font(.title2.bold())
                Text("Pick a day to see what happens to your muscles after that long without a workout. If you haven’t trained by then, \(Brand.name) nudges you, then again every day until your next set.")
                    .font(.body).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color.ink(0.15), lineWidth: 1))

            HStack {
                Text("IF YOU STAY AWAY")
                Spacer()
                Text(days == 0 ? "OFF" : "DAY \(days)")
            }
            .font(.footnote.monospaced()).tracking(1.5).foregroundStyle(.secondary)
            .padding(.horizontal, 4)

            HStack(alignment: .top, spacing: 6) {
                ForEach(Array(Self.phases.enumerated()), id: \.offset) { index, item in
                    VStack(spacing: 8) {
                        Capsule().fill(item.color).frame(height: 8)
                        Text(item.name).font(.footnote)
                        Text(item.range).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .opacity(days == 0 || phase == index ? 1 : 0.35)
                }
            }
            .accessibilityElement(children: .combine)

            HStack(alignment: .center, spacing: 28) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.reminderDays, id: \.self) { n in
                        let selected = n == days
                        let color = n == 0 ? Self.offGray : Self.phases[Self.phaseIndex(n) ?? 2].color
                        Button { setReminder(n) } label: {
                            HStack(spacing: 10) {
                                Capsule().fill(color.opacity(selected ? 1 : 0.55)).frame(width: selected ? 44 : 28, height: 3)
                                Text(n == 0 ? "Off" : "\(n)d").font(selected ? .headline : .subheadline)
                                    .foregroundStyle(selected ? color : Color.secondary)
                            }
                            .frame(height: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .accessibilityLabel(n == 0 ? "Off" : "\(n) days")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Workout nudges are").font(.title3).foregroundStyle(.secondary)
                    Text(days == 0 ? "Off" : "\(days) \(days == 1 ? "day" : "days")")
                        .font(.system(size: 52, weight: .bold)).minimumScaleFactor(0.6).lineLimit(1)
                        .foregroundStyle(days == 0 ? Self.offGray : (Self.phases[phase ?? 2].color))
                    Text(days == 0 ? "Tap a day\nto turn them on" : "Without a workout\nbefore the first nudge")
                        .font(.title3).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Circle().fill(days == 0 ? Self.offGray : Theme.green).frame(width: 8, height: 8)
                        Text(days == 0 ? "NO NUDGES SCHEDULED" : "DAILY NUDGES FROM DAY \(days)")
                            .font(.footnote.monospaced()).tracking(1)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.ink(0.2), lineWidth: 1))
                }
                Spacer(minLength: 0)
            }
            if let error { ErrorText(text: error) }
        }
        .padding(16)
    }

    private func setReminder(_ n: Int) {
        withPermission(n > 0) { $0.workoutReminderDays = n }
    }

    // MARK: Default Interset Rest (ring shows the time; a slider and -1s/+1s set it)

    @ViewBuilder private var rest: some View {
        let loaded = restSeconds ?? (app.preferences.restSeconds ?? 120)
        let tier = Self.restTier(loaded)
        VStack(spacing: 22) {
            ZStack {
                Circle().stroke(Color.ink(0.1), lineWidth: 26)
                Circle().trim(from: 0, to: min(Double(loaded), 600) / 600)
                    .stroke(Theme.green, style: StrokeStyle(lineWidth: 26, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 6) {
                    Text(loaded == 0 ? "Off" : Self.clock(loaded)).font(.system(size: 64, weight: .light)).monospacedDigit()
                        .minimumScaleFactor(0.6).lineLimit(1)
                    HStack(spacing: 8) {
                        Circle().fill(loaded == 0 ? Self.offGray : Theme.green).frame(width: 9, height: 9)
                        Text(loaded == 0 ? "Rest timer off" : tier.label).font(.title3).foregroundStyle(.secondary)
                    }
                }
                .padding(40)
            }
            .frame(width: 290, height: 290)
            .padding(.top, 10)

            Slider(value: Binding(get: { Double(min(loaded, 600)) }, set: { restSeconds = Int($0.rounded()) }), in: 0...600, step: 1)
                .tint(Theme.green)
                .accessibilityLabel("Rest between sets")

            HStack {
                restPill("−1s") { restSeconds = max(0, loaded - 1) }.disabled(loaded == 0)
                Spacer()
                Text("Drag the slider").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                restPill("+1s") { restSeconds = min(3600, loaded + 1) }.disabled(loaded >= 3600)
            }

            HStack {
                Button { restSeconds = 0; saveRest(0) } label: {
                    Text("Turn Off").font(.title3).foregroundStyle(Color.inkText)
                        .frame(width: 86, height: 86)
                        .background(Color.ink(0.1), in: .circle)
                        .overlay(Circle().strokeBorder(Color.ink(0.12), lineWidth: 3))
                }
                .disabled(busy)
                Spacer()
                Button { saveRest(loaded) } label: {
                    Text("Save").font(.title3.bold()).foregroundStyle(Theme.green)
                        .frame(width: 86, height: 86)
                        .background(Theme.green.opacity(0.2), in: .circle)
                        .overlay(Circle().strokeBorder(Theme.green.opacity(0.35), lineWidth: 3))
                }
                .disabled(busy)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)

            if loaded > 0 {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(tier.title).font(.footnote.monospaced()).tracking(1.5).foregroundStyle(Theme.green)
                        Spacer()
                        Text(tier.range).font(.footnote.monospaced()).foregroundStyle(.secondary)
                    }
                    Text(tier.text).font(.body)
                    if let good = tier.good {
                        Divider()
                        HStack(spacing: 10) {
                            Text("GOOD FOR").font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(good)
                        }
                    }
                }
                .padding(16)
                .background(Theme.green.opacity(0.12), in: .rect(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.green.opacity(0.4), lineWidth: 1))
            }
            if let error { ErrorText(text: error) }
        }
        .padding(16)
        .onAppear { if restSeconds == nil { restSeconds = app.preferences.restSeconds ?? 120 } }
    }

    private func restPill(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(Color.inkText)
                .frame(width: 68, height: 36)
                .background(Color.ink(0.1), in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private static func clock(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }

    private static func restTier(_ seconds: Int) -> (label: String, title: String, range: String, text: String, good: String?) {
        if seconds < 120 {
            return ("Time efficient", "MORE SETS PER SESSION", "0:01–1:59",
                    "60 to 120 seconds is enough to maximize strength gains for newer lifters. Muscle growth differs little between rest lengths.",
                    "Isolation and machine work")
        } else if seconds < 300 {
            return ("Build Muscle", "BUILD MUSCLE", "2:00–4:59", "Get toned/bigger.", nil)
        } else {
            return ("Increase Strength", "INCREASE STRENGTH", "5:00+", "Maximize muscular power.", nil)
        }
    }

    private func saveRest(_ total: Int) {
        guard total == 0 || (1...3600).contains(total) else { error = "Choose a duration from 1 second to 60 minutes."; return }
        submit($busy, $error) {
            try await app.run { d, clock in try d.savePreferences(rest: total, clock) { $0.restSeconds = total } }
            path.removeLast()
        }
    }

    @ViewBuilder private var help: some View {
        Section {
            unavailableRow("Feature Requests", "tray.and.arrow.down", Theme.green)
        } footer: { Text("Vote for app improvements that matter to you.") }
        Section {
            unavailableRow("Report Issues", "ant", Theme.red)
            unavailableRow("Contact", "envelope", Theme.blue)
        }
        Section {
            unavailableRow("Drop a 5 Star Rating", "star", Theme.yellow)
            unavailableRow("Share app with Friends", "square.and.arrow.up")
        } footer: { Text("Show your Support") }
        Section("Tips") {
            Text("Swipe right on an exercise to log a set. Swipe right on a set to repeat it; swipe left to delete it. Undo appears for five seconds.")
            Text("The Weight chip fills in your latest body weight. The date chip backfills a set at another time.")
            Text("Start a session from the bar above the tabs. Sets you log while it runs are linked to it. After 10 minutes without a set, \(Brand.name) asks whether you are done; Finish Workout ends at your last set.")
            Text("Everything stays on this iPhone. Export JSON regularly and keep the file in Files or iCloud Drive.")
        }
    }

    private func unavailableRow(_ title: String, _ symbol: String, _ color: Color = Color(dark: 0x9E9EA5, light: 0x8A8A8E)) -> some View {
        HStack { iconLabel(title, symbol, color); Spacer(); Text("Unavailable").foregroundStyle(.secondary) }
            .opacity(0.6)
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
    @State private var document: RepforgeCsv.Document?
    @State private var offsetText = Self.deviceOffset
    @State private var column: WeightUnit = .lb
    @State private var choices = RepforgeCsv.Choices()
    @State private var preview: RepforgeCsv.Preview?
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

    @ViewBuilder private func previewSections(_ p: RepforgeCsv.Preview) -> some View {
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
                choices = RepforgeCsv.Choices()
                refresh()
            } catch { self.error = error.localizedDescription; document = nil; preview = nil }
            busy = false
        }
    }

    @concurrent private static func load(_ url: URL) async throws -> RepforgeCsv.Document {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard data.count <= RepforgeCsv.maxBytes else { throw StoreError(message: "CSV exceeds the 20 MB limit.") }
        guard let text = String(data: data, encoding: .utf8) else { throw StoreError(message: "The CSV is not UTF-8 text.") }
        return try RepforgeCsv.document(text)
    }

    private func refresh() {
        guard let document else { return }
        do {
            let options = RepforgeCsv.Options(offsetMinutes: try RepforgeCsv.parseOffset(offsetText.trimmingCharacters(in: .whitespaces)), weightPreference: column)
            preview = try RepforgeCsv.plan(document, options, choices, app.data)
            baseline = RepforgeCsv.baseline(app.data)
            error = nil
        } catch {
            preview = nil
            self.error = error.localizedDescription
        }
    }

    private func commit(_ p: RepforgeCsv.Preview) {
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
