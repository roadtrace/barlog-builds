import Foundation

// Fixed lists copied from the web app. They are needed to validate backups and to show names.
// Sources: src/domain/activities.ts, src/domain/body.ts, src/catalog/catalog.ts.

struct Activity: Equatable, Sendable {
    let id: String
    let name: String
    let group: String
    let color: UInt32
}

enum Vocabulary {
    static let defaultActivityId = "strength-training"

    private static let activityGroups: [(name: String, color: UInt32, names: [String])] = [
        ("Set Tracking", 0x00D94C, ["Strength Training"]),
        ("Cardio Machines", 0xFFCC00, ["Cycling", "Elliptical", "Rowing", "Running", "Stair Climbing", "Walking"]),
        ("Gym", 0x00D94C, ["Functional Strength Training", "Gymnastics", "Core Training", "High Intensity Interval Training",
                          "Jump Rope", "Step Training", "Wheelchair Walk Pace", "Wheelchair Run Pace", "Mixed Cardio",
                          "Hand Cycling", "Cardio Dance"]),
        ("Mind and Body", 0xFF375F, ["Mind and Body", "Preparation and Recovery", "Yoga", "Barre", "Flexibility", "Pilates",
                                     "Tai Chi", "Social Dance", "Cooldown"]),
        ("Team Sports", 0x0A84FF, ["American Football", "Australian Football", "Baseball", "Basketball", "Cricket", "Handball",
                                   "Hockey", "Lacrosse", "Rugby", "Soccer", "Softball", "Volleyball"]),
        ("Water Sports", 0x65CCE1, ["Paddle Sports", "Sailing", "Surfing Sports", "Swimming", "Water Fitness", "Water Polo",
                                    "Water Sports"]),
        ("Combat Sports", 0xFF453A, ["Archery", "Boxing", "Fencing", "Martial Arts", "Wrestling", "Kickboxing"]),
        ("Snow Sports", 0x98989E, ["Snow Sports", "Cross Country Skiing", "Downhill Skiing", "Snowboarding"]),
        ("Outdoor Activities", 0xB9A875, ["Climbing", "Fishing", "Hiking", "Hunting", "Skating Sports"]),
        ("Other", 0xBF5AF2, ["Badminton", "Bowling", "Cross Training", "Curling", "Equestrian Sports", "Golf", "Play",
                             "Racquetball", "Squash", "Table Tennis", "Tennis", "Track and Field", "Stairs", "Disc Sports",
                             "Fitness Gaming", "Pickleball", "Other"]),
    ]

    /// Same rule as `key()` in activities.ts: lower case, runs of other characters become "-", no trailing "-".
    static func activityKey(_ name: String) -> String {
        let lower = name.lowercased()
        var out = ""
        var pendingDash = false
        for scalar in lower.unicodeScalars {
            let isAllowed = (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9")
            if isAllowed {
                if pendingDash { out.append("-"); pendingDash = false }
                out.unicodeScalars.append(scalar)
            } else {
                pendingDash = true
            }
        }
        // A leading run is kept as "-" in JavaScript; names here never start with a symbol.
        return out
    }

    static let activities: [Activity] = activityGroups.flatMap { group in
        group.names.map { Activity(id: activityKey($0), name: $0, group: group.name, color: group.color) }
    }

    static func activity(id: String) -> Activity? { activities.first { $0.id == id } }

    static let muscles: [(id: String, name: String)] = [
        ("chest", "Chest"), ("shoulders", "Shoulders"), ("triceps", "Triceps"), ("back", "Back"),
        ("glutes", "Glutes"), ("hamstrings", "Hamstrings"), ("biceps", "Biceps"), ("quads", "Quads"),
        ("abs", "Abs"), ("calves", "Calves"), ("forearms", "Forearms"), ("adductors", "Adductors"),
        ("abductors", "Abductors"), ("tibialis-anterior", "Tibialis Anterior"), ("obliques", "Obliques"),
        ("serratus-anterior", "Serratus Anterior"),
    ]

    static let recoveryDays: Set<Int> = [1, 2, 3, 4, 5, 7]

    /// muscleNameKey() in body.ts: NFC, trimmed, lower case.
    static func muscleNameKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(with: Locale(identifier: "en_US"))
    }

    /// A template of the web app, or an exercise of the bundled library (ExerciseLibrary.swift).
    static func isCatalogId(_ id: String) -> Bool { catalogIds.contains(id) || id.wholeMatch(of: /repdb:[a-z0-9-]{1,80}/) != nil }

    /// IDs of CATALOG in src/catalog/catalog.ts (revision b0eed061, free-exercise-db, Unlicense).
    static let catalogIds: Set<String> = [
        "Dumbbell_Bench_Press", "Barbell_Bench_Press_-_Medium_Grip", "Dumbbell_Shoulder_Press", "Seated_Cable_Rows",
        "Wide-Grip_Lat_Pulldown", "Dumbbell_Bicep_Curl", "Alternate_Hammer_Curl", "Alternate_Incline_Dumbbell_Curl",
        "Dumbbell_Flyes", "Side_Lateral_Raise", "Triceps_Pushdown_-_Rope_Attachment", "Barbell_Full_Squat", "Leg_Press",
        "Leg_Extensions", "Lying_Leg_Curls", "Seated_Calf_Raise", "Dumbbell_Seated_One-Leg_Calf_Raise", "Ab_Crunch_Machine",
        "Ab_Roller", "Crunches", "Plank", "Alternate_Heel_Touchers", "Side_Jackknife", "Dumbbell_Side_Bend",
    ]
}
