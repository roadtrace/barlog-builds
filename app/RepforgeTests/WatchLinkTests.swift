import Testing
import Foundation
@testable import Repforge

/// The link between app and watch, with a pretend watch. Made-up data; "now" is 2023-11-14 22:21:40 UTC, on the fixture's day.
@MainActor
struct WatchLinkTests {
    /// Keeps what it was sent. `answer`: delivered or not; nil = the watch never answers.
    @MainActor
    private final class FakeWatch: WatchConnection {
        var sent: [[String: Any]] = []
        var answer: Bool? = true
        var status: (@MainActor (WatchStatus) -> Void)?
        var message: (@MainActor ([String: Any]) -> Void)?

        var types: [String] { sent.compactMap { $0["t"] as? String } }

        func start(status: @escaping @MainActor (WatchStatus) -> Void, message: @escaping @MainActor ([String: Any]) -> Void) {
            self.status = status
            self.message = message
        }
        func choose() { status?(.connected("Watch")) }
        func forget() { status?(.none) }
        func opened(_ url: URL) -> Bool { url.host == "device-select-resp" }
        func send(_ message: [String: Any], done: @escaping @MainActor (Bool) -> Void) {
            sent.append(message)
            if let answer { done(answer) }
        }
    }

    /// The app's side: a real store with the fixture in it.
    @MainActor
    private final class Phone {
        let clock = Clock(now: 1_700_000_500_000, zone: TimeZone(secondsFromGMT: 0)!)
        let watch = FakeWatch()
        let defaults: UserDefaults
        let store: RepforgeStore
        let link: WatchLink
        var data: BackupData
        var ready = true

        init(timeout: Duration = .seconds(30)) async throws {
            defaults = try #require(UserDefaults(suiteName: "watch-link-\(UUID().uuidString)"))
            store = await RepforgeStore.make(container: try StoreSchema.makeContainer(inMemory: true))
            try await store.replaceAll(with: try Fixture.backup()) { _ in }
            data = try await store.exportData()
            let clock = self.clock
            link = WatchLink(connection: watch, defaults: defaults, timeout: timeout, clock: { clock })
            link.start(.init(
                ready: { [unowned self] in self.ready },
                data: { [unowned self] in self.data },
                save: { [unowned self] set in try await self.change { d in _ = try d.saveWatchSet(set, clock) } }))
        }

        /// Like AppModel.run: every write refreshes the watch.
        func change(_ edit: @escaping @Sendable (inout BackupData) throws -> Void) async throws {
            data = try await store.perform { d in try edit(&d) }.1
            link.refresh()
        }

        func receive(_ message: [String: Any]) { watch.message?(message) }

        func idle() async { while let worker = link.worker { await worker.value } }

        func sets(_ ids: [String], exercise: String = "e1", r: Int = 9) throws -> [String: Any] {
            let rows = try ids.map {
                try WatchMessage.dictionary(WatchMessage.SavedSet(id: $0, workout: "w1", exercise: exercise, w: "62.5", unit: .kg, r: r,
                                                                  at: 1_700_000_400))
            }
            return ["v": 1, "t": "sets", "sets": rows]
        }

        func lastWorkout() throws -> WatchMessage.Workout {
            let message = try #require(watch.sent.last)
            return try #require(WatchMessage.decode(WatchMessage.Workout.self, message))
        }
    }

    @Test func withoutAConnectionNothingHappens() {
        let link = WatchLink(connection: nil)
        link.show("w1")
        link.refresh()
        #expect(!link.isAvailable && link.worker == nil && link.status == .none)
        #expect(!link.opened(URL(string: "repforge://latest-exercise")!))
    }

