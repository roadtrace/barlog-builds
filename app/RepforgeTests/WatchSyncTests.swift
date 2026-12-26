import Testing
import Foundation
@testable import Repforge

/// The iPhone's half of the watch sync. Made-up data; "now" is 2023-11-14 22:21:40 UTC, on the fixture's day.
@MainActor
struct WatchSyncTests {
    private let clock = Clock(now: 1_700_000_500_000, zone: TimeZone(secondsFromGMT: 0)!)
    private let day: Int64 = 86_400_000

    private func watchSet(_ id: String = "a1", exercise: String = "e1", workout: String = "w1", w: String = "62.5", r: Int = 9,
                          at: Int64 = 1_700_000_400) -> WatchMessage.SavedSet {
        .init(id: id, workout: workout, exercise: exercise, w: w, unit: .kg, r: r, at: at)
    }

    private func message(_ sets: [WatchMessage.SavedSet]) throws -> [String: Any] {
        ["v": 1, "t": "sets", "sets": try sets.map { try WatchMessage.dictionary($0) }]
    }

    private func makeReceipts() throws -> WatchReceipts {
        WatchReceipts(defaults: try #require(UserDefaults(suiteName: "watch-tests-\(UUID().uuidString)")))
    }

    private func makeStore() async throws -> RepforgeStore {
        let store = await RepforgeStore.make(container: try StoreSchema.makeContainer(inMemory: true))
        try await store.replaceAll(with: try Fixture.backup()) { _ in }
        return store
    }

    private func makeInbox(_ store: RepforgeStore, _ receipts: WatchReceipts) -> WatchInbox {
        let clock = self.clock
        return WatchInbox(receipts: receipts) { set in _ = try await store.perform { d in try d.saveWatchSet(set, clock) } }
    }

    /// The fixture in kg, with other sets: (days ago, weight, reps), oldest first.
    private func data(_ rows: [(Int, String, Int)], note: String = "2 x 8-12") throws -> BackupData {
        var d = try Fixture.backup().data
        d.settings[0].unit = .kg
        d.workoutExercises[0].prescriptionText = note
        d.sets = try rows.enumerated().map { i, row in
            var set = try #require(try Fixture.backup().data.sets.first)
            set.id = "s\(i)"
            set.sessionId = nil
            set.weightValue = row.1
            set.reps = row.2
            set.performedAtMs = clock.now - Int64(row.0) * day - 60_000 + Int64(i)
            set.performedLocalDate = Dates.recordedLocalDate(ms: set.performedAtMs, offsetMinutes: 0)
            return set
        }
        return d
    }

    private func exercise(_ d: BackupData, targets: Bool = true) throws -> WatchMessage.Exercise {
        try #require(d.watchWorkout("w1", clock, targets: targets, step: 2.5, defaultNote: "2 x 8-12")?.exercises.first)
    }

    // MARK: Saving

    @Test func aWatchSetIsSavedOnceWithItsOwnTime() async throws {
        let store = try await makeStore()
        let inbox = makeInbox(store, try makeReceipts())
        let raw = try message([watchSet()])
        #expect(await inbox.reply(to: raw)?.ids == ["a1"])
        #expect(await inbox.reply(to: raw)?.ids == ["a1"])   // the answer got lost: the watch asks again
        let data = try await store.exportData()
        #expect(data.sets.count == 2)
        let saved = try #require(data.set("a1"))
        #expect(saved.performedAtMs == 1_700_000_400_000 && saved.performedLocalDate == "2023-11-14")
        #expect(saved.weightValue == "62.5" && saved.weightUnit == .kg && saved.reps == 9)
        #expect(saved.workoutId == "w1" && saved.sessionId == "s1")
        #expect(data.session("s1")?.lastSetAtMs == 1_700_000_400_000)
        try BackupValidator.validate(data: data)
    }

    /// Text printed by the watch app's own test (setsLeaveOnlyWhenConfirmed), with the fixture's IDs and time.
    @Test func aMessageBuiltByTheWatchIsRead() async throws {
        let text = #"{"v":1,"t":"sets","sets":[{"id":"61d0526409953b41ee790f00de3c44a7","workout":"w1","exercise":"e1","w":"62.5","unit":"kg","r":8,"at":1700000400}]}"#
        let raw = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let store = try await makeStore()
        let reply = await makeInbox(store, try makeReceipts()).reply(to: raw)
        #expect(reply?.ids == ["61d0526409953b41ee790f00de3c44a7"])
        let saved = try await store.exportData().set("61d0526409953b41ee790f00de3c44a7")
        #expect(saved?.weightValue == "62.5" && saved?.reps == 8)
    }

    @Test func aDeletedSetDoesNotComeBack() async throws {
        let store = try await makeStore()
        let inbox = makeInbox(store, try makeReceipts())
        let raw = try message([watchSet()])
        _ = await inbox.reply(to: raw)
        _ = try await store.perform { d in
            guard let set = d.set("a1") else { return }
            try d.deleteSet("a1", expected: set)
        }
        #expect(await inbox.reply(to: raw)?.ids == ["a1"])   // so the watch can forget it
        #expect(try await store.exportData().set("a1") == nil)
    }

    @Test func oneBadSetDoesNotHoldBackTheOthers() async throws {
        let store = try await makeStore()
        var raw = try message([watchSet("a1", exercise: "e2"), watchSet("a2"), watchSet("a3", r: 0), watchSet("a4", at: 5)])
        let unreadable: [Any] = [["id": "a5", "w": 60] as [String: Any], "text", ["w": "60", "r": 8] as [String: Any]]
        raw["sets"] = try #require(raw["sets"] as? [Any]) + unreadable
        let reply = try #require(await makeInbox(store, try makeReceipts()).reply(to: raw))
        #expect(reply.ids == ["a2"])
        #expect(reply.bad.map(\.id) == ["a1", "a3", "a4", "a5"])
        #expect(reply.bad.allSatisfy { !$0.why.isEmpty })
        #expect(try await store.exportData().sets.map(\.id).sorted() == ["a2", "t1"])
    }

    @Test func aRejectedSetCanBeSavedLater() async throws {
        let store = try await makeStore()
        let inbox = makeInbox(store, try makeReceipts())
        let raw = try message([watchSet(exercise: "e2")])
        #expect(await inbox.reply(to: raw)?.bad.count == 1)   // "Old Curl" is archived
        let clock = self.clock
        _ = try await store.perform { d in
            guard let curl = d.exercise("e2") else { return }
            try d.archive(exercise: "e2", archived: false, expected: curl, clock)
        }
        #expect(await inbox.reply(to: raw)?.ids == ["a1"])
        #expect(try await store.exportData().set("a1") != nil)
    }

    @Test func otherMessagesAreIgnored() async throws {
        let inbox = makeInbox(try await makeStore(), try makeReceipts())
        #expect(await inbox.reply(to: ["v": 1, "t": "hello"]) == nil)
        #expect(await inbox.reply(to: ["v": 2, "t": "sets", "sets": [Any]()]) == nil)
        #expect(await inbox.reply(to: ["t": "sets"]) == nil)
        #expect(await inbox.reply(to: [:]) == nil)
    }

    @Test func thePhoneTimerStaysOff() throws {
        var d = try Fixture.backup().data
        try d.saveWatchSet(watchSet(), clock)
        #expect(d.preferences.restTimer == nil)
        // An older set that arrives late leaves the timer of a newer phone set alone.
        try d.saveSet(SetDraft(id: "p1", exerciseId: "e1", workoutId: "w1", reps: "8", weight: "60", unit: .kg, notes: ""), clock)
        try d.saveWatchSet(watchSet("a2", at: 1_700_000_300), clock)
        #expect(d.preferences.restTimer?.setId == "p1")
    }

    @Test func aSetSurvivesItsWorkoutAndAFastWatchClock() throws {
        var d = try Fixture.backup().data
        d.workouts[0].archivedAt = 5
        let archived = try d.saveWatchSet(watchSet(), clock)
        let deleted = try d.saveWatchSet(watchSet("a2", workout: "gone"), clock)
        let early = try d.saveWatchSet(watchSet("a3", at: 1_700_009_999), clock)
        #expect(archived.workoutId == nil && deleted.workoutId == nil && early.performedAtMs == clock.now)
        try BackupValidator.validate(data: d)
    }

    @Test func receiptsKeepTheNewestOnly() throws {
        let receipts = try makeReceipts()
        for i in 0...WatchReceipts.limit { receipts.add("r\(i)") }
        #expect(!receipts.contains("r0") && receipts.contains("r1") && receipts.contains("r\(WatchReceipts.limit)"))
    }

    // MARK: The workout for the watch

    @Test func theWatchGetsOneTargetPerSet() throws {
        let row = try exercise(try data([(2, "20", 12), (2, "55", 10), (2, "60", 7)]))   // a warm-up and two working sets
        #expect(row.targets == [.init(w: "55", r: 11, g: "+1 rep"), .init(w: "60", r: 8, g: "+1 rep")])
        #expect(row.sets == 2 && row.done == 0 && row.rest == 90 && row.next == "")
        #expect(row.last == .init(w: "60", r: 7))
    }

    @Test func todaysSetsCountButTheTargetsStay() throws {
        let before = [(2, "60", 12), (2, "60", 12)]
        let up = [WatchMessage.Lift(w: "62.5", r: 8, g: "+2.5 kg"), .init(w: "62.5", r: 8, g: "+2.5 kg")]
        let warmUp = try exercise(try data(before + [(0, "30", 10)]))
        #expect(warmUp.done == 0 && warmUp.targets == up)
        let one = try exercise(try data(before + [(0, "30", 10), (0, "62.5", 9)]))
        #expect(one.done == 1 && one.targets == up && one.next == "")
        let bonus = try exercise(try data(before + [(0, "62.5", 9), (0, "62.5", 8), (0, "62.5", 6)]))
        #expect(bonus.done == 3 && bonus.targets == up)
        #expect(bonus.next == "62.5 kg × 10")
    }

    @Test func withoutHistoryOrTargets() throws {
        let new = try exercise(try data([], note: "Keep elbows in"))
        #expect(new.targets.isEmpty && new.sets == 2 && new.done == 0 && new.last == .init(w: "0", r: 8))
        let off = try exercise(try data([(2, "60", 12), (0, "62.5", 8)]), targets: false)
        #expect(off.targets.isEmpty && off.done == 1 && off.last == .init(w: "62.5", r: 8))
    }

    @Test func longImportedWeightsCanBeSavedAgain() throws {
        var d = try data([(2, "51.190000000001", 9), (2, "51.190000000001", 9)])
        let row = try exercise(d)
        #expect(row.targets.map(\.w) == ["51.19", "51.19"] && row.last.w == "51.19")
        let saved = try d.saveWatchSet(watchSet(w: row.targets[0].w), clock)
        #expect(saved.weightValue == "51.19")
    }

    @Test func exercisesTheWatchCannotLogAreCounted() throws {
        var d = try data([])
        let shown = try #require(d.watchWorkout("w1", clock, targets: true, step: 2.5, defaultNote: "2 x 8-12"))
        #expect(shown.more == 0 && shown.unit == .kg && shown.step == "2.5" && shown.day == "2023-11-14" && shown.name == "Push")
        d.exercises[0].trackedMetrics = TrackedMetrics(reps: false, weight: false, duration: true)
        let hidden = try #require(d.watchWorkout("w1", clock, targets: true, step: 2.5, defaultNote: "2 x 8-12"))
        #expect(hidden.more == 1 && hidden.exercises.isEmpty)
        #expect(d.watchWorkout("gone", clock) == nil)
        d.workouts[0].archivedAt = 5
        #expect(d.watchWorkout("w1", clock) == nil)
    }

    /// The exact keys and types of PROTOCOL.md. The watch project tests the same format from its side.
    @Test func theMessagesMatchTheProtocol() throws {
        let d = try data([(2, "60", 12), (2, "60", 12)])
        let workout = try #require(d.watchWorkout("w1", clock, targets: true, step: 2.5, defaultNote: "2 x 8-12"))
        let lift: NSDictionary = ["w": "62.5", "r": 8, "g": "+2.5 kg"]
        let expected: NSDictionary = [
            "v": 1, "t": "workout", "id": "w1", "name": "Push", "unit": "kg", "step": "2.5", "day": "2023-11-14", "more": 0,
            "exercises": [["id": "e1", "name": "Bench Press", "rest": 90, "sets": 2, "done": 0, "targets": [lift, lift],
                           "last": ["w": "60", "r": 12] as NSDictionary, "next": ""] as NSDictionary],
        ]
        let sent = try WatchMessage.dictionary(workout) as NSDictionary
        #expect(sent == expected)
        let saved = WatchMessage.Saved(ids: ["a"], bad: [.init(id: "b", why: "x")])
        let answer = try WatchMessage.dictionary(saved) as NSDictionary
        let expectedAnswer: NSDictionary = ["v": 1, "t": "saved", "ids": ["a"], "bad": [["id": "b", "why": "x"]]]
        #expect(answer == expectedAnswer)
    }
}
