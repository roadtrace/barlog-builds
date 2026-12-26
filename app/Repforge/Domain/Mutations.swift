import Foundation

// Ports of the write functions in src/data/repositories/*.ts. Each one changes an in-memory copy
// of all records; RepforgeStore.perform() then validates the result (assertStoredDataValid), saves
// only the changed rows in one save, and keeps the old data if anything fails.
// "Revision" checks compare the record the screen showed with the stored one, like the web app.

struct Clock: Sendable {
    var now: Int64
    var zone: TimeZone
    static func current() -> Clock { Clock(now: Dates.now(), zone: .current) }
    var offset: Int { Dates.offsetMinutes(at: now, in: zone) }
    var today: String { Dates.recordedLocalDate(ms: now, offsetMinutes: offset) }
}

enum IDs {
    static func make() -> String { UUID().uuidString.lowercased() }
}

private func fail(_ message: String) -> StoreError { StoreError(message: message) }

private func cleanName(_ value: String) throws -> String {
    let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !result.isEmpty, result.utf16.count <= 120 else { throw fail("Use a name between 1 and 120 characters.") }
    return result
}

private func clip(_ value: String, _ max: Int) -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.utf16.count <= max ? trimmed : String(trimmed.utf16.prefix(max)) ?? String(trimmed.prefix(max))
}

/// historicalTime() in src/data/imports/repforgeCsv.ts. `offsetMinutes` is east-positive (+08:00 = 480).
struct HistoricalTime: Equatable, Sendable {
    var performedAtMs: Int64
    var performedLocalDate: String
    var timeZoneOffsetMinutes: Int
    var timeZone: String

    static func offsetLabel(_ minutes: Int) -> String {
        let sign = minutes < 0 ? "-" : "+"
        return String(format: "UTC%@%02d:%02d", sign, abs(minutes) / 60, abs(minutes) % 60)
    }

    /// `value` is "YYYY-MM-DD HH:mm:ss" (a "T" is also accepted).
    static func parse(_ value: String, offsetMinutes: Int) throws -> HistoricalTime {
        guard abs(offsetMinutes) <= 840 else { throw fail("Invalid explicit UTC offset.") }
        let text = value.replacingOccurrences(of: "T", with: " ")
        guard let m = text.wholeMatch(of: /(\d{4}-\d{2}-\d{2}) (\d{2}):(\d{2}):(\d{2})/),
              Dates.isValidLocalDate(String(m.1)), String(m.1) >= "1900-01-01", String(m.1) <= "2199-12-31",
              let h = Int(m.2), let mi = Int(m.3), let s = Int(m.4), h <= 23, mi <= 59, s <= 59 else {
            throw fail("Choose a valid date and time.")
        }
        let parts = m.1.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: h, minute: mi, second: s))!
        return HistoricalTime(performedAtMs: Dates.milliseconds(date) - Int64(offsetMinutes) * 60_000,
                              performedLocalDate: String(m.1), timeZoneOffsetMinutes: -offsetMinutes,
                              timeZone: offsetLabel(offsetMinutes))
    }

    /// new Date("YYYY-MM-DDTHH:mm[:ss]") in a time zone, including daylight saving.
    static func wallTime(_ local: String, in zone: TimeZone) throws -> Int64 {
        let utc = try parse(local.count == 16 ? local + ":00" : local, offsetMinutes: 0).performedAtMs
        let guess = utc - Int64(zone.secondsFromGMT(for: Dates.date(utc))) * 1000
        return utc - Int64(zone.secondsFromGMT(for: Dates.date(guess))) * 1000
    }

    /// recordedSetTime(): the local wall time a record was saved with, "YYYY-MM-DDTHH:mm:ss".
    static func recorded(ms: Int64, offsetMinutes: Int) -> String {
        String(Dates.isoTimestamp(ms - Int64(offsetMinutes) * 60_000).prefix(19))
    }
}

extension BackupData {
    // MARK: Preferences

    var preferences: SettingsRecord {
        get { settings.first ?? .defaults(now: Dates.now()) }
        set { settings = [newValue] }
    }

    mutating func updatePreferences(_ clock: Clock, _ change: (inout SettingsRecord) throws -> Void) rethrows {
        var p = preferences
        try change(&p)
        p.updatedAt = clock.now
        preferences = p
    }

    mutating func savePreferences(rest: Int?, _ clock: Clock, _ change: (inout SettingsRecord) -> Void) throws {
        if let rest, !(0...3600).contains(rest) { throw fail("Use a rest duration from 0 to 3,600 seconds.") }
        updatePreferences(clock, change)
    }

