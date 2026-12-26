import SwiftUI

// Automatic backup into a folder the user picked once. Own feature, not in the original app.
// The files are normal JSON backups: Settings > Account > Import JSON restores them.

/// The files in the backup folder. Everything that writes or deletes is here.
struct BackupFolder: Sendable {
    static let keep = 10

    /// What the next save has to know about the earlier ones.
    struct Memory: Codable, Equatable, Sendable {
        /// The last file written, and whether it had far fewer sets than an earlier one.
        var file: String?
        var small = false
        /// The most sets ever backed up here.
        var most = 0
    }

    var url: URL
    var name = Brand.name

    /// Own files, oldest first. All others in the folder, such as manual exports, are never touched.
    func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false)).filter(isOwn).sorted()
    }

    private func isOwn(_ file: String) -> Bool {
        let start = name + "-auto-"
        return file.hasPrefix(start) && file.dropFirst(start.count).wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}(-[0-9]{6})?\.json/) != nil
    }

    /// One file per day; a later save on that day replaces it. Then only the newest `keep` files stay.
    /// With less than half the sets of an earlier backup, something may be wrong (a new install, a wrong import):
    /// the copy then gets its own file and nothing is replaced or deleted.
    func save(_ bytes: Data, sets: Int, memory: Memory, _ clock: Clock) throws -> Memory {
        let small = sets < memory.most / 2 + memory.most % 2
        let day = "\(name)-auto-\(clock.today)"
        var file = day + ".json"
        if small {
            if memory.small, let last = memory.file, last.hasPrefix(day) { file = last } else { file = "\(day)-\(Self.time(clock)).json" }
        }
        let target = url.appending(path: file)
        try coordinate(target, .forReplacing) { try bytes.write(to: $0, options: .atomic) }
        guard try Data(contentsOf: target) == bytes else { throw StoreError(message: "The backup file could not be read back.") }
        if !small {
            // An old file that cannot be deleted is no reason to report a failed backup.
            for old in (try? files().dropLast(Self.keep)) ?? [] {
                try? coordinate(url.appending(path: old), .forDeleting) { try FileManager.default.removeItem(at: $0) }
            }
        }
        return Memory(file: file, small: small, most: max(memory.most, sets))
    }

    /// For a folder that already has backups, such as after a new install: the sets in the largest one.
    /// When that cannot be read, the largest number possible, so that nothing is deleted.
    func mostSets() -> Int {
        guard let files = try? self.files() else { return .max }
        func size(_ file: String) -> Int { (try? url.appending(path: file).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max }
        guard let largest = files.max(by: { size($0) < size($1) }) else { return 0 }
        guard let bytes = try? Data(contentsOf: url.appending(path: largest)), let backup = try? BackupValidator.parse(bytes) else { return .max }
        return backup.data.sets.count
    }

    private static func time(_ clock: Clock) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = clock.zone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: Date(timeIntervalSince1970: Double(clock.now) / 1000))
        return String(format: "%02d%02d%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// iCloud Drive may be reading or writing the same file.
    private func coordinate(_ url: URL, _ options: NSFileCoordinator.WritingOptions, _ write: (URL) throws -> Void) throws {
        var refused: NSError?
        var result: Result<Void, any Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &refused) { url in result = Result { try write(url) } }
        if let refused { throw refused }
        try result?.get()
    }
}

/// Keeps access to the folder. iOS gives it back through a bookmark.
enum BackupAccess {
    struct Chosen: Sendable { var bookmark: Data; var name: String; var most: Int }

    @concurrent static func choose(_ url: URL) async throws -> Chosen {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Preview only: how long each step takes.
        let clock = ContinuousClock(), t0 = clock.now
        let mark = try bookmark(url), t1 = clock.now
        let most = BackupFolder(url: url).mostSets(), t2 = clock.now
        _ = try bookmark(url)
        let t3 = clock.now
        return Chosen(bookmark: mark, name: "access \(Self.ms(t0, t1)) read \(Self.ms(t1, t2)) again \(Self.ms(t2, t3))", most: most)
    }

