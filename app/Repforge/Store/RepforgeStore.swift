import Foundation
import SwiftData

/// Stages of a backup import, shown to the user. Counts are real record counts, never estimates.
enum ImportStage: Sendable, Equatable {
    case reading
    case writing(done: Int, total: Int)
    case saving
}

/// A set typed in the entry sheet. `id` is created when the sheet opens, so a double tap on
/// Save cannot record the set twice (same rule as saveSet() in src/data/repositories/sets.ts).
struct SetDraft: Sendable {
    var id: String
    var exerciseId: String
    var workoutId: String?
    var reps: String
    var weight: String
    var unit: WeightUnit
    var notes: String
    var repeatFromSetId: String? = nil
    var durationSeconds: Int? = nil
    var performedAtMs: Int64? = nil
    var localTime: String? = nil
}

struct StoreError: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
}

/// All writes go through this actor. It runs off the main thread, saves once per user action,
/// and rolls back every unsaved change when anything fails.
@ModelActor
actor RepforgeStore {
    /// Creates the actor away from the main actor, so its context does not run on the main thread.
    @concurrent static func make(container: ModelContainer) async -> RepforgeStore {
        RepforgeStore(modelContainer: container)
    }

    // MARK: Backup import and export

    /// Replaces all data with a validated backup in one save. On failure or cancellation nothing changes.
    func replaceAll(with backup: Backup, progress: @escaping @Sendable (ImportStage) -> Void) throws {
        modelContext.autosaveEnabled = false
        do {
            try BackupValidator.validate(backup)   // revalidate at commit time, as replaceFromBackup() does
            try deleteAll(SetEntity.self)
            try deleteAll(SessionEntity.self)
            try deleteAll(MembershipEntity.self)
            try deleteAll(ExerciseEntity.self)
            try deleteAll(WorkoutEntity.self)
            try deleteAll(SettingsEntity.self)
            try deleteAll(ImportRecordEntity.self)
            try deleteAll(CustomMuscleEntity.self)
            try deleteAll(BodyWeightEntity.self)

            let d = backup.data
            let total = d.recordCount
            var done = 0
            func advance() throws {
                done += 1
                if done % 500 == 0 || done == total {
                    try Task.checkCancellation()
                    progress(.writing(done: done, total: total))
                }
            }
            for r in d.workouts { modelContext.insert(try WorkoutEntity(r)); try advance() }
            for r in d.exercises { modelContext.insert(try ExerciseEntity(r)); try advance() }
            for r in d.workoutExercises { modelContext.insert(try MembershipEntity(r)); try advance() }
            for r in d.sessions { modelContext.insert(try SessionEntity(r)); try advance() }
            for r in d.sets { modelContext.insert(try SetEntity(r)); try advance() }
            for r in d.settings { modelContext.insert(try SettingsEntity(r)); try advance() }
            for r in d.importRecords { modelContext.insert(try ImportRecordEntity(r)); try advance() }
            for r in d.customMuscles { modelContext.insert(try CustomMuscleEntity(r)); try advance() }
            for r in d.bodyWeights { modelContext.insert(try BodyWeightEntity(r)); try advance() }
            try Task.checkCancellation()
            progress(.saving)
            try modelContext.save()
            cache = backup.data
            generation += 1
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    /// All data in the backup shape, rows ordered by ID like the web app's export.
    func exportData() throws -> BackupData {
        func sorted<T>(_ rows: [T], _ id: (T) -> String) -> [T] {
            rows.sorted { id($0).utf16.lexicographicallyPrecedes(id($1).utf16) }
        }
        return BackupData(
            workouts: sorted(try modelContext.fetch(FetchDescriptor<WorkoutEntity>()).map { try $0.record() }, \.id),
            exercises: sorted(try modelContext.fetch(FetchDescriptor<ExerciseEntity>()).map { try $0.record() }, \.id),
            workoutExercises: sorted(try modelContext.fetch(FetchDescriptor<MembershipEntity>()).map { try $0.record() }, \.id),
            sets: sorted(try modelContext.fetch(FetchDescriptor<SetEntity>()).map { try $0.record() }, \.id),
            settings: sorted(try modelContext.fetch(FetchDescriptor<SettingsEntity>()).map { try $0.record() }, \.id),
            importRecords: sorted(try modelContext.fetch(FetchDescriptor<ImportRecordEntity>()).map { try $0.record() }, \.id),
            sessions: sorted(try modelContext.fetch(FetchDescriptor<SessionEntity>()).map { try $0.record() }, \.id),
            customMuscles: sorted(try modelContext.fetch(FetchDescriptor<CustomMuscleEntity>()).map { try $0.record() }, \.id),
            bodyWeights: sorted(try modelContext.fetch(FetchDescriptor<BodyWeightEntity>()).map { try $0.record() }, \.id)
        )
    }

    // MARK: Changes

    /// The records as last saved. Loaded once; kept equal to the database after every change.
    private var cache: BackupData?
    /// Counts saves, so the screens never show an older result that arrived late.
    private(set) var generation = 0

    func load() throws -> BackupData {
        if let cache { return cache }
        let data = try exportData()
        cache = data
        return data
    }

    /// Runs one change on a copy of all records, checks every rule, saves only the changed rows in
    /// one save, and returns the new records. On any error nothing is saved and the old data stays.
    func perform<R: Sendable>(_ change: @Sendable (inout BackupData) throws -> R) throws -> (R, BackupData, Int) {
        let before = try load()
        var after = before
        let result = try change(&after)
        if after == before { return (result, before, generation) }
        do {
            try BackupValidator.validate(data: after)
        } catch {
            throw StoreError(message: "Not saved: \(error.localizedDescription)")
        }
        modelContext.autosaveEnabled = false
        do {
            try sync(before.workouts, after.workouts, \.id, { try WorkoutEntity($0) }, { try $0.apply($1) }) { id in
                try self.first(FetchDescriptor<WorkoutEntity>(predicate: #Predicate { $0.id == id })) }
            try sync(before.exercises, after.exercises, \.id, { try ExerciseEntity($0) }, { try $0.apply($1) }) { id in
                try self.first(FetchDescriptor<ExerciseEntity>(predicate: #Predicate { $0.id == id })) }
            try sync(before.workoutExercises, after.workoutExercises, \.id, { try MembershipEntity($0) }, { try $0.apply($1) }) { id in
                try self.first(FetchDescriptor<MembershipEntity>(predicate: #Predicate { $0.id == id })) }
            try sync(before.sets, after.sets, \.id, { try SetEntity($0) }, { try $0.apply($1) }) { id in
                try self.first(FetchDescriptor<SetEntity>(predicate: #Predicate { $0.id == id })) }
            try sync(before.sessions, after.sessions, \.id, { try SessionEntity($0) }, { try $0.apply($1) }) { id in
                try self.first(FetchDescriptor<SessionEntity>(predicate: #Predicate { $0.id == id })) }
            try sync(before.settings, after.settings, \.id, { try SettingsEntity($0) }, { try $0.apply($1) }) { id in
                try self.first(FetchDescriptor<SettingsEntity>(predicate: #Predicate { $0.id == id })) }
            try sync(before.importRecords, after.importRecords, \.id, { try ImportRecordEntity($0) }, { try $0.apply($1) }) { id in
                try self.first(FetchDescriptor<ImportRecordEntity>(predicate: #Predicate { $0.id == id })) }
            try sync(before.customMuscles, after.customMuscles, \.id, { try CustomMuscleEntity($0) }, { try $0.apply($1) }) { id in
                try self.first(FetchDescriptor<CustomMuscleEntity>(predicate: #Predicate { $0.id == id })) }
            try sync(before.bodyWeights, after.bodyWeights, \.id, { try BodyWeightEntity($0) }, { try $0.apply($1) }) { id in
                try self.first(FetchDescriptor<BodyWeightEntity>(predicate: #Predicate { $0.id == id })) }
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        cache = after
        generation += 1
        return (result, after, generation)
    }

    private func first<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> T? {
        var d = descriptor
        d.fetchLimit = 1
        return try modelContext.fetch(d).first
    }

    /// Inserts new rows, updates changed rows and deletes removed rows of one store.
    private func sync<R: Equatable, E: PersistentModel>(_ old: [R], _ new: [R], _ id: KeyPath<R, String>,
                                                        _ make: (R) throws -> E, _ apply: (E, R) throws -> Void,
                                                        _ fetch: (String) throws -> E?) throws {
        if old == new { return }
        let previous = Dictionary(old.map { ($0[keyPath: id], $0) }, uniquingKeysWith: { a, _ in a })
        let current = Set(new.map { $0[keyPath: id] })
        for row in new {
            let key = row[keyPath: id]
            if let was = previous[key] {
                if was != row, let entity = try fetch(key) { try apply(entity, row) }
            } else {
                modelContext.insert(try make(row))
            }
        }
        for key in previous.keys where !current.contains(key) {
            if let entity = try fetch(key) { modelContext.delete(entity) }
        }
    }

    // MARK: Shortcuts used by tests

    @discardableResult
    func saveSet(_ draft: SetDraft, now: Int64 = Dates.now(), zone: TimeZone = .current) throws -> SetRecord {
        try perform { data in try data.saveSet(draft, Clock(now: now, zone: zone)) }.0
    }

    func setUnit(_ unit: WeightUnit, now: Int64 = Dates.now()) throws {
        _ = try perform { data in data.updatePreferences(Clock(now: now, zone: .current)) { $0.unit = unit } }
    }

    // MARK: Helpers

    /// sessionElapsed() in src/domain/sessions.ts.
    static func elapsed(_ session: SessionRecord, at ms: Int64) -> Int64 {
        max(0, (session.endedAtMs ?? session.pausedAtMs ?? ms) - session.startedAtMs - (session.pausedDurationMs ?? 0))
    }

    private func deleteAll<T: PersistentModel>(_ type: T.Type) throws {
        for item in try modelContext.fetch(FetchDescriptor<T>()) { modelContext.delete(item) }
    }
}
