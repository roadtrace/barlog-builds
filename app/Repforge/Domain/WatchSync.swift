import Foundation

// The iPhone's half of the sync with the Garmin watch app: what the messages say, and how a set from the watch is
// saved. Own feature, not in the original app. The format is described in PROTOCOL.md of the watch project.
// Nothing here talks to a watch yet: sending and receiving over Bluetooth is a later stage.

/// Messages are dictionaries of strings, numbers and arrays, the only types a Garmin watch can receive.
enum WatchMessage {
    static let version = 1

    /// A weight (decimal text, up to 4 decimals) and reps. `g` is what the target adds to last time, such as "+2.5 kg".
    struct Lift: Codable, Equatable, Sendable {
        var w: String
        var r: Int
        var g: String?
    }

    struct Exercise: Codable, Equatable, Sendable {
        var id: String
        var name: String
        /// Seconds; 0 = no rest timer.
        var rest: Int
        /// Planned working sets, and how many of them are saved today.
        var sets: Int
        var done: Int
        /// One target per planned set; empty when there is nothing to suggest.
        var targets: [Lift]
        /// The newest set: filled in when there is no target.
        var last: Lift
        /// The first target of the next workout, once all sets are done; else "".
        var next: String
    }

    /// To the watch: a workout with today's targets.
    struct Workout: Codable, Equatable, Sendable {
        var v = WatchMessage.version
        var t = "workout"
        var id: String
        var name: String
        var unit: WeightUnit
        var step: String
        var day: String
        /// Exercises the watch cannot log yet: timed, or without weight or reps.
        var more: Int
        var exercises: [Exercise]
    }

    /// From the watch: one saved set. `at` is in Unix seconds.
    struct SavedSet: Codable, Equatable, Sendable {
        var id: String
        var workout: String
        var exercise: String
        var w: String
        var unit: WeightUnit
        var r: Int
        var at: Int64
    }

    /// To the watch: which sets it may forget (`ids`) and which could not be saved (`bad`).
    struct Saved: Codable, Equatable, Sendable {
        struct Problem: Codable, Equatable, Sendable {
            var id: String
            var why: String
        }
        var v = WatchMessage.version
        var t = "saved"
        var ids: [String] = []
        var bad: [Problem] = []
    }

