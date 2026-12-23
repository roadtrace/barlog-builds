import Foundation

/// "Next target": what to lift for the next set, from the exercise's note in the workout ("2 x 8-12reps")
/// and the sets of the last earlier day. Own feature, not in the original app.
/// - Last time's working sets are its heaviest planned number of sets, at 80% or more of the day's heaviest weight,
///   so warm-ups are ignored. Each one gets its own target: the second set may be heavier (or lighter) than the first.
/// - A set that reached the top of the reps goes up one weight step, reps back to the bottom. Sets with the same
///   weight go up together, only when all of them reached the top.
/// - Otherwise: same weight, one more rep, never above the top.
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
        /// What this set adds to last time, such as "+2.5 kg" or "+1 rep"; nil when it adds nothing.
        var gain: String?
        /// One short, true line for the user.
        var message: String

        var headline: String {
            weight == "0" ? "\(reps) reps" : "\(Units.display(weight, from: unit, to: unit)) \(unit.rawValue) × \(reps)"
        }
    }

    /// All planned sets are saved. `met` is true when every one reached its target; `extra` counts sets beyond the plan.
    struct Finish: Equatable { var of: Int; var met: Bool; var message: String; var extra = 0 }

    enum Outcome: Equatable { case next(Target), done(Finish) }

    // MARK: Settings (on this device only, not part of backups)

    static let enabledKey = "nextTarget.enabled"
    static let stepLbKey = "nextTarget.stepLb"
    static let stepKgKey = "nextTarget.stepKg"
    static let defaultStepLb = 5.0
    static let defaultStepKg = 2.5
    static let setsKey = "nextTarget.sets"
    static let repsKey = "nextTarget.reps"
    /// The user trains with 2 working sets (2026-12-23); used when an exercise has no readable note.
    static let defaultSets = 2
    static let defaultReps = "8-12"
    static let repRanges = ["5-8", "6-10", "8-12", "10-15", "12-20"]
    static var defaultNote: String {
        let sets = UserDefaults.standard.object(forKey: setsKey) as? Int ?? defaultSets
        return "\(sets) x \(UserDefaults.standard.string(forKey: repsKey) ?? defaultReps)"
    }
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

    /// A note with sets and reps wins. An empty note, or one with other text ("Keep elbows in"), gets the default.
    static func plannedNote(_ written: String, fallback: String) -> String {
        parse(written) == nil ? fallback : written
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
        func sameWeight(_ a: SetRecord, _ b: SetRecord) -> Bool { abs(kg(a) - kg(b)) <= tolerance }

        let lastSets = counted.filter { $0.performedLocalDate == lastDay }
        let heaviest = lastSets.map { kg($0) }.max() ?? 0
        // The heaviest sets, the earlier one first when equal; then back in the order they were done.
        let working = lastSets.filter { kg($0) >= heaviest * 0.8 }
            .sorted { sameWeight($0, $1) ? Progress.ordered($0, $1) : kg($0) > kg($1) }
            .prefix(plan.sets).sorted(by: Progress.ordered)
        guard let lastWorking = working.last else { return nil }

        let slots: [Slot] = (0..<plan.sets).map { index in
            let source = index < working.count ? working[index] : lastWorking
            let weight = kg(source) > 0 ? Units.convert(source.weightValue, from: source.weightUnit, to: unit) : "0"
            let isWeighted = heaviest > 0
            // A set that was not done last time: the last working weight, bottom reps.
            guard index < working.count else { return Slot(weight: weight, reps: plan.low, before: nil, gain: nil, up: false) }
            let up = isWeighted && working.count == plan.sets
                && working.filter { sameWeight($0, source) }.allSatisfy { $0.reps >= plan.high }
            if up {
                let last = Double(weight) ?? 0
                let heavier = Units.rounded(stepUp(last, step: step), places: 4)
                return Slot(weight: Units.numberString(heavier), reps: plan.low, before: source.reps,
                            gain: "+\(Units.numberString(Units.rounded(heavier - last, places: 2))) \(unit.rawValue)", up: true)
            }
            let reps = isWeighted ? min(source.reps + 1, plan.high) : source.reps + 1
            return Slot(weight: weight, reps: reps, before: source.reps,
                        gain: reps > source.reps ? "+\(reps - source.reps) rep" : nil, up: false)
        }

        func slotKg(_ slot: Slot) -> Double { (Double(slot.weight) ?? 0) * (unit == .lb ? Units.kilogramsPerPound : 1) }
        // Today's working sets: anything from the lightest target up. Lighter sets are warm-ups.
        let lightest = slots.map { slotKg($0) }.min() ?? 0
        let doneToday = counted.filter { $0.performedLocalDate == today && kg($0) >= lightest - tolerance }
        func met(_ index: Int) -> Bool {
            doneToday[index].reps >= slots[index].reps && kg(doneToday[index]) >= slotKg(slots[index]) - tolerance
        }

        if doneToday.count >= plan.sets {
            // The same rules, seen from a later day: today's sets become "last time".
            var message = "See you next time."
            if case .next(let later)? = outcome(note: note, sets: sets, today: "9999-12-31", unit: unit, step: step, usesWeight: usesWeight) {
                message = "Next time, aim for \(later.headline)."
            }
            return .done(Finish(of: plan.sets, met: (0..<plan.sets).allSatisfy { met($0) }, message: message,
                                extra: doneToday.count - plan.sets))
        }

        let index = doneToday.count
        let slot = slots[index]
        let message: String
        if index > 0 {
            message = met(index - 1) ? "\(ordinal(index)) done. \(count(plan.sets - index)) to go."
                : "Set saved. Go for \(slot.reps) on this one."
        } else if slot.up, let before = slot.before {
            message = slots.allSatisfy { $0.up } ? "You hit the top on every set. Time to go up." : "You did \(before) last time. Time to go up."
        } else if let before = slot.before, slot.reps >= before {
            message = slot.reps > before ? "Last time you did \(before). Go for \(slot.reps)." : "Last time you did \(before). Do \(before) again."
        } else {
            message = "Go for \(slot.reps)."
        }
        return .next(Target(set: index + 1, of: plan.sets, weight: slot.weight, unit: unit, reps: slot.reps, gain: slot.gain, message: message))
    }

    /// The target of one planned set. `before` is last time's reps; nil when that set was not done.
    private struct Slot { var weight: String; var reps: Int; var before: Int?; var gain: String?; var up: Bool }

    private static func ordinal(_ n: Int) -> String {
        let words = ["First", "Second", "Third", "Fourth", "Fifth"]
        return n <= words.count ? "\(words[n - 1]) set" : "Set \(n)"
    }

    private static func count(_ n: Int) -> String {
        let words = ["One", "Two", "Three", "Four", "Five"]
        return n <= words.count ? words[n - 1] : String(n)
    }
}

extension BackupData {
    /// The target for this exercise with the user's settings; nil when it is off or there is nothing to suggest.
    /// The note comes from the workout; outside a workout, from the exercise's own default note.
    func nextTarget(exerciseId: String, workoutId: String?, unit: WeightUnit) -> NextTarget.Outcome? {
        guard NextTarget.enabled, let record = self.exercise(exerciseId), record.trackedMetrics?.reps != false else { return nil }
        let member = workoutExercises.first(where: { $0.workoutId == workoutId && $0.exerciseId == exerciseId })
        let note = workoutId == nil ? record.defaultPrescriptionText : (member?.prescriptionText ?? "")
        return NextTarget.outcome(note: NextTarget.plannedNote(note, fallback: NextTarget.defaultNote), sets: sets.filter { $0.exerciseId == exerciseId },
                                  today: Dates.localDate(ms: Dates.now()), unit: unit, step: NextTarget.step(unit),
                                  usesWeight: record.trackedMetrics?.weight != false)
    }
}
