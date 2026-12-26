import Foundation
import Observation

// Connects the app to the watch app. Own feature, not in the original app. The public app has no connection, so
// `isAvailable` is false and its Settings row is hidden. The rules for the messages are in WatchSync.swift.

enum WatchStatus: Equatable, Sendable {
    case none, away(String), connected(String)

    /// The watch's name; nil when no watch was chosen.
    var name: String? {
        switch self {
        case .none: nil
        case .away(let name), .connected(let name): name
        }
    }

    var text: String {
        switch self {
        case .none: "Not set up"
        case .away: "Not connected"
        case .connected: "Connected"
        }
    }
}

/// The part that talks Bluetooth. It only carries messages; it knows nothing about workouts.
@MainActor
protocol WatchConnection: AnyObject {
    /// `status` is called on every change, `message` for each message from the watch.
    func start(status: @escaping @MainActor (WatchStatus) -> Void, message: @escaping @MainActor ([String: Any]) -> Void)
    /// Lets the user pick a watch.
    func choose()
    func forget()
    /// true when this link was the answer to `choose()`.
    func opened(_ url: URL) -> Bool
    func send(_ message: [String: Any], done: @escaping @MainActor (Bool) -> Void)
}

/// Answers the watch and keeps its workout up to date. One thing at a time, incoming sets first.
@Observable
@MainActor
final class WatchLink {
    /// Where the data comes from; the tests use their own.
    struct Source {
        var ready: @MainActor () async -> Bool
        var data: @MainActor () -> BackupData
        var save: @MainActor (WatchMessage.SavedSet) async throws -> Void
    }

    static let shared = WatchLink(connection: makeConnection())
    static let workoutKey = "watch.workout"

    private static func makeConnection() -> (any WatchConnection)? {
        DemoWatch.isOn ? DemoWatch() : nil
    }

    private(set) var status = WatchStatus.none
    /// When the watch last sent sets that are saved now.
    private(set) var receivedAt: Date?
    /// Why a set of the last message was not saved. The watch keeps such a set.
    private(set) var refused: String?
    /// The last message did not reach the watch.
    private(set) var unreachable = false
    private var workoutId: String?

    @ObservationIgnored private let connection: (any WatchConnection)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let timeout: Duration
    @ObservationIgnored private let clock: @MainActor () -> Clock
    @ObservationIgnored private var source: Source?
    @ObservationIgnored private var incoming: [[String: Any]] = []
    @ObservationIgnored private var stale = false
    /// What the watch shows now, so the same workout is not sent twice.
    @ObservationIgnored private var sent: WatchMessage.Workout?
    /// Runs while there is something to do; the tests wait for it.
    @ObservationIgnored private(set) var worker: Task<Void, Never>?

    init(connection: (any WatchConnection)?, defaults: UserDefaults = .standard, timeout: Duration = .seconds(30),
         clock: @escaping @MainActor () -> Clock = { Clock.current() }) {
        self.connection = connection
        self.defaults = defaults
        self.timeout = timeout
        self.clock = clock
        workoutId = defaults.string(forKey: Self.workoutKey)
    }

    var isAvailable: Bool { connection != nil }

    /// Called at launch, not when a screen appears: the watch can wake the app in the background.
    func install(_ app: AppModel) {
        start(Source(
            ready: { [weak app] in
                await app?.start()
                if case .ready? = app?.phase { return true }
                return false
            },
            data: { [weak app] in app?.data ?? .empty },
            save: { [weak app] set in
                guard let app else { throw StoreError(message: "Storage is not ready yet.") }
                try await app.run { d, clock in _ = try d.saveWatchSet(set, clock) }
            }))
    }

    func start(_ source: Source) {
        self.source = source
        connection?.start(
            status: { [weak self] in self?.changed($0) },
            message: { [weak self] in self?.received($0) })
    }

    func choose() { connection?.choose() }
    func forget() { connection?.forget() }
    func opened(_ url: URL) -> Bool { connection?.opened(url) ?? false }

    // MARK: Workout on the watch

    /// The chosen workout, else the one of the newest set, else the first.
    func shownWorkout(in data: BackupData) -> String? {
        let active = data.activeWorkouts
        func usable(_ id: String?) -> String? { active.first { $0.id == id }?.id }
        return usable(workoutId) ?? usable(data.sets.max { $0.performedAtMs < $1.performedAtMs }?.workoutId) ?? active.first?.id
    }