    /// Returns what to remember, and a new bookmark when iOS says that the old one is out of date.
    @concurrent static func save(_ data: BackupData, appVersion: String, bookmark old: Data, memory: BackupFolder.Memory,
                                 _ clock: Clock) async throws -> (BackupFolder.Memory, Data?) {
        let lost = StoreError(message: "The backup folder was not found. Choose it again.")
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: old, bookmarkDataIsStale: &stale) else { throw lost }
        // false does not always mean "no access", so the write itself decides.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // A deleted folder is still found, in Recently Deleted.
        guard !url.pathComponents.contains(".Trash"), (try? url.checkResourceIsReachable()) == true else { throw lost }
        let (bytes, _) = try ExportFile.backup(data, appVersion: appVersion)
        let after = try BackupFolder(url: url).save(bytes, sets: data.sets.count, memory: memory, clock)
        guard stale else { return (after, nil) }
        return (after, try? bookmark(url))
    }

    @concurrent static func probe(_ mode: String) async {
        let url = FileManager.default.temporaryDirectory, clock = ContinuousClock(), t0 = clock.now
        NSLog("PROBE start %@", mode)
        let data = try? url.bookmarkData(options: mode == "minimal" ? .minimalBookmark : [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let t1 = clock.now
        var stale = false
        let back = data.flatMap { try? URL(resolvingBookmarkData: $0, bookmarkDataIsStale: &stale) }
        NSLog("PROBE done %@ create %@ resolve %@ bytes %d ok %d", mode, ms(t0, t1), ms(t1, clock.now), data?.count ?? 0, back == nil ? 0 : 1)
    }

    static func ms(_ a: ContinuousClock.Instant, _ b: ContinuousClock.Instant) -> String { "\(Int(a.duration(to: b) / .milliseconds(1)))" }

    private static func bookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}

/// Decides when to back up and remembers how it went. Settings are kept on this device only.
@Observable
@MainActor
final class AutoBackup {
    struct State: Codable, Equatable, Sendable {
        var id = UUID()
        var bookmark: Data
        var folder: String
        var memory: BackupFolder.Memory
        /// Something changed since the last good backup.
        var changed = true
        var savedAt: Date?
        var problem: String?
    }

    static let key = "backup.auto"
    static let shared = AutoBackup(defaults: DemoData.isOn ? demoDefaults() : .standard)

    /// nil = off.
    private(set) var state: State? {
        didSet { defaults.set(state.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key) }
    }
    private(set) var working = false
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        state = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
    }

    /// Demo data never touches the real setting.
    private static func demoDefaults() -> UserDefaults {
        let name = "demo.backup"
        UserDefaults().removePersistentDomain(forName: name)
        return UserDefaults(suiteName: name) ?? UserDefaults()
    }

    var summary: String { state == nil ? "Off" : state?.problem == nil ? "On" : "Problem" }

    func use(_ folder: URL) async throws {
        let from = ContinuousClock.now
        var chosen = try await BackupAccess.choose(folder)
        chosen.name += " all \(BackupAccess.ms(from, .now))"
        state = State(bookmark: chosen.bookmark, folder: chosen.name, memory: .init(most: chosen.most))
    }

    /// The files stay in the folder.
    func turnOff() { state = nil }

    /// Called after every write.
    func dataChanged() {
        if state?.changed == false { state?.changed = true }
    }

    func run(_ data: BackupData, appVersion: String, clock: Clock = .current(), force: Bool = false) async {
        guard let start = state, !working, start.changed || force else { return }
        guard !data.sets.isEmpty else {
            // An empty app must not push out good backups.
            if force { state?.problem = "There are no sets to back up yet." }
            return
        }
        working = true
        defer { working = false }
        state?.changed = false   // before the save: a change during it counts for the next one
        let from = ContinuousClock.now
        do {
            let (memory, bookmark) = try await BackupAccess.save(data, appVersion: appVersion, bookmark: start.bookmark, memory: start.memory, clock)
            guard state?.id == start.id else { return }   // another folder was chosen meanwhile
            state?.memory = memory
            if let bookmark { state?.bookmark = bookmark }
            state?.savedAt = Date()
            state?.folder += " save \(BackupAccess.ms(from, .now))"
            state?.problem = nil
        } catch {
            guard state?.id == start.id else { return }
            state?.changed = true
            state?.problem = error.localizedDescription
        }
    }

    /// The app goes to the background. iOS gives a short time to finish.
    func leave(_ app: AppModel) {
        guard state?.changed == true else { return }
        let time = BackgroundTime()
        Task {
            await run(app.data, appVersion: app.appVersion)
            time.end()
        }
    }

    /// The app was opened: do what was not finished last time, and say so when it still fails.
    func open(_ app: AppModel) async {
        // Preview only: time the call that asks for lasting access, then quit.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-AccessProbe") { await BackupAccess.probe(args[i + 1]); exit(0) }
        guard !working else { return }
        await run(app.data, appVersion: app.appVersion)
        if state?.problem != nil { app.show("Automatic backup is not working. See Settings → Account.", seconds: 5) }
    }

    @MainActor
    private final class BackgroundTime {
        private var id = UIBackgroundTaskIdentifier.invalid

        init() { id = UIApplication.shared.beginBackgroundTask(withName: "Backup") { [weak self] in self?.end() } }

        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }
}