    mutating func dismissTip(_ id: String, _ clock: Clock) {
        updatePreferences(clock) { p in if !p.dismissedTipIds.contains(id) { p.dismissedTipIds.append(id) } }
    }

    // MARK: Lookups

    func workout(_ id: String?) -> WorkoutRecord? { id.flatMap { id in workouts.first { $0.id == id } } }
    func exercise(_ id: String?) -> ExerciseRecord? { id.flatMap { id in exercises.first { $0.id == id } } }
    func set(_ id: String) -> SetRecord? { sets.first { $0.id == id } }
    func session(_ id: String) -> SessionRecord? { sessions.first { $0.id == id } }
    var runningSession: SessionRecord? { sessions.first { $0.status == "running" } }
    var activeWorkouts: [WorkoutRecord] { workouts.filter { $0.archivedAt == nil }.sorted { $0.sortOrder < $1.sortOrder } }
    var activeExercises: [ExerciseRecord] { exercises.filter { $0.archivedAt == nil } }

    private func index<T>(_ rows: [T], _ id: String, _ key: (T) -> String) -> Int? { rows.firstIndex { key($0) == id } }

    // MARK: Workouts and exercises (workouts.ts, maintenance.ts, organization.ts, exerciseLists.ts)

    @discardableResult
    mutating func createWorkout(id: String = IDs.make(), name: String, description: String, _ clock: Clock) throws -> String {
        if workout(id) != nil { return id }
        workouts.append(WorkoutRecord(id: id, name: try cleanName(name), description: clip(description, 500),
                                      sortOrder: Double(clock.now), archivedAt: nil, color: nil,
                                      createdAt: clock.now, updatedAt: clock.now))
        return id
    }

    @discardableResult
    mutating func createExercise(id: String = IDs.make(), name: String, prescription: String, workoutId: String?, _ clock: Clock) throws -> String {
        if exercise(id) != nil { return id }
        if let workoutId {
            guard let w = workout(workoutId), w.archivedAt == nil else { throw fail("This workout is missing or archived.") }
        }
        let text = clip(prescription, 200)
        exercises.append(ExerciseRecord(id: id, name: try cleanName(name), defaultPrescriptionText: text,
                                        sortOrder: Double(clock.now), createdAt: clock.now, updatedAt: clock.now))
        if let workoutId {
            workoutExercises.append(WorkoutExerciseRecord(id: IDs.make(), workoutId: workoutId, exerciseId: id,
                                                          sortOrder: Double(clock.now), prescriptionText: text))
        }
        return id
    }

    /// setWorkoutMembership(): explicit desired state, so a retry does nothing twice.
    mutating func setMembership(workoutId: String, exerciseId: String, included: Bool) throws {
        guard let w = workout(workoutId), let e = exercise(exerciseId), w.archivedAt == nil, e.archivedAt == nil else {
            throw fail("Workout or exercise is missing or archived.")
        }
        let existing = workoutExercises.firstIndex { $0.workoutId == workoutId && $0.exerciseId == exerciseId }
        if !included { if let existing { workoutExercises.remove(at: existing) }; return }
        if existing != nil { return }
        let top = workoutExercises.filter { $0.workoutId == workoutId }.map(\.sortOrder).max() ?? -1
        workoutExercises.append(WorkoutExerciseRecord(id: IDs.make(), workoutId: workoutId, exerciseId: exerciseId,
                                                      sortOrder: max(-1, top) + 1, prescriptionText: e.defaultPrescriptionText))
    }

    mutating func archive(workout id: String, archived: Bool, expected: WorkoutRecord, _ clock: Clock) throws {
        guard let i = index(workouts, id, \.id), workouts[i] == expected else { throw fail("This item changed. Close and reopen its editor.") }
        workouts[i].archivedAt = archived ? clock.now : nil
        workouts[i].updatedAt = clock.now
    }

    mutating func archive(exercise id: String, archived: Bool, expected: ExerciseRecord, _ clock: Clock) throws {
        guard let i = index(exercises, id, \.id), exercises[i] == expected else { throw fail("This item changed. Close and reopen its editor.") }
        exercises[i].archivedAt = archived ? clock.now : nil
        exercises[i].updatedAt = clock.now
    }

