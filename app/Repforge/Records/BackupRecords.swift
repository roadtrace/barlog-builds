import Foundation

// Codable mirrors of src/domain/models.ts (backup format "repforge-personal", schema v10).
// Optional properties are omitted from JSON when nil, exactly like `undefined` in the web app,
// so an exported backup has the same shape as one written by the web app.
// Times are milliseconds since 1970 (Int64). Offsets follow JavaScript getTimezoneOffset():
// minutes behind UTC are positive (UTC+2 is -120).

enum WeightUnit: String, Codable, Sendable, CaseIterable {
    case kg, lb
}

struct WorkoutRecord: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var description: String
    var sortOrder: Double
    var archivedAt: Int64?
    var color: String?
    var createdAt: Int64
    var updatedAt: Int64
}

struct TrackedMetrics: Codable, Equatable, Sendable {
    var reps: Bool
    var weight: Bool
    var duration: Bool
}

struct ExerciseRecord: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var defaultPrescriptionText: String
    var sortOrder: Double
    var catalogId: String?
    var muscleIds: [String]?
    var archivedAt: Int64?
    var description: String?
    var restSeconds: Int?
    var setOrder: String?          // "oldest" | "newest"
    var trackedMetrics: TrackedMetrics?
    var createdAt: Int64
    var updatedAt: Int64
}

struct WorkoutExerciseRecord: Codable, Equatable, Sendable {
    var id: String
    var workoutId: String
    var exerciseId: String
    var sortOrder: Double
    var prescriptionText: String
}

struct CsvSource: Codable, Equatable, Sendable {
    var rowKey: String
    var cells: [String]
    var originalOffsetMinutes: Int?
}

struct SetRecord: Codable, Equatable, Sendable {
    var id: String
    var exerciseId: String
    var workoutId: String?
    var sessionId: String?
    var reps: Int
    var weightValue: String
    var weightUnit: WeightUnit
    var performedAtMs: Int64
    var performedLocalDate: String
    var timeZoneOffsetMinutes: Int
    var timeZone: String?
    var notes: String
    var copiedFromSetId: String?
    var durationSeconds: Int?
    var csvSource: CsvSource?
    var createdAt: Int64
    var updatedAt: Int64
}

struct ImportRecord: Codable, Equatable, Sendable {
    var id: String
    var fileKey: String
    var rowKey: String
    var occurrence: Int
    var decision: String            // "imported" | "skipped" | "deleted"
    var setId: String?
    var offsetMinutes: Int
    var weightPreference: WeightUnit
    var createdAt: Int64
}

struct WeightGoal: Codable, Equatable, Sendable {
    var value: String
    var unit: WeightUnit
}

struct Profile: Codable, Equatable, Sendable {
    var name: String
    var photo: String?
}

struct RestTimer: Codable, Equatable, Sendable {
    var setId: String
    var startedAtMs: Int64
    var endsAtMs: Int64
}

struct ExerciseListPreference: Codable, Equatable, Sendable {
    var sort: String                // "recent" | "alphabetical" | "manual"
    var showHelp: Bool
}

struct SettingsRecord: Codable, Equatable, Sendable {
    var id: String                  // always "preferences"
    var unit: WeightUnit
    var dismissedTipIds: [String]
    var updatedAt: Int64
    var sessionActivityId: String?
    var sessionDurationFormat: String?   // "hm" | "hms"
    var recoveryDays: Int?
    var weightGoal: WeightGoal?
    var profile: Profile?
    var streakGoal: Int?
    var streakCongratulations: Bool?
    var workoutReminderDays: Int?
    var appearance: String?         // "system" | "light" | "dark"
    var notepadMode: Bool?
    var restSeconds: Int?
    var restTimer: RestTimer?
    var exerciseLists: [String: ExerciseListPreference]?

    /// Same values as defaultSettings() in src/domain/models.ts.
    static func defaults(now: Int64) -> SettingsRecord {
        SettingsRecord(id: "preferences", unit: .kg, dismissedTipIds: [], updatedAt: now, restSeconds: 120)
    }
}

struct CustomMuscleRecord: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var createdAt: Int64
    var updatedAt: Int64
}

struct BodyWeightRecord: Codable, Equatable, Sendable {
    var id: String
    var value: String
    var unit: WeightUnit
    var measuredAtMs: Int64
    var measuredLocalDate: String
    var timeZoneOffsetMinutes: Int
    var createdAt: Int64
    var updatedAt: Int64
}

struct SessionRecord: Codable, Equatable, Sendable {
    var id: String
    var activityTypeId: String
    var source: String              // "timer" | "manual"
    var status: String              // "running" | "completed"
    var startedAtMs: Int64
    var endedAtMs: Int64?
    var startedLocalDate: String
    var timeZoneOffsetMinutes: Int
    var endedOffsetMinutes: Int?
    var notes: String
    var runningKey: String?         // "active" while running
    var pausedAtMs: Int64?
    var pausedDurationMs: Int64?
    var lastSetAtMs: Int64?
    var lastSetElapsedMs: Int64?
    var inactivityAcknowledgedAtMs: Int64?
    var createdAt: Int64
    var updatedAt: Int64
}

struct BackupData: Codable, Equatable, Sendable {
    var workouts: [WorkoutRecord]
    var exercises: [ExerciseRecord]
    var workoutExercises: [WorkoutExerciseRecord]
    var sets: [SetRecord]
    var settings: [SettingsRecord]
    var importRecords: [ImportRecord]
    var sessions: [SessionRecord]
    var customMuscles: [CustomMuscleRecord]
    var bodyWeights: [BodyWeightRecord]

    static let empty = BackupData(workouts: [], exercises: [], workoutExercises: [], sets: [], settings: [],
                                  importRecords: [], sessions: [], customMuscles: [], bodyWeights: [])

    var recordCount: Int {
        workouts.count + exercises.count + workoutExercises.count + sets.count + settings.count
            + importRecords.count + sessions.count + customMuscles.count + bodyWeights.count
    }
}

struct Backup: Codable, Equatable, Sendable {
    var format: String
    var formatVersion: Int
    var schemaVersion: Int
    var appVersion: String
    var exportedAt: String
    var data: BackupData
}
