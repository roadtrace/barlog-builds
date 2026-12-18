import Foundation
import SwiftData
import Testing
@testable import Repforge

@Suite struct RepforgeStoreTests {
    private func makeStore() async throws -> RepforgeStore {
        await RepforgeStore.make(container: try StoreSchema.makeContainer(inMemory: true))
    }

    private func draft(id: String = "d1", reps: String = "10", weight: String = "64", exercise: String = "e1") -> SetDraft {
        SetDraft(id: id, exerciseId: exercise, workoutId: "w1", reps: reps, weight: weight, unit: .kg, notes: "  ok  ")
    }

    @Test func importThenExportIsIdentical() async throws {
        let store = try await makeStore()
        let backup = try Fixture.backup()
        try await store.replaceAll(with: backup) { _ in }
        let exported = try await store.exportData()
        #expect(exported == backup.data)
    }

    @Test func failedImportKeepsPreviousData() async throws {
        let store = try await makeStore()
        let backup = try Fixture.backup()
        try await store.replaceAll(with: backup) { _ in }
        var broken = backup
        broken.data.sets[0].reps = 0   // invalid: caught by the commit-time revalidation
        await #expect(throws: (any Error).self) { try await store.replaceAll(with: broken) { _ in } }
        #expect(try await store.exportData() == backup.data)
    }

    @Test func saveSetLinksRunningSessionAndStartsRest() async throws {
        let store = try await makeStore()
        try await store.replaceAll(with: try Fixture.backup()) { _ in }
        let now: Int64 = 1_700_000_200_000
        let saved = try await store.saveSet(draft(), now: now, zone: TimeZone(secondsFromGMT: 0)!)
        #expect(saved.sessionId == "s1")
        #expect(saved.performedLocalDate == "2023-11-14")
        #expect(saved.notes == "ok")
        let data = try await store.exportData()
        let session = try #require(data.sessions.first { $0.id == "s1" })
        #expect(session.lastSetAtMs == now)
        #expect(session.lastSetElapsedMs == now - 1_700_000_000_000)
        let timer = try #require(data.settings.first?.restTimer)
        #expect(timer.setId == "d1")
        #expect(timer.endsAtMs == now + 90_000)   // exercise rest 90 s wins over the default 120 s
        // The whole store must still pass the backup rules after the save.
        try BackupValidator.validate(Backup(format: BackupValidator.format, formatVersion: 10, schemaVersion: 10,
                                            appVersion: "t", exportedAt: "2026-01-02T03:04:05.000Z", data: data))
    }

    @Test func saveSetIsIdempotentForOneDraft() async throws {
        let store = try await makeStore()
        try await store.replaceAll(with: try Fixture.backup()) { _ in }
        _ = try await store.saveSet(draft(), now: 1_700_000_200_000, zone: TimeZone(secondsFromGMT: 0)!)
        _ = try await store.saveSet(draft(), now: 1_700_000_300_000, zone: TimeZone(secondsFromGMT: 0)!)
        #expect(try await store.exportData().sets.count == 2)   // fixture set + one new set
    }

    @Test func saveSetRejectsBadInputWithoutWriting() async throws {
        let store = try await makeStore()
        try await store.replaceAll(with: try Fixture.backup()) { _ in }
        await #expect(throws: StoreError.self) { _ = try await store.saveSet(draft(reps: "0")) }
        await #expect(throws: StoreError.self) { _ = try await store.saveSet(draft(weight: "1.23456")) }
        await #expect(throws: StoreError.self) { _ = try await store.saveSet(draft(exercise: "e2")) }   // archived
        #expect(try await store.exportData().sets.count == 1)
    }

    @Test func unitChangeIsSaved() async throws {
        let store = try await makeStore()
        try await store.setUnit(.lb, now: 5)
        let settings = try #require(try await store.exportData().settings.first)
        #expect(settings.unit == .lb)
        #expect(settings.restSeconds == 120)
    }
}
