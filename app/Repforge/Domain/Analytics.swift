import Foundation

// Pure ports of src/domain/{sessions,workoutFlow,progress,today,streaks,body}.ts and src/catalog/catalog.ts.

enum SessionMath {
    static func elapsed(_ s: SessionRecord, at now: Int64) -> Int64 {
        max(0, (s.endedAtMs ?? s.pausedAtMs ?? now) - s.startedAtMs - (s.pausedDurationMs ?? 0))
    }

    /// sessionDuration(): "HH:MM" or "HH:MM:SS".
    static func duration(_ ms: Int64, seconds withSeconds: Bool = false) -> String {
        let total = max(0, ms) / 1000
        let base = String(format: "%02d:%02d", total / 3600, (total / 60) % 60)
        return withSeconds ? base + String(format: ":%02d", total % 60) : base
    }

    /// runningDuration(): "m:ss" below one hour, then "HH:MM:SS".
    static func running(_ ms: Int64) -> String {
        let total = max(0, ms) / 1000
        return total < 3600 ? String(format: "%d:%02d", total / 60, total % 60) : duration(ms, seconds: true)
    }
}

enum WorkoutFlow {
    static let inactivityMs: Int64 = 10 * 60 * 1000

    static func lastSessionSet(_ s: SessionRecord, _ sets: [SetRecord]) -> SetRecord? {
        sets.filter { $0.sessionId == s.id && $0.performedAtMs >= s.startedAtMs }.max { $0.performedAtMs < $1.performedAtMs }
    }

    static func inactivityPeriod(_ s: SessionRecord, _ sets: [SetRecord]) -> Int64 {
        lastSessionSet(s, sets)?.performedAtMs ?? s.startedAtMs
    }

    static func inactivityDue(_ s: SessionRecord, _ sets: [SetRecord], now: Int64) -> Bool {
        let period = inactivityPeriod(s, sets)
        return s.status == "running" && s.activityTypeId == Vocabulary.defaultActivityId && s.pausedAtMs == nil
            && s.inactivityAcknowledgedAtMs != period && now >= period + inactivityMs
    }

    struct Metrics: Equatable { var sets: Int; var reps: Int; var volume: Double; var weightPerRep: Double? }

    static func metrics(_ sets: [SetRecord]) -> Metrics {
        let reps = sets.reduce(0) { $0 + $1.reps }
        let volume = sets.reduce(0.0) { $0 + Double($1.reps) * Progress.kg($1) }
        return Metrics(sets: sets.count, reps: reps, volume: volume, weightPerRep: reps > 0 ? volume / Double(reps) : nil)
    }

    struct Delta { var amount: Double; var percent: Double? }

    static func delta(_ current: Double?, _ previous: Double?) -> Delta? {
        guard let current, let previous else { return nil }
        return Delta(amount: current - previous,
                     percent: previous == 0 ? (current == 0 ? 0 : nil) : (current - previous) / previous * 100)
    }

    struct Comparison { var current: Metrics; var previous: Metrics?; var previousDay: String? }

    /// exerciseComparisons(): each recorded day compared with the previous recorded day.
    static func comparisons(_ sets: [SetRecord]) -> [String: Comparison] {
        let groups = Dictionary(grouping: sets, by: \.performedLocalDate)
        let days = groups.keys.sorted()
        let all = days.map { metrics(groups[$0]!) }
        var result: [String: Comparison] = [:]
        for (i, day) in days.enumerated() {
            result[day] = Comparison(current: all[i], previous: i > 0 ? all[i - 1] : nil, previousDay: i > 0 ? days[i - 1] : nil)
        }
        return result
    }
}

enum Progress {
    static let epsilon = 1e-8
    static func kg(_ s: SetRecord) -> Double { (Double(s.weightValue) ?? 0) * (s.weightUnit == .lb ? Units.kilogramsPerPound : 1) }
    static func inUnit(_ kg: Double, _ unit: WeightUnit) -> Double { kg / (unit == .lb ? Units.kilogramsPerPound : 1) }

