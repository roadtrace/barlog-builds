import Foundation
import SwiftData

// One SwiftData entity per web store (src/data/db.ts, Dexie schema v10).
// `payload` holds the full record as JSON, so nothing from a backup is lost and an export is exact.
// The other properties are copies of the fields that lists and queries need; they are rewritten
// from the record on every change (see `apply`), never edited on their own.
// IDs are not marked unique: the validator and RepforgeStore keep them unique, and a full replace
// deletes and re-inserts the same IDs in one save, which unique-merge rules could turn into updates.

enum RecordCoding {
    static func encode<T: Encodable>(_ value: T) throws -> Data { try JSONEncoder().encode(value) }
    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T { try JSONDecoder().decode(type, from: data) }
}

@Model
final class WorkoutEntity {
    #Index<WorkoutEntity>([\.id], [\.sortOrder], [\.archivedAt])
    var id: String = ""
    var name: String = ""
    var sortOrder: Double = 0
    var archivedAt: Int64?
    var payload: Data = Data()

    init(_ record: WorkoutRecord) throws {
        id = record.id
        try apply(record)
    }
    func apply(_ record: WorkoutRecord) throws {
        name = record.name; sortOrder = record.sortOrder; archivedAt = record.archivedAt
        payload = try RecordCoding.encode(record)
    }
    func record() throws -> WorkoutRecord { try RecordCoding.decode(WorkoutRecord.self, payload) }
}

@Model
final class ExerciseEntity {
    #Index<ExerciseEntity>([\.id], [\.name], [\.sortOrder], [\.archivedAt])
    var id: String = ""
    var name: String = ""
    var sortOrder: Double = 0
    var archivedAt: Int64?
    var restSeconds: Int?
    var payload: Data = Data()

    init(_ record: ExerciseRecord) throws {
        id = record.id
        try apply(record)
    }
    func apply(_ record: ExerciseRecord) throws {
        name = record.name; sortOrder = record.sortOrder; archivedAt = record.archivedAt; restSeconds = record.restSeconds
        payload = try RecordCoding.encode(record)
    }
    func record() throws -> ExerciseRecord { try RecordCoding.decode(ExerciseRecord.self, payload) }
}

@Model
final class MembershipEntity {
    #Index<MembershipEntity>([\.id], [\.workoutId], [\.exerciseId])
    var id: String = ""
    var workoutId: String = ""
    var exerciseId: String = ""
    var sortOrder: Double = 0
    var payload: Data = Data()

    init(_ record: WorkoutExerciseRecord) throws {
        id = record.id
        try apply(record)
    }
    func apply(_ record: WorkoutExerciseRecord) throws {
        workoutId = record.workoutId; exerciseId = record.exerciseId; sortOrder = record.sortOrder
        payload = try RecordCoding.encode(record)
    }
    func record() throws -> WorkoutExerciseRecord { try RecordCoding.decode(WorkoutExerciseRecord.self, payload) }
}

@Model
final class SetEntity {
    #Index<SetEntity>([\.id], [\.exerciseId, \.performedAtMs], [\.performedLocalDate], [\.workoutId], [\.sessionId])
    var id: String = ""
    var exerciseId: String = ""
    var workoutId: String?
    var sessionId: String?
    var reps: Int = 0
    var weightValue: String = "0"
    var weightUnit: String = "kg"
    var performedAtMs: Int64 = 0
    var performedLocalDate: String = ""
    var timeZoneOffsetMinutes: Int = 0
    var durationSeconds: Int?
    var payload: Data = Data()

    init(_ record: SetRecord) throws {
        id = record.id
        try apply(record)
    }
    func apply(_ record: SetRecord) throws {
        exerciseId = record.exerciseId; workoutId = record.workoutId; sessionId = record.sessionId
        reps = record.reps; weightValue = record.weightValue; weightUnit = record.weightUnit.rawValue
        performedAtMs = record.performedAtMs; performedLocalDate = record.performedLocalDate
        timeZoneOffsetMinutes = record.timeZoneOffsetMinutes; durationSeconds = record.durationSeconds
        payload = try RecordCoding.encode(record)
    }
    func record() throws -> SetRecord { try RecordCoding.decode(SetRecord.self, payload) }
    var unit: WeightUnit { WeightUnit(rawValue: weightUnit) ?? .kg }
}