    mutating func editExercise(_ id: String, name: String, prescription: String, description: String?, expected: ExerciseRecord, _ clock: Clock) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf16.count <= 120, prescription.utf16.count <= 200 else {
            throw fail("Use a name of 1–120 characters and a prescription of at most 200 characters.")
        }
        guard let i = index(exercises, id, \.id), exercises[i] == expected else { throw fail("This exercise changed. Close and reopen its editor.") }
        exercises[i].name = name
        exercises[i].defaultPrescriptionText = prescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if let description { exercises[i].description = description }
        exercises[i].updatedAt = clock.now
    }

    mutating func saveExerciseSettings(_ id: String, expected: ExerciseRecord, _ clock: Clock, _ change: (inout ExerciseRecord) -> Void) throws {
        guard let i = index(exercises, id, \.id), exercises[i] == expected else { throw fail("Exercise changed. Reopen its settings.") }
        change(&exercises[i])
        exercises[i].updatedAt = clock.now
    }

    mutating func reorderWorkouts(_ ids: [String], expected: [WorkoutRecord]) throws {
        let current = workouts.sorted { $0.sortOrder < $1.sortOrder }
        guard current == expected else { throw fail("The library changed. Close and reopen ordering.") }
        guard ids.count == current.count, Set(ids).count == ids.count, ids.allSatisfy({ id in current.contains { $0.id == id } }) else {
            throw fail("Invalid library order.")
        }
        for (order, id) in ids.enumerated() { if let i = index(workouts, id, \.id) { workouts[i].sortOrder = Double(order) } }
    }

    mutating func saveWorkoutInfo(_ id: String, name: String, description: String, color: String?, expected: WorkoutRecord, _ clock: Clock) throws {
        guard let i = index(workouts, id, \.id), workouts[i] == expected else { throw fail("Workout changed. Reopen Info before saving.") }
        workouts[i].name = try cleanName(name)
        workouts[i].description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        workouts[i].color = color
        workouts[i].updatedAt = clock.now
    }

    mutating func deleteWorkout(_ id: String, expected: WorkoutRecord) throws {
        guard let i = index(workouts, id, \.id), workouts[i] == expected else { throw fail("Workout changed. Reopen Info before deleting.") }
        workoutExercises.removeAll { $0.workoutId == id }
        for j in sets.indices where sets[j].workoutId == id { sets[j].workoutId = nil }
        workouts.remove(at: i)
        if var p = settings.first, p.exerciseLists?[ListKey.make(id)] != nil {
            p.exerciseLists?[ListKey.make(id)] = nil
            settings = [p]
        }
    }

    func members(of workoutId: String) -> [WorkoutExerciseRecord] {
        workoutExercises.filter { $0.workoutId == workoutId }.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// saveWorkoutNotes(): the workout description and one note per membership.
    mutating func saveWorkoutNotes(_ id: String, description: String, notes: [String: String],
                                   expected: WorkoutRecord, expectedMembers: [WorkoutExerciseRecord], _ clock: Clock) throws {
        let current = members(of: id)
        guard let i = index(workouts, id, \.id), workouts[i] == expected, workouts[i].archivedAt == nil,
              current.sorted(by: { $0.id < $1.id }) == expectedMembers.sorted(by: { $0.id < $1.id }) else {
            throw fail("This workout changed. Reopen Notes before saving.")
        }
        guard description.utf16.count <= 500, notes.count == current.count,
              current.allSatisfy({ (notes[$0.id]?.utf16.count ?? 999) <= 200 }) else {
            throw fail("Use at most 500 characters for the workout and 200 for each exercise note.")
        }
        workouts[i].description = description
        workouts[i].updatedAt = clock.now
        for j in workoutExercises.indices where workoutExercises[j].workoutId == id {
            workoutExercises[j].prescriptionText = notes[workoutExercises[j].id] ?? workoutExercises[j].prescriptionText
        }
    }

    mutating func saveListPreference(workoutId: String?, _ clock: Clock, _ change: (inout ExerciseListPreference) -> Void) throws {
        if let workoutId, workout(workoutId) == nil { throw fail("Workout no longer exists.") }
        let key = ListKey.make(workoutId)
        updatePreferences(clock) { p in
            var preference = p.exerciseLists?[key] ?? ExerciseListPreference(sort: "recent", showHelp: false)
            change(&preference)
            var lists = p.exerciseLists ?? [:]
            lists[key] = preference
            p.exerciseLists = lists
        }
    }

    /// saveExerciseOrder(): manual order for a workout's memberships or for the whole library.
    mutating func saveExerciseOrder(workoutId: String?, ids: [String], expected: [String], _ clock: Clock) throws {
        let current = workoutId.map { members(of: $0).map(\.id) } ?? exercises.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
        guard current == expected else { throw fail("This list changed. Reopen Reorder before saving.") }
        guard ids.count == current.count, Set(ids) == Set(current) else { throw fail("Invalid exercise order.") }
        for (order, id) in ids.enumerated() {
            if workoutId != nil { if let i = index(workoutExercises, id, \.id) { workoutExercises[i].sortOrder = Double(order) } }
            else if let i = index(exercises, id, \.id) { exercises[i].sortOrder = Double(order) }
        }
        try saveListPreference(workoutId: workoutId, clock) { $0.sort = "manual" }
    }

    /// saveCatalogExercise(): add a template as a new exercise, or link it to a confirmed existing one.
    @discardableResult
    mutating func saveCatalogExercise(_ catalogId: String, existingId: String?, confirmed: Bool, workoutId: String?, _ clock: Clock) throws -> String {
        guard let entry = Catalog.entry(catalogId) else { throw fail("Unknown catalog exercise.") }
        let matches = Catalog.matches(entry, exercises)
        var target: String
        if let existingId {
            guard let i = index(exercises, existingId, \.id), confirmed else { throw fail("Confirm the existing exercise before linking metadata.") }
            if let linked = exercises[i].catalogId, linked != catalogId { throw fail("This exercise already has different catalog metadata.") }
            if exercises.contains(where: { $0.id != existingId && $0.catalogId == catalogId }) { throw fail("This template is already linked to another exercise.") }
            exercises[i].catalogId = catalogId
            target = existingId
        } else {
            guard matches.isEmpty else { throw fail("Possible saved matches exist. Review and link an existing exercise instead.") }
            target = IDs.make()
            exercises.append(ExerciseRecord(id: target, name: entry.name, defaultPrescriptionText: "", sortOrder: Double(clock.now),
                                            catalogId: catalogId, muscleIds: entry.info.flatMap { $0.muscleIds.isEmpty ? nil : $0.muscleIds },
                                            trackedMetrics: catalogId == "Plank" ? TrackedMetrics(reps: false, weight: false, duration: true) : entry.info?.metrics,
                                            createdAt: clock.now, updatedAt: clock.now))
        }
        if let workoutId { try setMembership(workoutId: workoutId, exerciseId: target, included: true) }
        return target
    }

    /// Gives an exercise the pictures and instructions of a library exercise. Everything else stays.
    mutating func linkCatalog(exercise id: String, to catalogId: String, _ clock: Clock) throws {
        guard let i = index(exercises, id, \.id), Catalog.entry(catalogId) != nil else { throw fail("Unknown exercise.") }
        if let other = exercises.first(where: { $0.id != id && $0.catalogId == catalogId }) {
            throw fail("\(other.name) already uses this library exercise.")
        }
        exercises[i].catalogId = catalogId
        exercises[i].updatedAt = clock.now
    }

    // MARK: Sets (sets.ts)

    /// saveSet(). `localTime` ("YYYY-MM-DDTHH:mm") backfills; `performedAtMs` sets an exact time.
    @discardableResult
    mutating func saveSet(_ draft: SetDraft, _ clock: Clock) throws -> SetRecord {
        if let d = draft.durationSeconds, !(1...604_800).contains(d) { throw fail("Duration must be whole seconds from 1 to 604,800.") }
        let minReps = draft.durationSeconds == nil ? 1 : 0
        guard draft.reps.wholeMatch(of: /[0-9]+/) != nil, let reps = Int(draft.reps), reps >= minReps, reps <= 10_000 else {
            throw fail("Use 1 to 10,000 repetitions, or zero for a duration-only set.")
        }
        let weight = draft.weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard Units.isStoredWeight(weight), draft.repeatFromSetId != nil || Units.isWeight(weight) else {
            throw fail("Enter a weight from 0 to 1,000,000, with up to four decimal places.")
        }
        guard draft.notes.utf16.count <= 5000 else { throw fail("Notes must be 5,000 characters or fewer.") }

        var at = draft.performedAtMs ?? clock.now
        if let local = draft.localTime { at = try HistoricalTime.wallTime(local, in: clock.zone) }
        func stamp(_ ms: Int64) -> (String, Int) {
            let offset = Dates.offsetMinutes(at: ms, in: clock.zone)
            return (Dates.recordedLocalDate(ms: ms, offsetMinutes: offset), offset)
        }
        guard let exercise = exercise(draft.exerciseId), exercise.archivedAt == nil else {
            throw fail("This exercise is missing or archived. Restore it before logging.")
        }
        if let workoutId = draft.workoutId {
            guard let w = workout(workoutId), w.archivedAt == nil else { throw fail("This workout is missing or archived. Restore it before logging.") }
        }
        if let sourceId = draft.repeatFromSetId {
            guard let source = set(sourceId), source.exerciseId == draft.exerciseId, source.id != draft.id else {
                throw fail("The original set is no longer available. Reopen the repeat draft.")
            }
            if !Units.isWeight(weight), weight != source.weightValue || draft.unit != source.weightUnit {
                throw fail("Changed weights support up to four decimal places.")
            }
            if draft.localTime == nil {
                while sets.contains(where: { $0.exerciseId == draft.exerciseId && $0.performedAtMs == at }) { at += 1 }
            }
        }
        if let existing = set(draft.id) { return existing }   // a retry of the same draft

        let (day, offset) = stamp(at)
        var record = SetRecord(id: draft.id, exerciseId: draft.exerciseId, workoutId: draft.workoutId, sessionId: nil, reps: reps,
                               weightValue: weight, weightUnit: draft.unit, performedAtMs: at, performedLocalDate: day,
                               timeZoneOffsetMinutes: offset, timeZone: clock.zone.identifier,
                               notes: draft.notes.trimmingCharacters(in: .whitespacesAndNewlines),
                               copiedFromSetId: draft.repeatFromSetId, durationSeconds: draft.durationSeconds,
                               createdAt: clock.now, updatedAt: clock.now)
        if let i = sessions.firstIndex(where: { $0.status == "running" }) {
            let running = sessions[i]
            if running.activityTypeId == Vocabulary.defaultActivityId, running.pausedAtMs == nil, at >= running.startedAtMs,
               at <= clock.now || draft.localTime == nil {
                record.sessionId = running.id
                if at >= (running.lastSetAtMs ?? running.startedAtMs) {
                    sessions[i].lastSetAtMs = at
                    sessions[i].lastSetElapsedMs = ((running.pausedDurationMs ?? 0) == 0 || at >= running.updatedAt)
                        ? SessionMath.elapsed(running, at: at) : nil
                }
            }
        }
        sets.append(record)
        var p = preferences
        let seconds = exercise.restSeconds ?? p.restSeconds ?? 120
        let ends = at + Int64(seconds) * 1000
        let live = draft.localTime == nil && draft.performedAtMs == nil
        let newest = at >= (p.restTimer?.startedAtMs ?? 0)
        if live || (newest && at <= clock.now && ends > clock.now) {
            p.restTimer = seconds > 0 ? RestTimer(setId: record.id, startedAtMs: at, endsAtMs: ends) : nil
            p.updatedAt = clock.now
            preferences = p
        }
        return record
    }

    mutating func cancelRestTimer(endsAtMs: Int64, setId: String? = nil) {
        guard var p = settings.first, let timer = p.restTimer, timer.endsAtMs == endsAtMs, setId == nil || timer.setId == setId else { return }
        p.restTimer = nil
        settings = [p]
    }

    @discardableResult
    mutating func repeatSet(_ sourceId: String, id: String, workoutId: String?, _ clock: Clock) throws -> SetRecord {
        guard let source = set(sourceId) else { throw fail("The original set is no longer available.") }
        return try saveSet(SetDraft(id: id, exerciseId: source.exerciseId, workoutId: workoutId, reps: String(source.reps),
                                    weight: source.weightValue, unit: source.weightUnit, notes: "", repeatFromSetId: source.id,
                                    durationSeconds: source.durationSeconds), clock)
    }

    /// editSet(). `localTime` is "YYYY-MM-DDTHH:mm[:ss]"; `offsetMinutes` is east-positive.
    mutating func editSet(_ id: String, reps: String, weight: String, unit: WeightUnit, notes: String, localTime: String,
                          offsetMinutes: Int, durationSeconds: Int?, expected: SetRecord, _ clock: Clock) throws {
        guard let i = index(sets, id, \.id), sets[i] == expected else { throw fail("This set changed or was deleted. Close and reopen the editor.") }
        let original = sets[i]
        let duration = durationSeconds ?? original.durationSeconds
        if let duration, !(1...604_800).contains(duration) { throw fail("Use a duration from 1 to 604,800 seconds.") }
        guard reps.wholeMatch(of: /[0-9]+/) != nil, let r = Int(reps), r >= (duration == nil ? 1 : 0), r <= 10_000 else {
            throw fail("Use 1 to 10,000 repetitions, or zero for a duration-only set.")
        }
        let w = weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard Units.isStoredWeight(w), Units.isWeight(w) || (w == original.weightValue && unit == original.weightUnit) else {
            throw fail("Use a valid weight with up to four decimal places, or keep the original value.")
        }
        guard notes.utf16.count <= 5000 else { throw fail("Notes must be 5,000 characters or fewer.") }
        guard localTime.wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\d(:\d\d)?/) != nil else { throw fail("Choose a valid date and time.") }
        let local = localTime.count == 16 ? localTime + ":00" : localTime
        let time = try HistoricalTime.parse(local, offsetMinutes: offsetMinutes)
        let unchanged = local == HistoricalTime.recorded(ms: original.performedAtMs, offsetMinutes: original.timeZoneOffsetMinutes)
            && offsetMinutes == -original.timeZoneOffsetMinutes
        var updated = original
        updated.reps = r; updated.weightValue = w; updated.weightUnit = unit; updated.notes = notes
        updated.durationSeconds = duration
        if !unchanged {
            updated.performedAtMs = time.performedAtMs; updated.performedLocalDate = time.performedLocalDate
            updated.timeZoneOffsetMinutes = time.timeZoneOffsetMinutes; updated.timeZone = time.timeZone
        }
        if var source = original.csvSource {
            source.originalOffsetMinutes = source.originalOffsetMinutes ?? -original.timeZoneOffsetMinutes
            updated.csvSource = source
        }
        updated.updatedAt = clock.now
        sets[i] = updated
    }

    mutating func deleteSet(_ id: String, expected: SetRecord) throws {
        guard let i = index(sets, id, \.id), sets[i] == expected else { throw fail("This set changed or was deleted. Close and reopen the editor.") }
        // Keep import receipts as tombstones, so a re-import cannot bring the set back.
        for j in importRecords.indices where importRecords[j].setId == id { importRecords[j].decision = "deleted" }
        sets.remove(at: i)
    }

    // MARK: Sessions (sessions.ts)

    @discardableResult
    mutating func startSession(id: String, activityTypeId: String, _ clock: Clock) throws -> String {
        guard Vocabulary.activity(id: activityTypeId) != nil else { throw fail("Choose a supported activity.") }
        if session(id) != nil { return id }
        if let running = runningSession { return running.id }
        sessions.append(SessionRecord(id: id, activityTypeId: activityTypeId, source: "timer", status: "running",
                                      startedAtMs: clock.now, endedAtMs: nil, startedLocalDate: clock.today,
                                      timeZoneOffsetMinutes: clock.offset, endedOffsetMinutes: nil, notes: "", runningKey: "active",
                                      createdAt: clock.now, updatedAt: clock.now))
        return id
    }

    mutating func setSessionPaused(_ id: String, paused: Bool, _ clock: Clock) throws {
        guard let i = index(sessions, id, \.id), sessions[i].status == "running" else { throw fail("This session is no longer active.") }
        let s = sessions[i]
        if paused == (s.pausedAtMs != nil) { return }
        guard clock.now >= (s.pausedAtMs ?? s.startedAtMs) else { throw fail("Check the device clock before continuing.") }
        if paused { sessions[i].pausedAtMs = clock.now }
        else {
            sessions[i].pausedDurationMs = (s.pausedDurationMs ?? 0) + clock.now - s.pausedAtMs!
            sessions[i].pausedAtMs = nil
        }
        sessions[i].updatedAt = clock.now
    }

    @discardableResult
    mutating func finishSession(_ id: String, _ clock: Clock) throws -> String {
        guard let i = index(sessions, id, \.id) else { throw fail("This session was discarded or deleted.") }
        var s = sessions[i]
        if s.status == "completed" { return id }
        guard clock.now >= (s.pausedAtMs ?? s.startedAtMs) else { throw fail("The clock is before the session start. Check the device time.") }
        let paused = (s.pausedDurationMs ?? 0) + (s.pausedAtMs.map { clock.now - $0 } ?? 0)
        s.runningKey = nil; s.pausedAtMs = nil
        s.pausedDurationMs = paused == 0 ? nil : paused
        s.status = "completed"; s.endedAtMs = clock.now; s.endedOffsetMinutes = clock.offset; s.updatedAt = clock.now
        sessions[i] = s
        if var p = settings.first { p.restTimer = nil; settings = [p] }
        return id
    }

    mutating func acknowledgeInactivity(_ id: String, period: Int64) {
        if let i = index(sessions, id, \.id), sessions[i].status == "running" { sessions[i].inactivityAcknowledgedAtMs = period }
    }

    /// finishForgottenSession(): ends the session at its last set.
    @discardableResult
    mutating func finishForgottenSession(_ id: String, expectedPeriod: Int64, _ clock: Clock) throws -> String {
        guard let i = index(sessions, id, \.id) else { throw fail("This workout is no longer available.") }
        var s = sessions[i]
        if s.status == "completed" { return id }
        guard WorkoutFlow.inactivityPeriod(s, sets) == expectedPeriod else { throw fail("A newer set was saved. Review the workout before finishing.") }
        let last = WorkoutFlow.lastSessionSet(s, sets)
        let end = max(s.startedAtMs, last?.performedAtMs ?? s.startedAtMs)
        guard end <= clock.now else { throw fail("Check the device clock before finishing.") }
        var elapsed = end - s.startedAtMs
        if last != nil, s.lastSetAtMs == end, let checkpoint = s.lastSetElapsedMs { elapsed = checkpoint }
        else if last != nil, let paused = s.pausedDurationMs, paused != 0 {
            guard end >= s.updatedAt else {
                throw fail("This older timer has pauses without a last-set checkpoint. Finish it from Sessions and review its end time.")
            }
            elapsed -= paused
        }
        s.runningKey = nil; s.pausedAtMs = nil
        s.status = "completed"; s.endedAtMs = end; s.endedOffsetMinutes = Dates.offsetMinutes(at: end, in: clock.zone)
        s.pausedDurationMs = max(0, end - s.startedAtMs - elapsed); s.updatedAt = clock.now
        sessions[i] = s
        if var p = settings.first { p.restTimer = nil; settings = [p] }
        return id
    }

    struct SessionDraft: Sendable {
        var activityTypeId: String
        var start: String          // "YYYY-MM-DDTHH:mm:ss"
        var end: String
        var startOffset: Int       // east-positive minutes
        var endOffset: Int
        var notes: String
    }

    private func draftValues(_ d: SessionDraft, _ clock: Clock) throws -> (HistoricalTime, HistoricalTime) {
        guard Vocabulary.activity(id: d.activityTypeId) != nil else { throw fail("Choose a supported activity.") }
        guard d.notes.utf16.count <= 5000 else { throw fail("Notes must be 5,000 characters or fewer.") }
        let start = try HistoricalTime.parse(d.start, offsetMinutes: d.startOffset)
        let end = try HistoricalTime.parse(d.end, offsetMinutes: d.endOffset)
        guard end.performedAtMs >= start.performedAtMs else { throw fail("End must be at or after the start.") }
        guard end.performedAtMs <= clock.now else { throw fail("A completed session cannot end in the future.") }
        return (start, end)
    }

    @discardableResult
    mutating func saveManualSession(id: String, _ draft: SessionDraft, _ clock: Clock) throws -> String {
        if session(id) != nil { return id }
        let (start, end) = try draftValues(draft, clock)
        sessions.append(SessionRecord(id: id, activityTypeId: draft.activityTypeId, source: "manual", status: "completed",
                                      startedAtMs: start.performedAtMs, endedAtMs: end.performedAtMs,
                                      startedLocalDate: start.performedLocalDate, timeZoneOffsetMinutes: start.timeZoneOffsetMinutes,
                                      endedOffsetMinutes: end.timeZoneOffsetMinutes, notes: draft.notes,
                                      createdAt: clock.now, updatedAt: clock.now))
        return id
    }

    mutating func editSession(_ id: String, _ draft: SessionDraft, expected: SessionRecord, _ clock: Clock) throws {
        guard let i = index(sessions, id, \.id), sessions[i].status == "completed", sessions[i] == expected else {
            throw fail("This session changed. Close and reopen the editor.")
        }
        let o = sessions[i]
        let (start, end) = try draftValues(draft, clock)
        var started = start.performedAtMs, ended = end.performedAtMs
        // Keep the stored milliseconds when the shown time did not change.
        if started / 1000 == o.startedAtMs / 1000, start.timeZoneOffsetMinutes == o.timeZoneOffsetMinutes { started = o.startedAtMs }
        if let oe = o.endedAtMs, ended / 1000 == oe / 1000, end.timeZoneOffsetMinutes == o.endedOffsetMinutes { ended = oe }
        guard ended >= started else { throw fail("End must be at or after the start.") }
        sessions[i].activityTypeId = draft.activityTypeId
        sessions[i].startedAtMs = started; sessions[i].endedAtMs = ended
        sessions[i].startedLocalDate = start.performedLocalDate
        sessions[i].timeZoneOffsetMinutes = start.timeZoneOffsetMinutes
        sessions[i].endedOffsetMinutes = end.timeZoneOffsetMinutes
        sessions[i].notes = draft.notes
        sessions[i].updatedAt = clock.now
    }

    /// deleteSession(): detaches its sets; never deletes set logs.
    mutating func deleteSession(_ id: String, expected: SessionRecord) throws {
        guard let i = index(sessions, id, \.id), sessions[i] == expected else { throw fail("This session changed. Reopen it before deleting.") }
        for j in sets.indices where sets[j].sessionId == id { sets[j].sessionId = nil }
        sessions.remove(at: i)
    }
}

