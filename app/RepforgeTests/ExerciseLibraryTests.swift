import Testing
import Foundation
@testable import Repforge

struct ExerciseLibraryTests {
    private let clock = Clock(now: 1_700_000_000_000, zone: TimeZone(identifier: "UTC")!)

    private func exercise(_ name: String, id: String = "e", catalog: String? = nil) -> ExerciseRecord {
        ExerciseRecord(id: id, name: name, defaultPrescriptionText: "", sortOrder: 0, catalogId: catalog, createdAt: 1, updatedAt: 1)
    }

    @Test func namesAreComparedByTheirPlainWords() {
        #expect(ExerciseLibrary.words("Tricep Pushdown (Rope)") == ExerciseLibrary.words("Rope Triceps Push-Downs"))
        #expect(ExerciseLibrary.words("Lat Pull Down") == ExerciseLibrary.words("lat pulldowns"))
        #expect(ExerciseLibrary.words("DB Flyes") == ExerciseLibrary.words("Dumbbell Fly"))
        #expect(ExerciseLibrary.words("Farmer’s Walk") == ExerciseLibrary.words("Farmers Walk"))
        #expect(ExerciseLibrary.words("Bench Press") != ExerciseLibrary.words("Leg Press"))
    }

    @Test func theWholeLibraryIsInTheApp() {
        #expect(ExerciseLibrary.exercises.count == 708)
        #expect(Catalog.entries.count == 711)   // three older templates have no counterpart
        #expect(Set(Catalog.entries.map(\.id)).count == 711)
        for e in ExerciseLibrary.exercises {
            #expect(Vocabulary.isCatalogId(e.id), "\(e.id)")
            #expect(!e.steps.isEmpty && !e.pictures.isEmpty, "\(e.id)")
            for name in e.pictures { #expect(ExerciseLibrary.picture(name) != nil, "\(name)") }
            for muscle in e.muscleIds { #expect(Vocabulary.muscles.contains { $0.id == muscle }, "\(muscle)") }
        }
    }

    @Test func everydayNamesFindTheirPictures() {
        let expected = [
            "Bench Press": "Barbell Bench Press", "Squat": "Barbell Back Squat", "Deadlift": "Barbell Deadlift",
            "Decline Bench Press": "Decline Barbell Bench Press", "Hip Abduction Machine": "Machine Hip Abduction",
            "Hip Adduction Machine": "Hip Adduction", "Overhead Triceps Extension Ez Bar": "EZ-Bar Overhead Tricep Extension",
            "Tricep Pushdown": "Cable Tricep Pushdown", "Leg Curl": "Lying Leg Curl",
            "Dumbbell Front Raise": "Dumbbell Front Raise", "Side Lateral Raises": "Dumbbell Lateral Raise", "Pull Ups": "Pull-Up",
            "Incline Dumbell Press": "Incline Dumbbell Press", "Incline Dumbell Curl": "Incline Dumbbell Curl", "Dumbell Deadlift": "Dumbbell Deadlift",
            "Rope Hammer Curls": "Cable Hammer Curl", "Preacher Curl Machine": "Machine Preacher Curl", "Preacher Hammer Curls": "Preacher Hammer Curl",
            "Wide Grip Seated Row": "Wide Grip Seated Cable Row", "Close Grip Seated Rows": "Seated Cable Row", "Seated Row": "Seated Cable Row",
            "Wide Grip Lat Pull Down": "Lat Pulldown", "Ab Crunch Machine": "Machine Seated Crunch", "Leg Press": "Leg Press",
            "Tricep Push Down (Traingle Bar/ EZ Bar)": "V-Bar Tricep Pushdown", "Hip Abductors": "Machine Hip Abduction", "Hip Adductors": "Hip Adduction",
            "Leg Extension": "Leg Extension", "Dumbbell Pullover": "Dumbbell Pullover", "Machine Pec Fly": "Machine Chest Fly",
            "Single Arm Cable Lateral Raise": "Cable Lateral Raise", "Alternate Hammer Curl": "Dumbbell Hammer Curl",
            "Single Arm Tricep Pushdown": "Single Arm Tricep Pushdown", "Dumbbell Shoulder Press": "Dumbbell Shoulder Press",
            "Single Arm Rows": "Single-Arm Dumbbell Row", "Alternating Single Arm Pulldown": "One-Arm Lat Pulldown",
            "Standing Decline Cable Chest Fly": "Cable Fly", "Flat Dumbbell Press": "Dumbbell Bench Press",
            "Kneeling Cable Crunch With Rope": "Cable Crunch", "Calf Raise": "Standing Calf Raise", "Squats": "Barbell Back Squat",
            "Reverse Grip Lat Pulldown": "Reverse Grip Lat Pulldown", "Cable Front Delt Raise": "Cable Front Raise", "Rear Delt Rope Pull": "Cable Face Pull",
            "Overhead Triceps Extension": "Overhead Tricep Extension", "Barbell Bench Press - Medium Grip": "Barbell Bench Press",
            "Dumbbell Bicep Curl": "Dumbbell Bicep Curl", "Tricep Dips": "Seated Dip Machine", "Single Arm Tricep Ext.": "Single Arm Tricep Pushdown",
        ]
        for (name, library) in expected { #expect(Catalog.entry(for: exercise(name))?.name == library, "\(name)") }
        #expect(Catalog.entry(for: exercise("My own thing")) == nil)
        // The library only has the straight bar, so the rope version gets no wrong picture.
        #expect(Catalog.entry(for: exercise("Tricep Pushdown (Rope)")) == nil)
        // A link wins over the name.
        #expect(Catalog.entry(for: exercise("Bench Press", catalog: "repdb:goblet-squat"))?.name == "Goblet Squat")
    }

    @Test func searchPutsMatchingNamesFirst() {
        #expect(Catalog.searchLibrary("").first?.id == Catalog.classic.first?.id)
        #expect(Catalog.searchLibrary("goblet").first?.name == "Goblet Squat")
        #expect(Catalog.searchLibrary("cable chest").contains { $0.name == "Cable Fly" })   // found by its muscle
        #expect(Catalog.searchLibrary("zzzz").isEmpty)
    }

    @Test func addingFromTheLibraryBringsMusclesAndTimeTracking() throws {
        var data = try Fixture.backup().data
        let squat = try data.saveCatalogExercise("repdb:goblet-squat", existingId: nil, confirmed: false, workoutId: "w1", clock)
        #expect(data.exercise(squat)?.muscleIds?.contains("quads") == true)
        #expect(data.exercise(squat)?.trackedMetrics == nil)
        let hold = try data.saveCatalogExercise("repdb:wall-sit", existingId: nil, confirmed: false, workoutId: nil, clock)
        #expect(data.exercise(hold)?.trackedMetrics == TrackedMetrics(reps: false, weight: false, duration: true))
        try BackupValidator.validate(data: data)
    }

    @Test func linkingKeepsTheExerciseAndRefusesADoubleLink() throws {
        var data = try Fixture.backup().data
        let sets = data.sets
        try data.linkCatalog(exercise: "e1", to: "repdb:floor-press", clock)
        #expect(data.exercise("e1")?.catalogId == "repdb:floor-press")
        #expect(data.exercise("e1")?.name == "Bench Press")
        #expect(data.sets == sets)
        #expect(throws: (any Error).self) { try data.linkCatalog(exercise: "e2", to: "repdb:floor-press", clock) }
        #expect(throws: (any Error).self) { try data.linkCatalog(exercise: "e1", to: "repdb:nothing", clock) }
        try BackupValidator.validate(data: data)
    }

    @Test func backupsAcceptOnlyLibraryLinks() {
        #expect(Vocabulary.isCatalogId("Plank"))
        #expect(Vocabulary.isCatalogId("repdb:goblet-squat"))
        #expect(!Vocabulary.isCatalogId("repdb:"))
        #expect(!Vocabulary.isCatalogId("repdb:../x"))
        #expect(!Vocabulary.isCatalogId("other"))
    }
}
