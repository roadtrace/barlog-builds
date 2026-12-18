import Testing
import Foundation
@testable import Repforge

/// The trophy rule, checked against the original app's Incline Dumbbell Press list (2026-12-10).
struct RecordMarksTests {
    private func set(_ id: String, _ day: String, _ minute: Int64, _ reps: Int, _ lb: String) -> SetRecord {
        SetRecord(id: id, exerciseId: "e", workoutId: nil, sessionId: nil, reps: reps, weightValue: lb, weightUnit: .lb,
                  performedAtMs: minute * 60_000, performedLocalDate: day, timeZoneOffsetMinutes: 0, timeZone: nil,
                  notes: "", copiedFromSetId: nil, durationSeconds: nil, csvSource: nil, createdAt: 0, updatedAt: 0)
    }

    @Test func trophiesMarkCurrentRepRecordsAndTheBestVolumeDay() {
        let sets = [
            set("a", "2026-10-20", 1, 8, "60"),
            set("b", "2026-10-21", 2, 6, "90"), set("c", "2026-10-21", 3, 6, "91"), set("d", "2026-10-21", 4, 8, "29.15"),
            set("e", "2026-10-22", 5, 10, "50"), set("f", "2026-10-22", 6, 8, "51.19"),
            set("g", "2026-10-22", 7, 8, "51.19"), set("h", "2026-10-22", 8, 8, "51.19"),
            set("i", "2026-10-25", 9, 9, "60"),
            set("j", "2026-12-09", 10, 8, "50"), set("k", "2026-12-09", 11, 9, "60"), set("l", "2026-12-09", 12, 8, "67.4"),
        ]
        let marks = RecordMarks(sets)
        // Original: trophies on 6x91, 10x50, 9x60 (25 Oct, the earlier tie) and 8x67.4.
        #expect(marks.weightSets == ["c", "e", "i", "l"])
        // Original: the "Volume" badge only on Thu 22 Oct.
        #expect(marks.volumeDays == ["2026-10-22"])
    }

    @Test func trophiesFollowTheOriginalsBestFrontRule() {
        let sets = [
            set("y4", "2026-12-09", 1, 4, "100"),
            set("a", "2026-12-10", 10, 10, "30"), set("b", "2026-12-10", 11, 11, "30"),
            set("c", "2026-12-10", 12, 5, "40"), set("d", "2026-12-10", 13, 5, "40"),
            set("e", "2026-12-10", 14, 8, "50"), set("f", "2026-12-10", 15, 6, "55"),
            set("g", "2026-12-10", 16, 3, "60"), set("h", "2026-12-10", 17, 12, "20"),
            set("i", "2026-12-10", 18, 5, "100"),
        ]
        #expect(RecordMarks(sets).weightSets == ["b", "e", "f", "h", "i"])
    }

    @Test func identicalSetsGiveTheTrophyToTheFirstOnly() {
        let sets = [set("first", "2026-12-10", 1, 5, "40"), set("second", "2026-12-10", 2, 5, "40")]
        #expect(RecordMarks(sets).weightSets == ["first"])
    }
}