enum ListKey {
    static func make(_ workoutId: String?) -> String { workoutId.map { "workout:\($0)" } ?? "library" }
}

// MARK: Body (body.ts)

extension BackupData {
    @discardableResult
    mutating func createMuscle(id: String, name: String, _ clock: Clock) throws -> String {
        if customMuscles.contains(where: { $0.id == id }) { return id }
        let clean = name.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf16.count <= 60 else { throw StoreError(message: "Enter a muscle name of 1–60 characters.") }
        if Anatomy.allMuscles(customMuscles).contains(where: { Vocabulary.muscleNameKey($0.name) == Vocabulary.muscleNameKey(clean) }) {
            throw StoreError(message: "A muscle with this name already exists.")
        }
        customMuscles.append(CustomMuscleRecord(id: id, name: clean, createdAt: clock.now, updatedAt: clock.now))
        return id
    }

    /// assignMuscle(): which exercises train one muscle.
    mutating func assignMuscle(_ muscleId: String, exerciseIds: [String], expected: [String]) throws {
        guard Anatomy.allMuscles(customMuscles).contains(where: { $0.id == muscleId }) else { throw StoreError(message: "This muscle no longer exists.") }
        let current = exercises.filter { $0.muscleIds?.contains(muscleId) == true }.map(\.id).sorted()
        guard current == expected.sorted() else { throw StoreError(message: "Assignments changed. Close and reopen this selector.") }
        let selected = Set(exerciseIds)
        guard selected.allSatisfy({ id in exercises.contains { $0.id == id && ($0.archivedAt == nil || current.contains(id)) } }) else {
            throw StoreError(message: "An exercise is missing or archived. Reopen the selector.")
        }
        for i in exercises.indices {
            let had = exercises[i].muscleIds?.contains(muscleId) ?? false, has = selected.contains(exercises[i].id)
            if had != has {
                exercises[i].muscleIds = has ? (exercises[i].muscleIds ?? []) + [muscleId] : (exercises[i].muscleIds ?? []).filter { $0 != muscleId }
            }
        }
    }

