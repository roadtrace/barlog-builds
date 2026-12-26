import Foundation

/// One exercise of the RepDB free dataset (repdb.co), as written by scripts/public-repforge/library.py.
/// The files are made during the build and never committed: RepDB allows use inside apps, not republishing.
struct LibraryExercise: Codable, Equatable, Sendable {
    /// "repdb:<slug>", or one of the 24 older catalog ids.
    let id: String
    let name: String
    let aliases: [String]
    let primary: [String]
    let secondary: [String]
    /// The app's own muscle ids for the main muscles.
    let muscleIds: [String]
    let equipment: String
    let category: String
    let level: String
    /// Holds and cardio are logged by time; `loaded` ones also with a weight.
    let timed: Bool
    let loaded: Bool
    let about: String
    let steps: [String]
    let tips: [String]
    /// Picture names: start and finish, or a single one for holds.
    let pictures: [String]

    var metrics: TrackedMetrics? { timed ? TrackedMetrics(reps: false, weight: loaded, duration: true) : nil }
}

enum ExerciseLibrary {
    static let folder = "ExerciseLibrary"
    static let credit = "Exercise data by RepDB (repdb.co)"
    static let creditURL = URL(string: "https://repdb.co")!

    /// Empty when the app was built without the library; the app then works as before with its 24 templates.
    static let exercises: [LibraryExercise] = load(Bundle.main.url(forResource: "library", withExtension: "json", subdirectory: folder))

    static func load(_ url: URL?) -> [LibraryExercise] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([LibraryExercise].self, from: data)) ?? []
    }

    static func picture(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: folder)
    }

    /// A name as sorted plain words, so "Tricep Pushdown (Rope)" and "Rope Triceps Push-Downs" are the same exercise.
    static func words(_ name: String) -> String {
        let plain = name.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        var words = plain.split { !$0.isLetter && !$0.isNumber }.map { singular(String($0)) }
        words = words.flatMap { synonyms[$0] ?? [$0] }
        for start in ["pull", "push"] {
            if let i = words.firstIndex(of: start), i + 1 < words.count, words[i + 1] == "down" {
                words.replaceSubrange(i...(i + 1), with: [start + "down"])
            }
        }
        return Set(words).subtracting(["the", "and", "with"]).sorted().joined(separator: " ")
    }

    private static let synonyms: [String: [String]] = [
        "db": ["dumbbell"], "bb": ["barbell"], "kb": ["kettlebell"], "flye": ["fly"], "flie": ["fly"], "calve": ["calf"],
        "skullcrusher": ["skull", "crusher"], "pushup": ["push", "up"], "pullup": ["pull", "up"], "chinup": ["chin", "up"], "situp": ["sit", "up"],
        "trapbar": ["hex", "bar"], "trap": ["hex"],
        "ext": ["extension"], "dumbell": ["dumbbell"], "dumbel": ["dumbbell"], "traingle": ["triangle"],   // short forms and typing mistakes
    ]

    private static func singular(_ word: String) -> String {
        if word.hasSuffix("ches") || word.hasSuffix("sses") { return String(word.dropLast(2)) }
        return word.count > 2 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
    }
}
