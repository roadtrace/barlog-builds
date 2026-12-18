import Foundation

// Port of validateBackupData() in src/data/backup.ts for schema v10.
// Older versions are refused: the web app upgrades them when it imports and exports again.
// Known gap (planned for Stage 6, CSV import): the CSV provenance check does not yet re-parse the
// original CSV time and values (historicalTime/rowValues in src/data/imports/repforgeCsv.ts).
// All other v10 rules are checked.

struct BackupError: LocalizedError, Equatable, Sendable {
    let message: String
    var errorDescription: String? { message }

    static func invalid(_ detail: String) -> BackupError {
        BackupError(message: "Invalid backup: \(detail) Nothing was changed.")
    }
}

enum BackupValidator {
    static let maxBytes = 20 * 1024 * 1024
    static let format = StoredNames.backupFormat
    static let schemaVersion = 10
    static let maxRows = 100_000

    static let storeNames: Set<String> = ["workouts", "exercises", "workoutExercises", "sets", "settings",
                                          "importRecords", "sessions", "customMuscles", "bodyWeights"]

    /// Reads, checks and decodes a backup file. Pure function: safe to run off the main thread.
    static func parse(_ data: Data) throws(BackupError) -> Backup {
        guard data.count <= maxBytes else { throw BackupError.invalid("file exceeds 20 MB.") }
        let root: [String: Any]
        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw BackupError.invalid("expected an object.")
            }
            root = object
        } catch {
            throw BackupError.invalid("file is not valid JSON.")
        }
        let formatVersion = (root["formatVersion"] as? NSNumber)?.intValue
        let schema = (root["schemaVersion"] as? NSNumber)?.intValue
        guard (root["format"] as? String) == format else {
            throw BackupError.invalid("this is not a \(Brand.name) backup (format must be \"\(StoredNames.backupFormat)\").")
        }
        guard formatVersion == schemaVersion, schema == schemaVersion else {
            let found = schema.map { String($0) } ?? "unknown"
            throw BackupError(message: "This backup uses schema version \(found). This app reads version 10 only. Import it in the \(Brand.name) web app, then export it again. Nothing was changed.")
        }
        if let stores = root["data"] as? [String: Any], !Set(stores.keys).isSubset(of: storeNames) {
            throw BackupError.invalid("contains unsupported data stores.")
        }
        let backup: Backup
        do {
            backup = try JSONDecoder().decode(Backup.self, from: data)
        } catch let DecodingError.keyNotFound(key, context) {
            throw BackupError.invalid("missing field \"\(key.stringValue)\" at \(path(context)).")
        } catch let DecodingError.typeMismatch(_, context) {
            throw BackupError.invalid("wrong value type at \(path(context)).")
        } catch let DecodingError.dataCorrupted(context) {
            throw BackupError.invalid("invalid value at \(path(context)).")
        } catch {
            throw BackupError.invalid("a required field is missing or has the wrong type.")
        }
        try validate(backup)
        return backup
    }

    private static func path(_ context: DecodingError.Context) -> String {
        let text = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        return text.isEmpty ? "the top level" : text
    }

    // MARK: Field rules (same names as backup.ts)

    /// text(): a string of at most `max` UTF-16 units; non-blank unless allowEmpty.
    static func text(_ value: String, _ max: Int, allowEmpty: Bool = false) -> Bool {
        value.utf16.count <= max && (allowEmpty || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    static func timestamp(_ value: Int64) -> Bool { value >= 0 && value < 7_300_000_000_000 }
    static func performedTimestamp(_ value: Int64) -> Bool { value >= -2_210_000_000_000 && value < 7_300_000_000_000 }
    static func order(_ value: Double) -> Bool { value.isFinite && value >= 0 }
    static func offset(_ value: Int) -> Bool { abs(value) <= 840 }
    static func hash(_ value: String) -> Bool { value.wholeMatch(of: /[a-f0-9]{64}/) != nil }
    /// "#rrggbb" with hex digits (either case).
    static func isHexColor(_ value: String) -> Bool {
        value.utf8.count == 7 && value.hasPrefix("#") && value.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    private static func require(_ condition: Bool, _ message: String) throws(BackupError) {
        if !condition { throw BackupError.invalid(message) }
    }

    // MARK: Whole-backup validation

    static func validate(_ backup: Backup) throws(BackupError) {
        try require(backup.format == format && backup.formatVersion == schemaVersion && backup.schemaVersion == schemaVersion,
                    "unsupported format or version.")
        try require(text(backup.appVersion, 80) && Dates.isValidISOTimestamp(backup.exportedAt), "missing export metadata.")
        try validate(data: backup.data)
    }

    /// assertStoredDataValid() in src/data/backup.ts: the rules for the records themselves.
    static func validate(data d: BackupData) throws(BackupError) {
        for (name, count) in [("workouts", d.workouts.count), ("exercises", d.exercises.count),
                              ("workoutExercises", d.workoutExercises.count), ("sets", d.sets.count),
                              ("settings", d.settings.count), ("importRecords", d.importRecords.count),
                              ("sessions", d.sessions.count), ("customMuscles", d.customMuscles.count),
                              ("bodyWeights", d.bodyWeights.count)] {
            try require(count <= maxRows, "oversized \(name) list.")
        }

        let workoutIds = try uniqueIds(d.workouts.map(\.id), "workouts")
        let exerciseIds = try uniqueIds(d.exercises.map(\.id), "exercises")
        _ = try uniqueIds(d.workoutExercises.map(\.id), "workoutExercises")
        let setIds = try uniqueIds(d.sets.map(\.id), "sets")
        _ = try uniqueIds(d.settings.map(\.id), "settings")
        _ = try uniqueIds(d.importRecords.map(\.id), "importRecords")
        let sessionIds = try uniqueIds(d.sessions.map(\.id), "sessions")
        let customMuscleIds = try uniqueIds(d.customMuscles.map(\.id), "customMuscles")
        _ = try uniqueIds(d.bodyWeights.map(\.id), "bodyWeights")

        for row in d.customMuscles { try validate(row) }
        for row in d.bodyWeights { try validate(row) }
        for row in d.workouts { try validate(row) }
        for row in d.exercises { try validate(row) }
        for row in d.workoutExercises { try validate(row) }
        for row in d.sets { try validate(row) }
        for row in d.importRecords { try validate(row) }
        for row in d.sessions { try validate(row) }
        for row in d.settings { try validate(row) }

        // Muscles: custom names must not repeat built-in or other custom names.
        var muscleNames = Set(Vocabulary.muscles.map { Vocabulary.muscleNameKey($0.name) })
        for row in d.customMuscles {
            try require(muscleNames.insert(Vocabulary.muscleNameKey(row.name)).inserted, "duplicate muscle name.")
        }
        let muscleIds = Set(Vocabulary.muscles.map(\.id)).union(customMuscleIds)
        for row in d.exercises {
            if let ids = row.muscleIds {
                try require(ids.count <= 200 && Set(ids).count == ids.count && ids.allSatisfy { muscleIds.contains($0) },
                            "invalid exercise muscle assignment.")
            }
        }
        var catalogLinks = Set<String>()
        for row in d.exercises {
            if let link = row.catalogId {
                try require(catalogLinks.insert(link).inserted, "multiple exercises link to the same catalog template.")
            }
        }
        var joins = Set<String>()
        for row in d.workoutExercises {
            try require(workoutIds.contains(row.workoutId) && exerciseIds.contains(row.exerciseId),
                        "membership references a missing workout or exercise.")
            try require(joins.insert(row.workoutId + "\u{1F}" + row.exerciseId).inserted, "duplicate workout membership.")
        }
        for row in d.sets {
            try require(exerciseIds.contains(row.exerciseId) && (row.workoutId.map { workoutIds.contains($0) } ?? true),
                        "set references a missing workout or exercise.")
            try require(row.sessionId.map { sessionIds.contains($0) } ?? true, "set references a missing session.")
        }

        // CSV import receipts.
        let setsById = Dictionary(uniqueKeysWithValues: d.sets.map { ($0.id, $0) })
        var policies: [String: String] = [:]
        var claimedSets = Set<String>()
        for row in d.importRecords {
            let policy = "\(row.offsetMinutes)|\(row.weightPreference.rawValue)"
            try require(policies[row.fileKey].map { $0 == policy } ?? true, "inconsistent policies for one CSV export.")
            policies[row.fileKey] = policy
            if row.decision == "imported" {
                let set = row.setId.flatMap { setsById[$0] }
                let source = set?.csvSource
                let matches = set != nil && source != nil && source?.rowKey == row.rowKey
                    && (source?.originalOffsetMinutes ?? -(set?.timeZoneOffsetMinutes ?? 0)) == row.offsetMinutes
                try require(matches, "import receipt references a missing or inconsistent source set.")
                try require(claimedSets.insert(row.setId ?? "").inserted, "multiple import receipts claim the same source set.")
            }
            if row.decision == "deleted" {
                try require(!setIds.contains(row.setId ?? ""), "deleted import receipt still references a live set.")
            }
        }
        for row in d.sets where row.csvSource != nil {
            try require(claimedSets.contains(row.id), "CSV source set is missing its import receipt.")
        }
        try require(d.settings.count <= 1, "duplicate preferences.")
        try require(d.sessions.filter { $0.status == "running" }.count <= 1, "multiple running sessions.")
    }

    private static func uniqueIds(_ ids: [String], _ store: String) throws(BackupError) -> Set<String> {
        var seen = Set<String>()
        for id in ids {
            try require(text(id, 150) && seen.insert(id).inserted, "duplicate or invalid ID in \(store).")
        }
        return seen
    }

    // MARK: Per-store rules

    static func validate(_ row: CustomMuscleRecord) throws(BackupError) {
        try require(timestamp(row.createdAt) && timestamp(row.updatedAt), "invalid timestamp in customMuscles.")
        try require(text(row.name, 60) && !Vocabulary.muscles.contains { $0.id == row.id }, "invalid custom muscle.")
    }

    static func validate(_ row: BodyWeightRecord) throws(BackupError) {
        try require(timestamp(row.createdAt) && timestamp(row.updatedAt), "invalid timestamp in bodyWeights.")
        try require(Units.isBodyWeight(row.value) && performedTimestamp(row.measuredAtMs)
                    && Dates.isValidLocalDate(row.measuredLocalDate) && offset(row.timeZoneOffsetMinutes), "invalid body weight.")
        try require(Dates.recordedLocalDate(ms: row.measuredAtMs, offsetMinutes: row.timeZoneOffsetMinutes) == row.measuredLocalDate,
                    "body weight date does not match timestamp.")
    }

    static func validate(_ row: WorkoutRecord) throws(BackupError) {
        try require(timestamp(row.createdAt) && timestamp(row.updatedAt), "invalid timestamp in workouts.")
        try require(text(row.name, 120) && text(row.description, 500, allowEmpty: true) && order(row.sortOrder)
                    && (row.color.map(isHexColor) ?? true), "invalid workout.")
        try require(row.archivedAt.map { timestamp($0) } ?? true, "invalid archive timestamp.")
    }

    static func validate(_ row: ExerciseRecord) throws(BackupError) {
        try require(timestamp(row.createdAt) && timestamp(row.updatedAt), "invalid timestamp in exercises.")
        try require(text(row.name, 120) && text(row.defaultPrescriptionText, 200, allowEmpty: true) && order(row.sortOrder)
                    && (row.catalogId.map { Vocabulary.catalogIds.contains($0) } ?? true), "invalid exercise or unknown catalog link.")
        try require(row.archivedAt.map { timestamp($0) } ?? true, "invalid archive timestamp.")
        try require(row.description.map { text($0, 500, allowEmpty: true) } ?? true, "invalid exercise description.")
        try require(row.restSeconds.map { (0...3600).contains($0) } ?? true, "invalid exercise rest.")
        try require(row.setOrder.map { $0 == "oldest" || $0 == "newest" } ?? true, "invalid set order.")
        if let metrics = row.trackedMetrics {
            try require(metrics.reps || metrics.duration, "Enable repetitions or duration. Weight alone does not define a set.")
        }
    }

    static func validate(_ row: WorkoutExerciseRecord) throws(BackupError) {
        try require(text(row.workoutId, 150) && text(row.exerciseId, 150) && text(row.prescriptionText, 200, allowEmpty: true)
                    && order(row.sortOrder), "invalid workout membership.")
    }

    static func validate(_ row: SetRecord) throws(BackupError) {
        try require(timestamp(row.createdAt) && timestamp(row.updatedAt), "invalid timestamp in sets.")
        try require(row.durationSeconds.map { (1...604_800).contains($0) } ?? true, "invalid set duration.")
        try require(row.sessionId.map { text($0, 150) } ?? true, "invalid set session link.")
        try require(row.copiedFromSetId.map { text($0, 150) && $0 != row.id } ?? true, "invalid repeat provenance.")
        try require(text(row.exerciseId, 150) && (row.workoutId.map { text($0, 150) } ?? true), "invalid set references.")
        try require(row.reps >= (row.durationSeconds == nil ? 1 : 0) && row.reps <= 10_000, "invalid repetitions.")
        try require(Units.isStoredWeight(row.weightValue), "invalid weight or unit.")
        try require(performedTimestamp(row.performedAtMs) && Dates.isValidLocalDate(row.performedLocalDate), "invalid set date.")
        try require(offset(row.timeZoneOffsetMinutes), "invalid timezone offset.")
        try require(text(row.notes, 5000, allowEmpty: true) && (row.timeZone.map { text($0, 150) } ?? true), "invalid notes or timezone.")
        try require(Dates.recordedLocalDate(ms: row.performedAtMs, offsetMinutes: row.timeZoneOffsetMinutes) == row.performedLocalDate,
                    "set date does not match its recorded timestamp and offset.")
        if let source = row.csvSource { try validate(source, of: row) }
    }

    private static func validate(_ source: CsvSource, of row: SetRecord) throws(BackupError) {
        let c = source.cells
        try require(hash(source.rowKey) && c.count == 9 && c.allSatisfy { text($0, 5000, allowEmpty: true) }, "invalid CSV provenance.")
        let edited = source.originalOffsetMinutes != nil
        try require(source.originalOffsetMinutes.map { offset($0) } ?? true, "invalid original CSV offset.")
        let trim = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let repsCell = trim(c[2])
        let repsNumber = Double(repsCell) ?? -1
        let repsOk = repsCell.wholeMatch(of: /[0-9]+(\.0+)?/) != nil && repsNumber >= 1 && repsNumber <= 10_000
        try require(text(c[0], 5000) && trim(c[0]).precomposedStringWithCanonicalMapping.utf16.count <= 120 && repsOk
                    && c[8].utf16.count <= 500 && (edited || (repsNumber == Double(row.reps) && c[7] == row.notes)),
                    "CSV provenance does not match set values.")
        let weightCell = trim(c[row.weightUnit == .lb ? 3 : 4])
        let weightsOk = [c[3], c[4]].allSatisfy { trim($0).isEmpty || Units.isStoredWeight(trim($0)) }
        try require((edited || weightCell == row.weightValue) && weightsOk && !(trim(c[3]).isEmpty && trim(c[4]).isEmpty)
                    && trim(c[5]).isEmpty && trim(c[6]).isEmpty, "invalid CSV weight/duration provenance.")
    }

    static func validate(_ row: ImportRecord) throws(BackupError) {
        try require(timestamp(row.createdAt), "invalid creation timestamp in importRecords.")
        try require(hash(row.fileKey) && hash(row.rowKey) && (1...10_000).contains(row.occurrence), "invalid import identity.")
        try require(row.id == "\(row.fileKey):\(row.rowKey):\(row.occurrence)", "inconsistent import identity.")
        let decisionOk = ((row.decision == "imported" || row.decision == "deleted") && (row.setId.map { text($0, 150) } ?? false))
            || (row.decision == "skipped" && row.setId == nil)
        try require(decisionOk, "invalid import decision.")
        try require(offset(row.offsetMinutes), "invalid import policy.")
    }

    static func validate(_ row: SessionRecord) throws(BackupError) {
        try require(timestamp(row.createdAt) && timestamp(row.updatedAt), "invalid timestamp in sessions.")
        try require(row.pausedDurationMs.map { $0 >= 0 } ?? true, "invalid paused duration.")
        try require(row.pausedAtMs.map { row.status == "running" && row.source == "timer" && performedTimestamp($0) && $0 >= row.startedAtMs } ?? true,
                    "invalid pause timestamp.")
        let pauseEnd = row.endedAtMs ?? row.pausedAtMs ?? row.updatedAt
        try require((row.pausedDurationMs ?? 0) <= pauseEnd - row.startedAtMs, "pause exceeds session range.")
        try require(row.source != "manual" || (row.pausedAtMs == nil && row.pausedDurationMs == nil), "manual session contains pause metadata.")
        try require(Vocabulary.activity(id: row.activityTypeId) != nil, "unknown session activity.")
        try require((row.source == "timer" || row.source == "manual") && (row.status == "running" || row.status == "completed"),
                    "invalid session source or status.")
        try require(performedTimestamp(row.startedAtMs) && Dates.isValidLocalDate(row.startedLocalDate) && offset(row.timeZoneOffsetMinutes)
                    && text(row.notes, 5000, allowEmpty: true), "invalid session time or notes.")
        try require(Dates.recordedLocalDate(ms: row.startedAtMs, offsetMinutes: row.timeZoneOffsetMinutes) == row.startedLocalDate,
                    "session date does not match timestamp and offset.")
        let rangeOk: Bool
        if row.status == "running" {
            rangeOk = row.source == "timer" && row.runningKey == "active" && row.endedAtMs == nil && row.endedOffsetMinutes == nil
        } else {
            rangeOk = row.runningKey == nil && (row.endedAtMs.map { performedTimestamp($0) && $0 >= row.startedAtMs } ?? false)
                && (row.endedOffsetMinutes.map { offset($0) } ?? false)
        }
        try require(rangeOk, "invalid running or completed session range.")
        try require(row.lastSetAtMs.map { performedTimestamp($0) } ?? true, "invalid last-set checkpoint.")
        try require(row.lastSetElapsedMs.map { $0 >= 0 } ?? true, "invalid active-time checkpoint.")
        try require(row.lastSetAtMs.map { $0 >= row.startedAtMs } ?? true, "last set precedes the session start.")
        try require(row.lastSetElapsedMs.map { elapsed in row.lastSetAtMs.map { elapsed <= $0 - row.startedAtMs } ?? false } ?? true,
                    "active-time checkpoint exceeds the last-set range.")
        try require(row.inactivityAcknowledgedAtMs.map { performedTimestamp($0) } ?? true, "invalid inactivity acknowledgement.")
    }

    static func validate(_ row: SettingsRecord) throws(BackupError) {
        try require(timestamp(row.updatedAt), "invalid update timestamp in settings.")
        try require(row.id == "preferences" && row.dismissedTipIds.count <= 100 && row.dismissedTipIds.allSatisfy { text($0, 100) }
                    && (row.sessionActivityId.map { Vocabulary.activity(id: $0) != nil } ?? true)
                    && (row.sessionDurationFormat.map { $0 == "hm" || $0 == "hms" } ?? true), "invalid preferences.")
        try require(row.restSeconds.map { (0...3600).contains($0) } ?? true, "invalid default interset rest.")
        if let timer = row.restTimer {
            try require(text(timer.setId, 150) && timestamp(timer.startedAtMs) && timestamp(timer.endsAtMs)
                        && timer.endsAtMs >= timer.startedAtMs && timer.endsAtMs - timer.startedAtMs <= 3_600_000, "invalid rest timer.")
        }
        try require(row.streakGoal.map { (1...7).contains($0) } ?? true, "invalid streak goal.")
        try require(row.workoutReminderDays.map { [0, 1, 2, 3, 4, 5, 7, 14].contains($0) } ?? true, "invalid workout reminder.")
        if let profile = row.profile {
            try require(text(profile.name, 60, allowEmpty: true), "invalid profile name.")
            try require(profile.photo.map { $0.utf16.count <= 400_100 && $0.wholeMatch(of: /data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+\/=]+/) != nil } ?? true,
                        "invalid profile image.")
        }
        try require(row.appearance.map { ["system", "light", "dark"].contains($0) } ?? true, "invalid appearance preference.")
        if let lists = row.exerciseLists {
            try require(lists.count <= 10_000, "too many exercise list preferences.")
            for (key, preference) in lists {
                let keyOk = key == "library" || (key.hasPrefix("workout:") && key.utf16.count <= 200)
                try require(keyOk && ["recent", "alphabetical", "manual"].contains(preference.sort), "invalid exercise list preference.")
            }
        }
        try require(row.recoveryDays.map { Vocabulary.recoveryDays.contains($0) } ?? true, "invalid recovery interval.")
        if let goal = row.weightGoal { try require(Units.isBodyWeight(goal.value), "invalid weight goal.") }
    }
}