    /// progressNumber(): at most 2 decimals, with thousands separators.
    static func number(_ value: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US"); f.numberStyle = .decimal; f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: (value * 100).rounded() / 100)) ?? "0"
    }

    static func dayTimestamp(_ day: String) -> Int64 { Dates.dayNumber(day) * 86_400_000 + 43_200_000 }

    struct Day: Identifiable { var day: String; var at: Int64; var sets: Int; var reps: Int; var volume: Double; var weightPerRep: Double; var id: String { day } }
    struct Point: Identifiable { var day: String; var at: Int64; var value: Double; var sourceId: String; var reps: Int?; var weight: Double?; var id: String { sourceId } }
    struct RepRecord: Identifiable { var from: Int; var to: Int; var value: Double; var points: [Point]; var id: Int { from } }
    struct Summary { var sets: [SetRecord]; var days: [Day]; var setVolume: [Point]; var sessionVolume: [Point]; var repRecords: [RepRecord] }

    static func improvements(_ points: [Point]) -> [Point] {
        var result: [Point] = []
        for p in points where result.isEmpty || p.value > result[result.count - 1].value + epsilon { result.append(p) }
        return result
    }

    static func ordered(_ a: SetRecord, _ b: SetRecord) -> Bool {
        a.performedAtMs != b.performedAtMs ? a.performedAtMs < b.performedAtMs : a.id.utf16.lexicographicallyPrecedes(b.id.utf16)
    }

    static func exercise(_ logs: [SetRecord], _ exerciseId: String) -> Summary {
        let sets = logs.filter { $0.exerciseId == exerciseId }.sorted(by: ordered)
        let groups = Dictionary(grouping: sets, by: \.performedLocalDate)
        let days = groups.keys.sorted().map { day -> Day in
            let g = groups[day]!
            let reps = g.reduce(0) { $0 + $1.reps }, volume = g.reduce(0.0) { $0 + kg($1) * Double($1.reps) }
            return Day(day: day, at: dayTimestamp(day), sets: g.count, reps: reps, volume: volume, weightPerRep: reps > 0 ? volume / Double(reps) : 0)
        }
        let setVolume = improvements(sets.map { Point(day: $0.performedLocalDate, at: $0.performedAtMs, value: Double($0.reps) * kg($0), sourceId: $0.id, reps: $0.reps, weight: kg($0)) })
        let sessionVolume = improvements(days.map { Point(day: $0.day, at: $0.at, value: $0.volume, sourceId: $0.day) })
        var records: [RepRecord] = []
        var from = 1
        for reps in Set(sets.filter { $0.reps > 0 }.map(\.reps)).sorted() {
            let points = improvements(sets.filter { $0.reps >= reps }.map { Point(day: $0.performedLocalDate, at: $0.performedAtMs, value: kg($0), sourceId: $0.id, reps: $0.reps, weight: kg($0)) })
            let value = points[points.count - 1].value
            if let last = records.indices.last, abs(records[last].value - value) <= epsilon { records[last].to = reps; records[last].points = points }
            else { records.append(RepRecord(from: from, to: reps, value: value, points: points)) }
            from = reps + 1
        }
        return Summary(sets: sets, days: days, setVolume: setVolume, sessionVolume: sessionVolume, repRecords: records)
    }

    struct Averages { var weightPerRep: Double; var sets: Double; var reps: Double; var volume: Double }

    static func averages(_ days: [Day]) -> Averages {
        let reps = days.reduce(0) { $0 + $1.reps }, volume = days.reduce(0.0) { $0 + $1.volume }, n = Double(days.count)
        return Averages(weightPerRep: reps > 0 ? volume / Double(reps) : 0, sets: n > 0 ? Double(days.reduce(0) { $0 + $1.sets }) / n : 0,
                        reps: n > 0 ? Double(reps) / n : 0, volume: n > 0 ? volume / n : 0)
    }

