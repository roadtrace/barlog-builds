import SwiftUI
import SwiftData
import UIKit

@main
struct RepforgeApp: App {
    @State private var app: AppModel
    @State private var splash = true

    /// How long the gold logo stays before it fades (assumption, see LaunchSplash).
    static let splashSeconds = 1.0

    init() {
        CaretAtEnd.install()
        // Reads the exercise library behind the splash, so the first screen that needs it does not wait.
        Task.detached(priority: .userInitiated) { Catalog.warmUp() }
        // Original: the system Back arrow is white (black in light mode); the rest of the app keeps the green tint.
        UINavigationBar.appearance().tintColor = .label
        let model = AppModel()
        _app = State(initialValue: model)
        // A Live Activity button can launch the app in the background with no window, so the
        // button handler is installed here rather than when the first screen appears.
        LiveActivityController.shared.install(model)
        WatchLink.shared.install(model)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch app.phase {
                case .loading:
                    ProgressView("Opening your data…")
                case .failed(let message):
                    ContentUnavailableView {
                        Label("Couldn’t open your data", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message + "\nNo data has been reset.")
                    } actions: {
                        Button("Try again") { Task { await app.start(retry: true) } }
                    }
                case .ready:
                    RootView()
                }
            }
            .environment(app)
            .preferredColorScheme(app.colorScheme)
            .tint(Theme.green)
            .overlay { if splash { LaunchSplash().transition(.opacity) } }
            .task { await app.start() }
            .task {
                // The PWA's gold logo at the original's size, black, 160 ms fade-out. It stays at least
                // splashSeconds and until the data has opened.
                try? await Task.sleep(for: .seconds(Self.splashSeconds))
                await app.start()
                withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeOut(duration: 0.16)) { splash = false }
            }
        }
    }
}

/// App-wide state. `data` holds every record, like `useLibrary()` in the web app; screens compute
/// what they show from it. All writes go through `run`, which uses the store actor off the main thread.
@Observable
@MainActor
final class AppModel {
    enum Phase { case loading, ready, failed(String) }

    struct Notice: Equatable {
        var text: String
        var undo: Bool = false
    }

    private(set) var phase: Phase = .loading
    private(set) var store: RepforgeStore?
    private(set) var data: BackupData = .empty
    private var generation = -1
    /// A short message at the bottom of the screen ("Set saved"), hidden after 2 s.
    private(set) var notice: Notice?
    /// Set by the Live Activity's Finish (X) button: the app opens on the Finish Workout popup.
    var finishRequestId: String?
    /// Set when the rest timer Live Activity is tapped: the Sets tab opens this exercise's page.
    var openExercise: OpenExerciseRequest?
    private var noticeTask: Task<Void, Never>?
    /// In-app banners after a saved set (see Celebrations.swift) and the one-per-launch start-session prompt.
    private(set) var recordBanner: RecordBanner?
    private(set) var streakBanner: StreakBanner?
    var startPrompt = false
    private var startPromptOffered = false
    private var recordTask: Task<Void, Never>?
    private var streakTask: Task<Void, Never>?
    private var pendingUndo: Undo?

    var preferences: SettingsRecord { data.preferences }
    var unit: WeightUnit { data.preferences.unit }
    var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0" }

    var colorScheme: ColorScheme? {
        // Screenshot tests check the light colors with this launch argument.
        if ProcessInfo.processInfo.arguments.contains("-RepforgeLight") { return .light }
        return switch data.preferences.appearance {
        case "light": .light
        case "system": nil
        default: .dark
        }
    }

    private var starting: Task<Void, Never>?

    /// Safe to call from several places at once (the window and a Live Activity button): they share one load.
    func start(retry: Bool = false) async {
        if case .ready = phase { return }
        if case .failed = phase, !retry { return }
        if let starting { await starting.value; return }
        let task = Task { await load() }
        starting = task
        await task.value
        starting = nil
    }