    /// The public app must not show the Settings row.
    @Test func theAppItselfHasNoConnection() { #expect(!WatchLink.shared.isAvailable) }

    @Test func helloIsAnsweredWithTheWorkout() async throws {
        let phone = try await Phone()
        phone.receive(["v": 1, "t": "hello"])
        await phone.idle()
        #expect(phone.watch.types == ["workout"])
        #expect(try phone.lastWorkout() == phone.data.watchWorkout("w1", phone.clock))
        // The watch asks again when it is opened again: it always gets an answer.
        phone.receive(["v": 1, "t": "hello"])
        await phone.idle()
        #expect(phone.watch.types == ["workout", "workout"])
    }

    @Test func aSetIsSavedThenConfirmedThenTheWorkoutFollows() async throws {
        let phone = try await Phone()
        phone.watch.choose()
        await phone.idle()
        phone.receive(try phone.sets(["a1"]))
        await phone.idle()
        #expect(phone.watch.types == ["workout", "saved", "workout"])
        #expect(phone.watch.sent[1]["ids"] as? [String] == ["a1"])
        #expect(phone.data.set("a1")?.reps == 9)
        #expect(try phone.lastWorkout().exercises.first?.last.r == 9)
        #expect(phone.link.receivedAt != nil && phone.link.refused == nil && !phone.link.unreachable)
    }

    @Test func theSameMessageTwiceAtOnceSavesOnce() async throws {
        let phone = try await Phone()
        let message = try phone.sets(["a1", "a2"])
        phone.receive(message)
        phone.receive(message)
        await phone.idle()
        #expect(phone.data.sets.count == 3)
        #expect(phone.watch.types == ["saved", "workout", "saved", "workout"])
    }

    @Test func aRefusedSetIsReported() async throws {
        let phone = try await Phone()
        phone.receive(try phone.sets(["a1"], exercise: "e2"))   // "Old Curl" is archived
        await phone.idle()
        #expect(phone.link.refused?.isEmpty == false && phone.link.receivedAt == nil)
        phone.receive(try phone.sets(["a2"]))
        await phone.idle()
        #expect(phone.link.refused == nil && phone.link.receivedAt != nil)
    }

    @Test func otherMessagesGetNoAnswer() async throws {
        let phone = try await Phone()
        for message: [String: Any] in [["v": 2, "t": "hello"], ["v": 1, "t": "other"], [:]] { phone.receive(message) }
        await phone.idle()
        #expect(phone.watch.sent.isEmpty)
    }

    /// No answer means the watch keeps its sets.
    @Test func nothingIsAnsweredWhileTheDataIsNotOpen() async throws {
        let phone = try await Phone()
        phone.ready = false
        phone.receive(try phone.sets(["a1"]))
        await phone.idle()
        #expect(phone.watch.sent.isEmpty && phone.data.sets.count == 1)
    }

    @Test func theWatchGetsAChangeOnceAndOnlyWhenConnected() async throws {
        let phone = try await Phone()
        phone.link.refresh()
        await phone.idle()
        #expect(phone.watch.sent.isEmpty)
        phone.watch.choose()
        phone.link.refresh()
        await phone.idle()
        #expect(phone.watch.types == ["workout"])
        try await phone.change { $0.workouts[0].name = "Push A" }
        await phone.idle()
        #expect(try phone.lastWorkout().name == "Push A" && phone.watch.sent.count == 2)
        try await phone.change { $0.workouts[0].description = "Not on the watch" }
        await phone.idle()
        #expect(phone.watch.sent.count == 2)
        // Out of range and back: the watch may have missed something.
        phone.watch.status?(.away("Watch"))
        try await phone.change { $0.workouts[0].name = "Push B" }
        await phone.idle()
        #expect(phone.watch.sent.count == 2)
        phone.watch.choose()
        await phone.idle()
        #expect(try phone.lastWorkout().name == "Push B" && phone.watch.sent.count == 3)
    }

    @Test func aSilentWatchDoesNotHoldBackTheNextSets() async throws {
        let phone = try await Phone(timeout: .milliseconds(50))
        phone.watch.answer = nil
        phone.receive(try phone.sets(["a1"]))
        phone.receive(try phone.sets(["a2"]))
        await phone.idle()
        #expect(phone.link.unreachable)
        #expect(phone.data.set("a1") != nil && phone.data.set("a2") != nil)
        #expect(!phone.watch.types.contains("workout"))   // never before "saved" has arrived
        phone.watch.answer = true
        phone.receive(try phone.sets(["a1", "a2"]))   // the watch sends them again
        await phone.idle()
        #expect(phone.data.sets.count == 3 && !phone.link.unreachable)
        #expect(Array(phone.watch.types.suffix(2)) == ["saved", "workout"])
    }

    @Test func theChosenWorkoutIsKept() async throws {
        let phone = try await Phone()
        let clock = phone.clock
        try await phone.change { d in _ = try d.createWorkout(name: "Pull", description: "", clock) }
        let pull = try #require(phone.data.workouts.first { $0.name == "Pull" }?.id)
        #expect(phone.link.shownWorkout(in: phone.data) == "w1")   // the newest set's workout
        phone.watch.choose()
        phone.link.show(pull)
        await phone.idle()
        #expect(try phone.lastWorkout().name == "Pull")
        let later = WatchLink(connection: FakeWatch(), defaults: phone.defaults)
        #expect(later.shownWorkout(in: phone.data) == pull)
        var data = phone.data
        for i in data.workouts.indices where data.workouts[i].id == pull { data.workouts[i].archivedAt = 5 }
        #expect(later.shownWorkout(in: data) == "w1")
        #expect(later.shownWorkout(in: .empty) == nil)
    }

    @Test func linksGoToTheConnectionFirst() async throws {
        let phone = try await Phone()
        #expect(phone.link.opened(URL(string: "repforge://device-select-resp?x=1")!))
        #expect(!phone.link.opened(URL(string: "repforge://latest-exercise")!))
    }
}