    enum Range: String, CaseIterable { case month = "M", sixMonths = "6M", year = "Y" }

    /// statsWindow(): [start, end) in ms at 12:00 UTC on the first of the month.
    static func window(anchor: String, range: Range, shift: Int = 0) -> (start: Int64, end: Int64) {
        let parts = anchor.split(separator: "-").compactMap { Int($0) }
        let year = parts[0], month = parts[1] - 1
        let span = range == .month ? 1 : range == .sixMonths ? 6 : 12
        let startMonth = range == .year ? shift * 12 : month - (range == .sixMonths ? 3 : 0) + shift * span
        func ms(_ y: Int, _ m: Int) -> Int64 {
            let total = y * 12 + m
            let yy = Int((Double(total) / 12).rounded(.down)), mm = total - yy * 12
            return Dates.dayNumber(String(format: "%04d-%02d-01", yy, mm + 1)) * 86_400_000 + 43_200_000
        }
        let startYear = range == .year ? year : year
        let start = ms(startYear, startMonth)
        let end = ms(startYear, startMonth + span)
        return (start, end)
    }
}

enum Today {
    struct Stats {
        var logs: [SetRecord]; var exerciseIds: [String]; var sessions: [SessionRecord]
        var sets: Int; var reps: Int; var volumeKg: Double; var duration: Int64; var avgRest: Double; var sessionTime: Int64; var prs: Int
    }

    static func stats(sets all: [SetRecord], sessions: [SessionRecord], day: String) -> Stats {
        let logs = all.filter { $0.performedLocalDate == day }.sorted(by: Progress.ordered)
        var seen = Set<String>(); let ids = logs.map(\.exerciseId).filter { seen.insert($0).inserted }
        let saved = sessions.filter { $0.status == "completed" && $0.startedLocalDate == day }.sorted { $0.startedAtMs < $1.startedAtMs }
        let duration = logs.count > 1 ? logs[logs.count - 1].performedAtMs - logs[0].performedAtMs : 0
        let prs = Set(ids.flatMap { id in Progress.exercise(all, id).setVolume.filter { $0.day == day }.map(\.sourceId) }).count
        return Stats(logs: logs, exerciseIds: ids, sessions: saved, sets: logs.count, reps: logs.reduce(0) { $0 + $1.reps },
                     volumeKg: logs.reduce(0.0) { $0 + Double($1.reps) * Progress.kg($1) }, duration: duration,
                     avgRest: logs.count > 1 ? Double(duration) / Double(logs.count - 1) : 0,
                     sessionTime: saved.reduce(0) { $0 + SessionMath.elapsed($1, at: Dates.now()) }, prs: prs)
    }
}

enum Streaks {
    static let weeklyGoal = 3, milestone = 5, maxBonusDays = 7

    struct Summary { var workoutDays: Int; var restDaysLeft: Int; var extraRestDays: Int; var workouts: Set<String>; var ranges: [ClosedRange<Int64>] }

