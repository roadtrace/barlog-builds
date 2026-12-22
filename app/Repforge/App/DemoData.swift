import Foundation

/// Made-up records for screenshots and previews. Used only when the app starts with the
/// `-RepforgeDemo` launch argument; it then runs on an in-memory store and never touches saved data.
enum DemoData {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-RepforgeDemo") }

    static func backup(now: Int64 = Dates.now()) throws -> Backup {
        let clock = Clock(now: now, zone: .current)
        var d = BackupData.empty
        let day: Int64 = 86_400_000
        let push = try d.createWorkout(name: "Push", description: "Chest, shoulders and triceps", clock)
        let pull = try d.createWorkout(name: "Pull", description: "Back and biceps", clock)
        let legs = try d.createWorkout(name: "Legs", description: "", clock)
        let plan: [(String, String, [String], Double, String)] = [
            ("Bench Press", push, ["chest", "triceps"], 60, "3 x 8-12"),
            ("Shoulder Press", push, ["shoulders"], 30, "3x10"),
            ("Triceps Pushdown", push, ["triceps"], 25, "3 x 5-7"),
            ("Lat Pulldown", pull, ["back", "biceps"], 55, "4x10"),
            ("Seated Cable Row", pull, ["back"], 50, ""),
            ("Bicep Curl", pull, ["biceps"], 12, "3x12"),
            ("Squat", legs, ["quads", "glutes"], 80, "5x5"),
            ("Leg Press", legs, ["quads"], 120, ""),
        ]
        var ids: [(String, String, Double)] = []
        for (name, workout, muscles, weight, prescription) in plan {
            let id = try d.createExercise(name: name, prescription: prescription, workoutId: workout, clock)
            try d.assignExerciseMuscles(id, muscleIds: muscles, expected: [])
            ids.append((id, workout, weight))
        }
        // Three weeks of training: each workout every few days, three or four sets per exercise.
        var counter = 0
        for daysAgo in stride(from: 21, through: 1, by: -1) where daysAgo % 2 == 1 || daysAgo % 7 == 0 {
            let workout = [push, pull, legs][counter % 3]
            counter += 1
            var at = now - Int64(daysAgo) * day + 0   // same time of day as now
            let start = at
            for (exercise, w, base) in ids where w == workout {
                let progress = Double(21 - daysAgo) / 21
                for set in 0..<(counter % 2 == 0 ? 3 : 4) {
                    let weight = (base * (1 + 0.1 * progress) / 2.5).rounded() * 2.5
                    let reps = max(5, 10 - set - (counter % 3))
                    _ = try d.saveSet(SetDraft(id: IDs.make(), exerciseId: exercise, workoutId: workout, reps: String(reps),
                                               weight: Units.numberString(weight), unit: .kg, notes: set == 0 && daysAgo < 5 ? "Felt strong" : "",
                                               performedAtMs: at), clock)
                    at += 150_000
                }
            }
            let draft = BackupData.SessionDraft(activityTypeId: "strength-training",
                                                start: HistoricalTime.recorded(ms: start - 300_000, offsetMinutes: clock.offset),
                                                end: HistoricalTime.recorded(ms: at, offsetMinutes: clock.offset),
                                                startOffset: -clock.offset, endOffset: -clock.offset, notes: "")
            _ = try d.saveManualSession(id: IDs.make(), draft, clock)
        }
        let run = BackupData.SessionDraft(activityTypeId: "running",
                                          start: HistoricalTime.recorded(ms: now - 4 * day, offsetMinutes: clock.offset),
                                          end: HistoricalTime.recorded(ms: now - 4 * day + 1_800_000, offsetMinutes: clock.offset),
                                          startOffset: -clock.offset, endOffset: -clock.offset, notes: "Easy pace")
        _ = try d.saveManualSession(id: IDs.make(), run, clock)
        for (i, kg) in ["82.4", "82.1", "81.8", "81.5", "81.2"].enumerated() {
            let ms = now - Int64(28 - i * 7) * day
            try d.saveBodyWeight(id: IDs.make(), value: kg, unit: .kg, localTime: HistoricalTime.recorded(ms: ms, offsetMinutes: clock.offset),
                                 expected: nil, clock)
        }
        d.updatePreferences(clock) { p in
            p.restTimer = nil
            p.weightGoal = WeightGoal(value: "78", unit: .kg)
            p.profile = Profile(name: "Demo User", photo: nil)
        }
        try BackupValidator.validate(data: d)
        return Backup(format: BackupValidator.format, formatVersion: 10, schemaVersion: 10, appVersion: "demo",
                      exportedAt: Dates.isoTimestamp(now), data: d)
    }
}
