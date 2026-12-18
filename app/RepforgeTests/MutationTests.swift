import Testing
import Foundation
@testable import Repforge

/// Ports of the web repository rules (src/data/repositories/*.ts) on the in-memory records.
struct MutationTests {
    let utc = Clock(now: 1_700_000_500_000, zone: TimeZone(secondsFromGMT: 0)!)

    @Test func performSavesOnlyValidChangesAndKeepsDataOnError() async throws {
        let store = await RepforgeStore.make(container: try StoreSchema.makeContainer(inMemory: true))
        try await store.replaceAll(with: try Fixture.backup()) { _ in }
        let (id, after, _) = try await store.perform { d in try d.createWorkout(name: "Legs", description: "", utc) }
        #expect(after.workouts.contains { $0.id == id })
        #expect(try await store.exportData().workouts.count == 2)
        await #expect(throws: StoreError.self) { _ = try await store.perform { d in try d.createWorkout(name: "  ", description: "", utc) } }
        #expect(try await store.exportData().workouts.count == 2)
    }

    @Test func membershipIsIdempotentAndArchivedIsRefused() throws {
        var d = try Fixture.backup().data
        try d.setMembership(workoutId: "w1", exerciseId: "e1", included: true)
        #expect(d.workoutExercises.count == 1)
        try d.setMembership(workoutId: "w1", exerciseId: "e1", included: false)
        #expect(d.workoutExercises.isEmpty)
        #expect(throws: StoreError.self) { try d.setMembership(workoutId: "w1", exerciseId: "e2", included: true) }
    }

    @Test func deleteSessionKeepsItsSets() throws {
        var d = try Fixture.backup().data
        try d.deleteSession("s1", expected: d.sessions[0])
        #expect(d.sessions.isEmpty)
        #expect(d.sets.count == 1 && d.sets[0].sessionId == nil)
        try BackupValidator.validate(data: d)
    }

    @Test func finishSessionClearsRestTimer() throws {
        var d = try Fixture.backup().data
        _ = try d.saveSet(SetDraft(id: "n1", exerciseId: "e1", workoutId: nil, reps: "5", weight: "60", unit: .kg, notes: ""), utc)
        #expect(d.preferences.restTimer != nil)
        try d.finishSession("s1", utc)
        #expect(d.sessions[0].status == "completed" && d.sessions[0].runningKey == nil)
        #expect(d.preferences.restTimer == nil)
        try BackupValidator.validate(data: d)
    }

    @Test func undoRestoresARemovedSet() throws {
        let before = try Fixture.backup().data
        var after = before
        try after.deleteSet("t1", expected: before.sets[0])
        var current = after
        try Undo(before: before, after: after).revert(&current)
        #expect(current.sets == before.sets)
    }

    @Test func historicalTimeUsesEastPositiveOffset() throws {
        let t = try HistoricalTime.parse("2026-01-02 08:00:00", offsetMinutes: 480)
        #expect(t.performedAtMs == 1_767_312_000_000)   // 2026-01-02T00:00:00Z
        #expect(t.timeZoneOffsetMinutes == -480 && t.performedLocalDate == "2026-01-02" && t.timeZone == "UTC+08:00")
    }

    @Test func streakCountsWorkoutDays() {
        let s = Streaks.summary(days: ["2026-01-01", "2026-01-02", "2026-01-03"], today: "2026-01-03")
        #expect(s.workoutDays == 3)
        #expect(Streaks.kind(s, "2026-01-02") == .workout)
        #expect(Dates.addDays("2026-01-31", 1) == "2026-02-01")
    }

    @Test func recordsKeepFirstEqualPerformance() throws {
        let d = try Fixture.backup().data
        let p = Progress.exercise(d.sets, "e1")
        #expect(p.setVolume.count == 1 && p.repRecords.count == 1 && p.repRecords[0].to == 8)
    }
}

struct CsvImportTests {
    let csv = "Exercise,Date,Repetitions,Weight (lb),Weight (kg),Duration (seconds),Duration (formatted),Note,Label\r\n"
        + "Bench Press,2026-01-02 08:00:00,8,135,61.235,,,\"felt, good\",\r\n"
        + "New Curl,2026-01-02 08:05:00,10.0,25,11.34,,,,\r\n"

    @Test func parsesQuotedFieldsAndRejectsBadQuoting() throws {
        #expect(try RepforgeCsv.parse("a,\"b,\"\"c\"\"\"\r\nd,e").count == 2)
        #expect(throws: StoreError.self) { _ = try RepforgeCsv.parse("a,b\"c") }
    }

    @Test func jsonMatchesJavaScript() {
        #expect(RepforgeCsv.json(["a\"b", "c\\d", "e\nf", "\u{01}"]) == #"["a\"b","c\\d","e\nf","\u0001"]"#)
    }

    @Test func importAddsSetsWithReceiptsAndSkipsRepeat() throws {
        var d = try Fixture.backup().data
        let doc = try RepforgeCsv.document(csv)
        #expect(doc.kind == "sets" && doc.rows.allSatisfy { $0.error == nil })
        let options = RepforgeCsv.Options(offsetMinutes: 480, weightPreference: .lb)
        let preview = try RepforgeCsv.plan(doc, options, .init(), d)
        #expect(preview.canImport && preview.newSets == 2 && preview.newExercises == 1)
        let clock = Clock(now: 1_800_000_000_000, zone: TimeZone(secondsFromGMT: 0)!)
        let result = try d.importCsv(preview, baseline: RepforgeCsv.baseline(d), clock)
        #expect(result.added == 2 && d.importRecords.count == 2)
        let bench = try #require(d.sets.first { $0.weightValue == "135" })
        #expect(bench.exerciseId == "e1" && bench.performedLocalDate == "2026-01-02" && bench.notes == "felt, good")
        try BackupValidator.validate(data: d)
        let again = try RepforgeCsv.plan(doc, options, .init(), d)
        #expect(again.newSets == 0 && again.actions.allSatisfy { $0.status == .existing })
    }
}