    /// workoutStreak(): provisional rules copied from the web app.
    static func summary(days input: [String], today: String, goal weeklyGoal: Int = weeklyGoal) -> Summary {
        let goal = max(1, min(7, weeklyGoal))
        let limit = Dates.dayNumber(today)
        let workouts = Set(input.filter { Dates.isValidLocalDate($0) && $0 <= today })
        let dates = workouts.map(Dates.dayNumber).sorted()
        var ranges: [ClosedRange<Int64>] = []
        var count = 0, bonus = 0, start: Int64 = 0, end: Int64 = 0, recent: [Int64] = [], active = false
        func restUntil(_ last: Int64) {
            while active && end < last {
                let next = end + 1
                recent = recent.filter { $0 >= next - 6 }
                if recent.count < min(goal, count) {
                    if bonus > 0 { bonus -= 1 }
                    else { ranges.append(start...end); active = false; count = 0; bonus = 0; recent = []; break }
                }
                end = next
            }
        }
        for date in dates {
            if active { restUntil(date - 1) }
            if !active { active = true; start = date; count = 0; bonus = 0; recent = [] }
            end = date; count += 1; recent = recent.filter { $0 >= date - 6 }; recent.append(date)
            if count % milestone == 0 { bonus = min(maxBonusDays, bonus + 1) }
        }
        if active { restUntil(limit) }
        var left = 0
        if active {
            ranges.append(start...end)
            var next = limit + 1
            while next <= limit + 7 {
                if recent.filter({ $0 >= next - 6 }).count < min(goal, count) { break }
                left += 1; next += 1
            }
        }
        return Summary(workoutDays: count, restDaysLeft: left, extraRestDays: bonus, workouts: workouts, ranges: ranges)
    }

    enum DayKind { case workout, rest, none }

    static func kind(_ s: Summary, _ day: String) -> DayKind {
        if s.workouts.contains(day) { return .workout }
        let n = Dates.dayNumber(day)
        return s.ranges.contains { $0.contains(n) } ? .rest : .none
    }
}

enum Anatomy {
    static let trained: [Double] = [255, 69, 58], rested: [Double] = [46, 209, 88]

    struct Status { var assigned: Int; var latest: Int64?; var progress: Double? }

    static func allMuscles(_ custom: [CustomMuscleRecord]) -> [(id: String, name: String)] {
        Vocabulary.muscles + custom.map { ($0.id, $0.name) }
    }

    static func status(_ id: String, _ exercises: [ExerciseRecord], _ sets: [SetRecord], recoveryDays: Int, now: Int64) -> Status {
        let assigned = Set(exercises.filter { $0.muscleIds?.contains(id) == true }.map(\.id))
        let latest = sets.filter { assigned.contains($0.exerciseId) && $0.performedAtMs <= now }.map(\.performedAtMs).max()
        let progress = latest.map { min(1, max(0, Double(now - $0) / Double(recoveryDays * 86_400_000))) }
        return Status(assigned: assigned.count, latest: latest, progress: progress)
    }

    /// Red (just trained) to green (rested); nil = never trained.
    static func color(_ progress: Double?) -> (r: Double, g: Double, b: Double)? {
        guard let p = progress else { return nil }
        let c = (0..<3).map { ((trained[$0] + (rested[$0] - trained[$0]) * p).rounded()) / 255 }
        return (c[0], c[1], c[2])
    }

    static func isBodyWeight(_ value: String) -> Bool {
        value.wholeMatch(of: /\d{1,4}(\.\d{1,4})?/) != nil && (Double(value) ?? 0) > 0 && (Double(value) ?? 0) <= 2000
    }
}

struct CatalogEntry: Identifiable, Sendable {
    let id: String, name: String, primary: [String], secondary: [String], equipment: String, category: String, aliases: [String]
    /// Pictures and instructions (ExerciseLibrary.swift); nil for a template without them.
    var info: LibraryExercise? = nil
}

