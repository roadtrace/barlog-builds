import Foundation

/// "Next target": what to lift for the next set, from the exercise's note in the workout ("2 x 8-12reps")
/// and the sets of the last earlier day. Own feature, not in the original app.
/// - Only sets at that day's heaviest weight count, so warm-ups are ignored.
/// - Every planned set reached the top of the range: one weight step up, reps back to the bottom.
/// - Otherwise: same weight, one more rep per set, never above the top.
/// - Without weight: one more rep per set, no upper limit.
enum NextTarget {
    struct Plan: Equatable { var sets: Int; var low: Int; var high: Int }

    struct Target: Equatable {
        var set: Int
        var of: Int
        /// In `unit`; "0" when the exercise has no weight.
        var weight: String
        var unit: WeightUnit
        var reps: Int
        /// The sets of last time this target is based on, such as "55 lb × 12, 12".
        var last: String

        var text: String {
            weight == "0" ? "Set \(set) of \(of): \(reps) reps"
                : "Set \(set) of \(of): \(Units.display(weight, from: unit, to: unit)) \(unit.rawValue) × \(reps)"
        }
    }

    enum Outcome: Equatable { case next(Target), done }

    // MARK: Settings (on this device only, not part of backups)

    static let enabledKey = "nextTarget.enabled"
    static let stepLbKey = "nextTarget.stepLb"
    static let stepKgKey = "nextTarget.stepKg"
    static let defaultStepLb = 5.0
    static let defaultStepKg = 2.5
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static func step(_ unit: WeightUnit) -> Double {
        let stored = UserDefaults.standard.object(forKey: unit == .lb ? stepLbKey : stepKgKey) as? Double
        return stored ?? (unit == .lb ? defaultStepLb : defaultStepKg)
    }

    // MARK: Rules

    /// Reads "2 x 8-12reps", "3x10" and "3 sets of 8-12". Other text, times ("3x30s") and weights ("3x10kg") give nil.
    static func parse(_ text: String) -> Plan? {
        let clean = text.lowercased()
            .replacingOccurrences(of: "×", with: "x")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: " to ", with: "-")
        let pattern = /(?:^|[^0-9.\-])([0-9]{1,2})\s*(?:x|sets?(?:\s+of)?)\s*([0-9]{1,3})(?:\s*-\s*([0-9]{1,3}))?(?![0-9]|\s*-|\.[0-9]|\s*(?:kg|lb|min|sec|s(?![a-z])))/
        guard let match = clean.firstMatch(of: pattern),
              let sets = Int(match.output.1), let low = Int(match.output.2) else { return nil }
        let high = match.output.3.flatMap { Int($0) } ?? low
        guard (1...20).contains(sets), low >= 1, high >= low else { return nil }
        return Plan(sets: sets, low: low, high: high)
    }

    /// The next multiple of `step` that is at least half a step heavier: 55 -> 60, 55.12 -> 60, 59.5 -> 65.
    static func stepUp(_ weight: Double, step: Double) -> Double {
        ((weight + step / 2) / step - 1e-6).rounded(.up) * step
    }

    /// `sets` are the exercise's sets in any order. nil = no target to show.
    static func outcome(note: String, sets: [SetRecord], today: String, unit: WeightUnit, step: Double,
                        usesWeight: Bool = true) -> Outcome? {
        guard let plan = parse(note) else { return nil }
        let counted = sets.filter { $0.reps > 0 }.sorted(by: Progress.ordered)
        guard let lastDay = counted.map(\.performedLocalDate).filter({ $0 < today }).max() else { return nil }

        func kg(_ s: SetRecord) -> Double { usesWeight ? Progress.kg(s) : 0 }
        // Imported weights carry rounding differences between kg and lb.
        let tolerance = 0.02
        let lastSets = counted.filter { $0.performedLocalDate == lastDay }
        let heaviest = lastSets.map { kg($0) }.max() ?? 0
        let top = lastSets.filter { kg($0) >= heaviest - tolerance }
        guard let first = top.first else { return nil }

        let lastWeight = heaviest > 0 ? Units.convert(first.weightValue, from: first.weightUnit, to: unit) : "0"
        let goesUp = heaviest > 0 && top.count >= plan.sets && top.prefix(plan.sets).allSatisfy { $0.reps >= plan.high }
        let weight = goesUp
            ? Units.numberString(Units.rounded(stepUp(Double(lastWeight) ?? 0, step: step), places: 4)) : lastWeight

        let targetKg = (Double(weight) ?? 0) * (unit == .lb ? Units.kilogramsPerPound : 1)
        let doneToday = counted.filter { $0.performedLocalDate == today && kg($0) >= targetKg - tolerance }.count
        guard doneToday < plan.sets else { return .done }

        let reps: Int
        if goesUp || doneToday >= top.count {
            reps = plan.low
        } else if heaviest > 0 {
            reps = min(top[doneToday].reps + 1, plan.high)
        } else {
            reps = top[doneToday].reps + 1
        }
        let lastReps = top.map { String($0.reps) }.joined(separator: ", ")
        let last = heaviest > 0 ? "\(Units.display(lastWeight, from: unit, to: unit)) \(unit.rawValue) × \(lastReps)" : "\(lastReps) reps"
        return .next(Target(set: doneToday + 1, of: plan.sets, weight: weight, unit: unit, reps: reps, last: last))
    }
}

extension BackupData {
    /// The target for this exercise with the user's settings; nil when it is off or there is nothing to suggest.
    /// The note comes from the workout; outside a workout, from the exercise's own default note.
    func nextTarget(exerciseId: String, workoutId: String?, unit: WeightUnit) -> NextTarget.Outcome? {
        guard NextTarget.enabled, let record = self.exercise(exerciseId), record.trackedMetrics?.reps != false else { return nil }
        let member = workoutExercises.first(where: { $0.workoutId == workoutId && $0.exerciseId == exerciseId })
        let note = workoutId == nil ? record.defaultPrescriptionText : (member?.prescriptionText ?? "")
        guard !note.isEmpty else { return nil }
        return NextTarget.outcome(note: note, sets: sets.filter { $0.exerciseId == exerciseId },
                                  today: Dates.localDate(ms: Dates.now()), unit: unit, step: NextTarget.step(unit),
                                  usesWeight: record.trackedMetrics?.weight != false)
    }
}