@Model
final class SessionEntity {
    #Index<SessionEntity>([\.id], [\.status], [\.startedAtMs], [\.startedLocalDate], [\.activityTypeId])
    var id: String = ""
    var activityTypeId: String = ""
    var status: String = "completed"
    var startedAtMs: Int64 = 0
    var startedLocalDate: String = ""
    var endedAtMs: Int64?
    var payload: Data = Data()

    init(_ record: SessionRecord) throws {
        id = record.id
        try apply(record)
    }
    func apply(_ record: SessionRecord) throws {
        activityTypeId = record.activityTypeId; status = record.status; startedAtMs = record.startedAtMs
        startedLocalDate = record.startedLocalDate; endedAtMs = record.endedAtMs
        payload = try RecordCoding.encode(record)
    }
    func record() throws -> SessionRecord { try RecordCoding.decode(SessionRecord.self, payload) }
}

@Model
final class SettingsEntity {
    var id: String = ""
    var unit: String = "kg"
    var payload: Data = Data()

    init(_ record: SettingsRecord) throws {
        id = record.id
        try apply(record)
    }
    func apply(_ record: SettingsRecord) throws {
        unit = record.unit.rawValue
        payload = try RecordCoding.encode(record)
    }
    func record() throws -> SettingsRecord { try RecordCoding.decode(SettingsRecord.self, payload) }
}

@Model
final class ImportRecordEntity {
    var id: String = ""
    var payload: Data = Data()

    init(_ record: ImportRecord) throws {
        id = record.id
        try apply(record)
    }
    func apply(_ record: ImportRecord) throws { payload = try RecordCoding.encode(record) }
    func record() throws -> ImportRecord { try RecordCoding.decode(ImportRecord.self, payload) }
}

@Model
final class CustomMuscleEntity {
    var id: String = ""
    var name: String = ""
    var payload: Data = Data()

    init(_ record: CustomMuscleRecord) throws {
        id = record.id
        try apply(record)
    }
    func apply(_ record: CustomMuscleRecord) throws {
        name = record.name
        payload = try RecordCoding.encode(record)
    }
    func record() throws -> CustomMuscleRecord { try RecordCoding.decode(CustomMuscleRecord.self, payload) }
}

@Model
final class BodyWeightEntity {
    #Index<BodyWeightEntity>([\.id], [\.measuredAtMs])
    var id: String = ""
    var measuredAtMs: Int64 = 0
    var payload: Data = Data()

    init(_ record: BodyWeightRecord) throws {
        id = record.id
        try apply(record)
    }
    func apply(_ record: BodyWeightRecord) throws {
        measuredAtMs = record.measuredAtMs
        payload = try RecordCoding.encode(record)
    }
    func record() throws -> BodyWeightRecord { try RecordCoding.decode(BodyWeightRecord.self, payload) }
}

enum StoreSchema {
    static var models: [any PersistentModel.Type] { [
        WorkoutEntity.self, ExerciseEntity.self, MembershipEntity.self, SetEntity.self, SessionEntity.self,
        SettingsEntity.self, ImportRecordEntity.self, CustomMuscleEntity.self, BodyWeightEntity.self,
    ] }

    /// A new store file, separate from the pilot's default store, so the update cannot fail on the
    /// pilot's old model. Location: Application Support/RepforgeNative/repforge.store.
    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(models)
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(StoredNames.testConfig, schema: schema, isStoredInMemoryOnly: true)
        } else {
            let folder = URL.applicationSupportDirectory.appending(path: StoredNames.storeFolder, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            configuration = ModelConfiguration(StoredNames.storeConfig, schema: schema, url: folder.appending(path: StoredNames.storeFile))
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