enum Catalog {
    /// The 24 templates of the web app. They stay first ("By Popularity") and keep their ids.
    static let classic: [CatalogEntry] = [
        .init(id: "Dumbbell_Bench_Press", name: "Dumbbell Bench Press", primary: ["chest"], secondary: ["shoulders", "triceps"], equipment: "dumbbell", category: "Upper Body", aliases: ["Flat Dumbbell Press"]),
        .init(id: "Barbell_Bench_Press_-_Medium_Grip", name: "Barbell Bench Press - Medium Grip", primary: ["chest"], secondary: ["shoulders", "triceps"], equipment: "barbell", category: "Upper Body", aliases: ["Barbell Bench Press"]),
        .init(id: "Dumbbell_Shoulder_Press", name: "Dumbbell Shoulder Press", primary: ["shoulders"], secondary: ["triceps"], equipment: "dumbbell", category: "Upper Body", aliases: []),
        .init(id: "Seated_Cable_Rows", name: "Seated Cable Rows", primary: ["middle back"], secondary: ["biceps", "lats", "shoulders"], equipment: "cable", category: "Upper Body", aliases: ["Seated Row"]),
        .init(id: "Wide-Grip_Lat_Pulldown", name: "Wide-Grip Lat Pulldown", primary: ["lats"], secondary: ["biceps", "middle back", "shoulders"], equipment: "cable", category: "Upper Body", aliases: ["Wide Grip Lat Pull Down"]),
        .init(id: "Dumbbell_Bicep_Curl", name: "Dumbbell Bicep Curl", primary: ["biceps"], secondary: ["forearms"], equipment: "dumbbell", category: "Upper Body", aliases: ["Dumbbell Biceps Curl"]),
        .init(id: "Alternate_Hammer_Curl", name: "Alternate Hammer Curl", primary: ["biceps"], secondary: ["forearms"], equipment: "dumbbell", category: "Upper Body", aliases: []),
        .init(id: "Alternate_Incline_Dumbbell_Curl", name: "Alternate Incline Dumbbell Curl", primary: ["biceps"], secondary: ["forearms"], equipment: "dumbbell", category: "Upper Body", aliases: []),
        .init(id: "Dumbbell_Flyes", name: "Dumbbell Flyes", primary: ["chest"], secondary: [], equipment: "dumbbell", category: "Upper Body", aliases: ["Dumbbell Chest Fly"]),
        .init(id: "Side_Lateral_Raise", name: "Side Lateral Raise", primary: ["shoulders"], secondary: [], equipment: "dumbbell", category: "Upper Body", aliases: ["Side Lateral Raises"]),
        .init(id: "Triceps_Pushdown_-_Rope_Attachment", name: "Triceps Pushdown - Rope Attachment", primary: ["triceps"], secondary: [], equipment: "cable", category: "Upper Body", aliases: ["Rope Triceps Pushdown", "Tricep Pushdown (Rope)"]),
        .init(id: "Barbell_Full_Squat", name: "Barbell Full Squat", primary: ["quadriceps"], secondary: ["calves", "glutes", "hamstrings", "lower back"], equipment: "barbell", category: "Lower Body", aliases: []),
        .init(id: "Leg_Press", name: "Leg Press", primary: ["quadriceps"], secondary: ["calves", "glutes", "hamstrings"], equipment: "machine", category: "Lower Body", aliases: []),
        .init(id: "Leg_Extensions", name: "Leg Extensions", primary: ["quadriceps"], secondary: [], equipment: "machine", category: "Lower Body", aliases: ["Leg Extension"]),
        .init(id: "Lying_Leg_Curls", name: "Lying Leg Curls", primary: ["hamstrings"], secondary: [], equipment: "machine", category: "Lower Body", aliases: ["Lying Leg Curl"]),
        .init(id: "Seated_Calf_Raise", name: "Seated Calf Raise", primary: ["calves"], secondary: [], equipment: "machine", category: "Lower Body", aliases: []),
        .init(id: "Dumbbell_Seated_One-Leg_Calf_Raise", name: "Dumbbell Seated One-Leg Calf Raise", primary: ["calves"], secondary: [], equipment: "dumbbell", category: "Lower Body", aliases: []),
        .init(id: "Ab_Crunch_Machine", name: "Ab Crunch Machine", primary: ["abdominals"], secondary: [], equipment: "machine", category: "Core", aliases: ["Abdominal Crunch Machine"]),
        .init(id: "Ab_Roller", name: "Ab Roller", primary: ["abdominals"], secondary: ["shoulders"], equipment: "other", category: "Core", aliases: ["Ab Wheel Rollout"]),
        .init(id: "Crunches", name: "Crunches", primary: ["abdominals"], secondary: [], equipment: "body only", category: "Core", aliases: ["Crunch"]),
        .init(id: "Plank", name: "Plank", primary: ["abdominals"], secondary: [], equipment: "body only", category: "Core", aliases: []),
        .init(id: "Alternate_Heel_Touchers", name: "Alternate Heel Touchers", primary: ["abdominals"], secondary: [], equipment: "body only", category: "Core", aliases: []),
        .init(id: "Side_Jackknife", name: "Side Jackknife", primary: ["abdominals"], secondary: [], equipment: "body only", category: "Core", aliases: []),
        .init(id: "Dumbbell_Side_Bend", name: "Dumbbell Side Bend", primary: ["abdominals"], secondary: [], equipment: "dumbbell", category: "Core", aliases: []),
    ]