    /// The workout that was picked in Settings or opened in the app.
    func show(_ id: String) {
        guard isAvailable, id != workoutId else { return }
        workoutId = id
        defaults.set(id, forKey: Self.workoutKey)
        refresh()
    }

    /// The data, the date or a target setting may have changed. Sends only when the watch would show something else.
    func refresh() {
        guard case .connected = status else { return }
        stale = true
        work()
    }

    // MARK: Messages

    private func changed(_ new: WatchStatus) {
        guard new != status else { return }
        status = new
        sent = nil
        unreachable = false
        refresh()
    }

    private func received(_ message: [String: Any]) {
        incoming.append(message)
        work()
    }

    private func work() {
        guard worker == nil else { return }
        worker = Task {
            while true {
                if !incoming.isEmpty {
                    await handle(incoming.removeFirst())
                } else if stale {
                    await sendWorkout()
                } else {
                    break
                }
            }
            worker = nil
        }
    }

    private func handle(_ message: [String: Any]) async {
        // Without an answer the watch keeps its sets and sends them again.
        guard let source, await source.ready() else { return }
        let inbox = WatchInbox(receipts: WatchReceipts(defaults: defaults), save: source.save)
        if let reply = await inbox.reply(to: message) {
            if !reply.ids.isEmpty { receivedAt = Date() }
            refused = reply.bad.first?.why
            // "Saved" goes before the new workout. The other way round, the watch would count these sets twice.
            guard let answer = try? WatchMessage.dictionary(reply), await deliver(answer) else {
                stale = false
                return
            }
        } else if (message["v"] as? NSNumber)?.intValue != WatchMessage.version || message["t"] as? String != "hello" {
            return
        }
        sent = nil
        await sendWorkout()
    }

    private func sendWorkout() async {
        stale = false
        guard let source, await source.ready() else { return }
        let data = source.data()
        guard let id = shownWorkout(in: data), let workout = data.watchWorkout(id, clock()), workout != sent,
              let message = try? WatchMessage.dictionary(workout) else { return }
        sent = await deliver(message) ? workout : nil
    }

    /// Gives up after `timeout`: a send that is never answered must not hold back the next sets.
    private func deliver(_ message: [String: Any]) async -> Bool {
        guard let connection else { return false }
        let ok = await withCheckedContinuation { continuation in
            let answer = Answer(continuation)
            connection.send(message) { answer.finish($0) }
            answer.giveUp(after: timeout)
        }
        unreachable = !ok
        return ok
    }

    /// Takes the first answer only.
    @MainActor
    private final class Answer {
        private var continuation: CheckedContinuation<Bool, Never>?
        private var timer: Task<Void, Never>?

        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

        func finish(_ ok: Bool) {
            timer?.cancel()
            continuation?.resume(returning: ok)
            continuation = nil
        }

        func giveUp(after timeout: Duration) {
            guard continuation != nil else { return }
            timer = Task {
                try? await Task.sleep(for: timeout)
                if !Task.isCancelled { finish(false) }
            }
        }
    }
}

/// A pretend watch for screenshots and tests. Only with the launch arguments for demo data, never on saved data.
/// After it was chosen it asks for the workout and logs that workout's first set once.
@MainActor
final class DemoWatch: WatchConnection {
    static var isOn: Bool { DemoData.isOn && ProcessInfo.processInfo.arguments.contains("-RepforgeDemoWatch") }

    private var status: (@MainActor (WatchStatus) -> Void)?
    private var message: (@MainActor ([String: Any]) -> Void)?
    private var logged = false

    func start(status: @escaping @MainActor (WatchStatus) -> Void, message: @escaping @MainActor ([String: Any]) -> Void) {
        self.status = status
        self.message = message
    }

    func choose() {
        status?(.connected("Demo Watch"))
        message?(["v": 1, "t": "hello"])
    }

    func forget() { status?(.none) }
    func opened(_ url: URL) -> Bool { false }

    func send(_ message: [String: Any], done: @escaping @MainActor (Bool) -> Void) {
        done(true)
        guard !logged, let workout = WatchMessage.decode(WatchMessage.Workout.self, message),
              let exercise = workout.exercises.first else { return }
        logged = true
        let lift = exercise.targets.first ?? exercise.last
        let set = WatchMessage.SavedSet(id: IDs.make(), workout: workout.id, exercise: exercise.id, w: lift.w, unit: workout.unit,
                                        r: lift.r, at: Dates.now() / 1000)
        if let row = try? WatchMessage.dictionary(set) { self.message?(["v": 1, "t": "sets", "sets": [row]]) }
    }
}