    /// assignExerciseMuscles(): which muscles one exercise trains.
    mutating func assignExerciseMuscles(_ exerciseId: String, muscleIds: [String], expected: [String]) throws {
        guard let i = exercises.firstIndex(where: { $0.id == exerciseId }), exercises[i].archivedAt == nil else {
            throw StoreError(message: "This exercise is missing or archived.")
        }
        guard (exercises[i].muscleIds ?? []).sorted() == expected.sorted() else { throw StoreError(message: "Assignments changed. Close and reopen this selector.") }
        let known = Set(Anatomy.allMuscles(customMuscles).map(\.id))
        var seen = Set<String>()
        let selected = muscleIds.filter { seen.insert($0).inserted }
        guard selected.allSatisfy(known.contains) else { throw StoreError(message: "Choose existing muscles.") }
        exercises[i].muscleIds = selected
    }

    /// saveBodyWeight(): `localTime` is "YYYY-MM-DDTHH:mm[:ss]"; `expected` set when editing.
    mutating func saveBodyWeight(id: String, value: String, unit: WeightUnit, localTime: String, expected: BodyWeightRecord?, _ clock: Clock) throws {
        guard Anatomy.isBodyWeight(value) else { throw StoreError(message: "Enter a weight greater than zero and at most 2,000.") }
        let old = bodyWeights.first { $0.id == id }
        if old != nil, expected == nil { return }
        if let expected, old != expected { throw StoreError(message: "This entry changed. Reopen it.") }
        let local = localTime.count == 16 ? localTime + ":00" : localTime
        let offset: Int
        if let recorded = old?.timeZoneOffsetMinutes { offset = recorded }
        else { offset = Dates.offsetMinutes(at: try HistoricalTime.wallTime(local, in: clock.zone), in: clock.zone) }
        let time = try HistoricalTime.parse(local, offsetMinutes: -offset)
        guard time.performedAtMs <= clock.now else { throw StoreError(message: "Weight entries cannot be in the future.") }
        let record = BodyWeightRecord(id: id, value: value, unit: unit, measuredAtMs: time.performedAtMs, measuredLocalDate: time.performedLocalDate,
                                      timeZoneOffsetMinutes: time.timeZoneOffsetMinutes, createdAt: old?.createdAt ?? clock.now, updatedAt: clock.now)
        if let i = bodyWeights.firstIndex(where: { $0.id == id }) { bodyWeights[i] = record } else { bodyWeights.append(record) }
    }

    mutating func deleteBodyWeight(_ id: String, expected: BodyWeightRecord) throws {
        guard let i = bodyWeights.firstIndex(where: { $0.id == id }), bodyWeights[i] == expected else { throw StoreError(message: "This entry changed. Reopen it.") }
        bodyWeights.remove(at: i)
    }
}