    /// The classic templates, then the rest of the exercise library from A to Z.
    static let entries: [CatalogEntry] = merge(classic, ExerciseLibrary.exercises)

    static func merge(_ classic: [CatalogEntry], _ library: [LibraryExercise]) -> [CatalogEntry] {
        func entry(_ e: LibraryExercise, _ more: [String] = []) -> CatalogEntry {
            CatalogEntry(id: e.id, name: e.name, primary: e.primary, secondary: e.secondary, equipment: e.equipment,
                         category: e.category, aliases: e.aliases + more, info: e)
        }
        let old = Set(classic.map(\.id))
        let detailed = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let first = classic.map { c in detailed[c.id].map { entry($0, [c.name] + c.aliases) } ?? c }
        return first + library.filter { !old.contains($0.id) }.map { entry($0) }
    }

    private static let byId = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// Entries with pictures by their plain words. Real names win over the everyday names.
    private static let byWords: [String: CatalogEntry] = {
        var map: [String: CatalogEntry] = [:]
        let detailed = entries.filter { $0.info != nil }
        for e in detailed { map[ExerciseLibrary.words(e.name)] = map[ExerciseLibrary.words(e.name)] ?? e }
        for e in detailed {
            for alias in e.aliases where map[ExerciseLibrary.words(alias)] == nil { map[ExerciseLibrary.words(alias)] = e }
        }
        return map
    }()

    private static let searchText: [String] = entries.map { e in
        let parts: [String] = [e.name] + e.aliases + e.primary + [e.equipment]
        return parts.joined(separator: " ").lowercased()
    }

    /// Builds the lists above. Call it off the main thread: the library file takes a moment to read.
    static func warmUp() { _ = (byId.count, byWords.count, searchText.count) }

    static func entry(_ id: String?) -> CatalogEntry? { id.flatMap { byId[$0] } }

    /// The library entry of one of the user's exercises: the linked one, or the one with the same name.
    static func entry(for exercise: ExerciseRecord) -> CatalogEntry? {
        entry(exercise.catalogId) ?? byWords[ExerciseLibrary.words(exercise.name)]
    }

    static func matches(_ entry: CatalogEntry, _ exercises: [ExerciseRecord]) -> [ExerciseRecord] {
        let names = Set(([entry.name] + entry.aliases).map(ExerciseLibrary.words))
        return exercises.filter { $0.catalogId == entry.id || names.contains(ExerciseLibrary.words($0.name)) }
    }

    /// Every word must appear in the name, an alias, a main muscle or the equipment. Names that start with the text come first.
    static func searchLibrary(_ query: String) -> [CatalogEntry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return entries }
        var groups: [[CatalogEntry]] = [[], [], []]
        for (e, text) in zip(entries, searchText) where words.allSatisfy({ text.contains($0) }) {
            let name = e.name.lowercased()
            groups[name.hasPrefix(first) ? 0 : words.allSatisfy({ name.contains($0) }) ? 1 : 2].append(e)
        }
        return groups.flatMap { $0 }
    }
}