    private func load() async {
        phase = .loading
        do {
            let container = try StoreSchema.makeContainer(inMemory: DemoData.isOn)
            let store = await RepforgeStore.make(container: container)
            if DemoData.isOn { try await store.replaceAll(with: try DemoData.backup()) { _ in } }
            let loaded = try await store.load()
            self.store = store
            data = loaded
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Runs one write. Throws the store's message; on error the shown data does not change.
    @discardableResult
    func run<R: Sendable>(_ change: @escaping @Sendable (inout BackupData, Clock) throws -> R) async throws -> R {
        guard let store else { throw StoreError(message: "Storage is not ready yet.") }
        let clock = Clock.current()
        let (result, next, generation) = try await store.perform { try change(&$0, clock) }
        accept(next, generation)
        return result
    }

    /// Like `run`, but offers Undo in the notice (removeWithUndo() in undoRemoval.ts).
    func remove(_ message: String, _ change: @escaping @Sendable (inout BackupData, Clock) throws -> Void) async throws {
        let before = data
        try await run(change)
        Sounds.play(.delete)
        pendingUndo = Undo(before: before, after: data)
        show(message, undo: true, seconds: 5)
    }

    func undo() async {
        guard let pending = pendingUndo else { return }
        pendingUndo = nil
        dismissNotice()
        do { try await run { data, _ in try pending.revert(&data) }; Sounds.play(.undo) }
        catch { show(error.localizedDescription) }
    }

    func reloadAfterImport() async {
        guard let store else { return }
        if let loaded = try? await store.load() { accept(loaded, await store.generation) }
    }

    private func accept(_ next: BackupData, _ generation: Int) {
        guard generation >= self.generation else { return }
        self.generation = generation
        let wasRunning = data.runningSession?.id
        data = next
        // Session sounds in one place, whichever button started or ended it. The first load
        // (still loading) and a discarded session (record gone) play nothing.
        if case .ready = phase {
            let nowRunning = next.runningSession?.id
            if wasRunning == nil, nowRunning != nil { Sounds.play(.sessionStart) }
            else if let id = wasRunning, nowRunning == nil, next.sessions.contains(where: { $0.id == id }) {
                Sounds.play(.sessionFinish)
            }
        }
        WatchLink.shared.refresh()
        AutoBackup.shared.dataChanged()
    }

    func show(_ text: String, undo: Bool = false, seconds: Double = 2) {
        noticeTask?.cancel()
        notice = Notice(text: text, undo: undo)
        if !undo { pendingUndo = nil }
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.notice = nil
            self?.pendingUndo = nil
        }
    }

    func dismissNotice() {
        noticeTask?.cancel()
        notice = nil
    }

    /// Called after a NEW set was saved from the entry popup: record banner, streak banner and,
    /// when no session ran, the start-session prompt (at most once per app launch).
    func celebrate(newSet: SetRecord, noSessionRunning: Bool) {
        Haptics.success()
        let record = Celebrations.recordsEnabled ? Celebrations.record(for: newSet, in: data, unit: unit) : nil
        Sounds.play(record == nil ? .saved : .record)
        if let banner = record {
            recordTask?.cancel()
            recordBanner = banner
            recordTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.recordBanner = nil
            }
        }
        if let days = Celebrations.streakDays(in: data, now: Dates.now()) {
            Sounds.play(.streak, after: record == nil ? 0.35 : 0.8)
            streakTask?.cancel()
            streakBanner = StreakBanner(days: days)
            streakTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.streakBanner = nil
            }
        }
        if noSessionRunning, !startPromptOffered {
            startPromptOffered = true
            Task { [weak self] in
                // Let the entry popup finish closing first, so the alert is not dropped.
                try? await Task.sleep(for: .seconds(0.8))
                guard let self, self.data.runningSession == nil else { return }
                self.startPrompt = true
            }
        }
    }

    func dismissRecordBanner() { recordTask?.cancel(); recordBanner = nil }
    func dismissStreakBanner() { streakTask?.cancel(); streakBanner = nil }

    func notAvailableYet(_ feature: String) {
        show("\(feature) is not available yet.")
    }
}

/// The changed rows of one removal. Undo restores them only if nobody changed them since
/// (reversibleRemoval() in undoRemoval.ts).
struct Undo: Sendable {
    let before: BackupData
    let after: BackupData

    func revert(_ data: inout BackupData) throws {
        func restore<R: Equatable>(_ current: inout [R], _ old: [R], _ new: [R], _ id: (R) -> String) throws {
            let oldById = Dictionary(old.map { (id($0), $0) }, uniquingKeysWith: { a, _ in a })
            let newById = Dictionary(new.map { (id($0), $0) }, uniquingKeysWith: { a, _ in a })
            let changed = Set(oldById.keys).union(newById.keys).filter { oldById[$0] != newById[$0] }
            let currentById = Dictionary(current.map { (id($0), $0) }, uniquingKeysWith: { a, _ in a })
            for key in changed where currentById[key] != newById[key] {
                throw StoreError(message: "Cannot undo because affected data changed. Your newer changes have been kept.")
            }
            current.removeAll { changed.contains(id($0)) }
            current += changed.compactMap { oldById[$0] }
        }
        try restore(&data.workouts, before.workouts, after.workouts, \.id)
        try restore(&data.exercises, before.exercises, after.exercises, \.id)
        try restore(&data.workoutExercises, before.workoutExercises, after.workoutExercises, \.id)
        try restore(&data.sets, before.sets, after.sets, \.id)
        try restore(&data.sessions, before.sessions, after.sessions, \.id)
        try restore(&data.importRecords, before.importRecords, after.importRecords, \.id)
        try restore(&data.customMuscles, before.customMuscles, after.customMuscles, \.id)
        try restore(&data.bodyWeights, before.bodyWeights, after.bodyWeights, \.id)
    }
}

/// Start screen: the PWA's gold mark (no icon background) on black, at the original app's size.
/// The original's mark is 74 pt wide, centred on the whole screen; the mark fills 85% of this image.
struct LaunchSplash: View {
    var body: some View {
        ZStack {
            Color.black
            Image("LaunchLogo").resizable().scaledToFit().frame(width: 87, height: 87)
                .accessibilityLabel("Opening \(Brand.name)")
        }
        .ignoresSafeArea()
    }
}

/// One request to open an exercise page (from the rest timer Live Activity).
struct OpenExerciseRequest: Equatable {
    let id = UUID()
    let exerciseId: String
    let workoutId: String?
}

extension AppModel {
    /// Opens the exercise of the most recently logged set, in the workout it was logged from.
    func openLatestExercise() {
        guard let last = data.sets.max(by: { $0.performedAtMs < $1.performedAtMs }) else { return }
        let workout = last.workoutId.flatMap { id in data.workouts.contains { $0.id == id } ? id : nil }
        openExercise = OpenExerciseRequest(exerciseId: last.exerciseId, workoutId: workout)
    }
}