    static func dictionary(_ message: some Encodable) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any] ?? [:]
    }

    static func decode<T: Decodable>(_ type: T.Type, _ value: Any) -> T? {
        guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// IDs of watch sets that were saved before. The watch sends a set again until it hears that it was saved, so without
/// this list a set that was deleted in the app in the meantime would come back. On this device only, not in backups.
struct WatchReceipts {
    static let key = "watch.receipts"
    static let limit = 1000
    var defaults = UserDefaults.standard

    private var ids: [String] { defaults.stringArray(forKey: Self.key) ?? [] }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    func add(_ id: String) {
        guard !contains(id) else { return }
        defaults.set(Array((ids + [id]).suffix(Self.limit)), forKey: Self.key)
    }
}

/// Handles the watch's "sets" message: saves each set once and says what happened to it.
@MainActor
struct WatchInbox {
    var receipts = WatchReceipts()
    var save: @MainActor (WatchMessage.SavedSet) async throws -> Void

    /// nil when this is not a "sets" message of a known version.
    func reply(to message: [String: Any]) async -> WatchMessage.Saved? {
        guard (message["v"] as? NSNumber)?.intValue == WatchMessage.version, message["t"] as? String == "sets",
              let rows = message["sets"] as? [Any] else { return nil }
        var reply = WatchMessage.Saved()
        for row in rows {
            // Read one by one: an unreadable set must not hold back the others.
            guard let set = WatchMessage.decode(WatchMessage.SavedSet.self, row) else {
                if let id = (row as? [String: Any])?["id"] as? String {
                    reply.bad.append(.init(id: id, why: "This set could not be read."))
                }
                continue
            }
            if !receipts.contains(set.id) {
                do {
                    try await save(set)
                } catch {
                    reply.bad.append(.init(id: set.id, why: error.localizedDescription))
                    continue
                }
                // Only after the save. The other way round, a crash in between would lose the set.
                receipts.add(set.id)
            }
            reply.ids.append(set.id)
        }
        return reply
    }
}

extension BackupData {
    // MARK: Watch

    /// Saves a set from the watch with the time it was done. The same ID is never saved twice.
    @discardableResult
    mutating func saveWatchSet(_ set: WatchMessage.SavedSet, _ clock: Clock) throws -> SetRecord {
        // 2001 to 2286: outside it, the watch's clock or the message is wrong.
        guard (1_000_000_000..<10_000_000_000).contains(set.at) else { throw StoreError(message: "This set has no valid time.") }
        // The set is kept without its workout when that was archived or deleted meanwhile.
        let workoutId = workout(set.workout).flatMap { $0.archivedAt == nil ? $0.id : nil }
        let record = try saveSet(SetDraft(id: set.id, exerciseId: set.exercise, workoutId: workoutId, reps: String(set.r), weight: set.w,
                                          unit: set.unit, notes: "", performedAtMs: min(set.at * 1000, clock.now)), clock)
        // The watch counts down and buzzes itself. A phone timer would alert a second time.
        if preferences.restTimer?.setId == record.id { preferences.restTimer = nil }
        return record
    }

    /// The workout as the watch shows it, with the same targets as the app. nil when it is missing or archived.
    func watchWorkout(_ id: String, _ clock: Clock, targets: Bool = NextTarget.enabled, step: Double? = nil,
                      defaultNote: String = NextTarget.defaultNote) -> WatchMessage.Workout? {
        guard let workout = workout(id), workout.archivedAt == nil else { return nil }
        let step = step ?? NextTarget.step(preferences.unit)
        var rows: [WatchMessage.Exercise] = []
        var more = 0
        for member in members(of: id) {
            guard let exercise = exercise(member.exerciseId), exercise.archivedAt == nil else { continue }
            let note = NextTarget.plannedNote(member.prescriptionText, fallback: defaultNote)
            let tracked = exercise.trackedMetrics ?? TrackedMetrics(reps: true, weight: true, duration: false)
            guard tracked.reps, tracked.weight, !tracked.duration, let plan = NextTarget.parse(note) else { more += 1; continue }
            rows.append(watchExercise(exercise, note: note, plan: plan, clock, targets: targets, step: step))
        }
        return WatchMessage.Workout(id: id, name: workout.name, unit: preferences.unit, step: Units.numberString(step),
                                    day: clock.today, more: more, exercises: rows)
    }

    private func watchExercise(_ exercise: ExerciseRecord, note: String, plan: NextTarget.Plan, _ clock: Clock,
                               targets: Bool, step: Double) -> WatchMessage.Exercise {
        let unit = preferences.unit, today = clock.today
        let own = sets.filter { $0.exerciseId == exercise.id && $0.reps > 0 }.sorted(by: Progress.ordered)
        func outcome(_ sets: [SetRecord], _ day: String) -> NextTarget.Outcome? {
            NextTarget.outcome(note: note, sets: sets, today: day, unit: unit, step: step)
        }
        /// Imported weights can have more decimals than a new set may have.
        func weight(_ value: String) -> String { Units.numberString(Units.rounded(Double(value) ?? 0, places: 4)) }

        let last = own.last.map { WatchMessage.Lift(w: weight(Units.convert($0.weightValue, from: $0.weightUnit, to: unit)), r: $0.reps) }
        var row = WatchMessage.Exercise(id: exercise.id, name: exercise.name, rest: exercise.restSeconds ?? preferences.restSeconds ?? 120,
                                        sets: plan.sets, done: own.count(where: { $0.performedLocalDate == today }), targets: [],
                                        last: last ?? WatchMessage.Lift(w: "0", r: plan.low), next: "")
        guard targets else { return row }

        switch outcome(own, today) {
        case .next(let target)?: row.done = target.set - 1
        case .done(let finish)?:
            row.done = finish.of + finish.extra
            if case .next(let later)? = outcome(own, "9999-12-31") { row.next = later.headline }
        case nil: return row
        }
        // Every set's target, as if today's sets were not done yet: reach each target and ask for the one after it.
        var played = own.filter { $0.performedLocalDate < today }
        while row.targets.count < plan.sets, case .next(let target)? = outcome(played, today) {
            let lift = WatchMessage.Lift(w: weight(target.weight), r: target.reps, g: target.gain)
            row.targets.append(lift)
            played.append(SetRecord(id: "target-\(row.targets.count)", exerciseId: exercise.id, reps: lift.r, weightValue: target.weight,
                                    weightUnit: unit, performedAtMs: clock.now + Int64(row.targets.count), performedLocalDate: today,
                                    timeZoneOffsetMinutes: clock.offset, notes: "", createdAt: clock.now, updatedAt: clock.now))
        }
        return row
    }
}
