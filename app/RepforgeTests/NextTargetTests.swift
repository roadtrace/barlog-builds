import Testing
import Foundation
@testable import Repforge

/// The rules of the "Next target" plan (2026-12-22), one test per row of its table.
struct NextTargetTests {
    private let today = "2026-12-22"

    private func set(_ minute: Int64, _ day: String, _ reps: Int, _ weight: String, _ unit: WeightUnit = .lb) -> SetRecord {
        SetRecord(id: "s\(minute)", exerciseId: "e", workoutId: nil, sessionId: nil, reps: reps, weightValue: weight, weightUnit: unit,
                  performedAtMs: minute * 60_000, performedLocalDate: day, timeZoneOffsetMinutes: 0, timeZone: nil,
                  notes: "", copiedFromSetId: nil, durationSeconds: nil, csvSource: nil, createdAt: 0, updatedAt: 0)
    }

    private func outcome(_ sets: [SetRecord], note: String = "2 x 8-12reps", unit: WeightUnit = .lb, step: Double = 5,
                         usesWeight: Bool = true) -> NextTarget.Outcome? {
        NextTarget.outcome(note: note, sets: sets, today: today, unit: unit, step: step, usesWeight: usesWeight)
    }

    private func next(_ outcome: NextTarget.Outcome?) -> NextTarget.Target? {
        if case .next(let target)? = outcome { target } else { nil }
    }

    @Test func readsTheUsualNotes() {
        #expect(NextTarget.parse("2 x 8-12reps") == .init(sets: 2, low: 8, high: 12))
        #expect(NextTarget.parse("3x10") == .init(sets: 3, low: 10, high: 10))
        #expect(NextTarget.parse("3 sets of 8-12") == .init(sets: 3, low: 8, high: 12))
        #expect(NextTarget.parse("Slow! 4 × 6 – 8 reps") == .init(sets: 4, low: 6, high: 8))
        #expect(NextTarget.parse("3x10 slow") == .init(sets: 3, low: 10, high: 10))
    }

    @Test func ignoresOtherNotes() {
        for text in ["", "Keep elbows in", "3x30s", "3 x 60 sec", "3x10kg", "8-12 x 3", "3x12-8", "0x10", "12 reps"] {
            #expect(NextTarget.parse(text) == nil, "\(text)")
        }
    }

    @Test func theDefaultIsUsedOnlyWithoutAReadableNote() {
        #expect(NextTarget.plannedNote("", fallback: "2 x 8-12") == "2 x 8-12")
        #expect(NextTarget.plannedNote("Keep elbows in", fallback: "2 x 8-12") == "2 x 8-12")
        #expect(NextTarget.plannedNote("3 x 5-8", fallback: "2 x 8-12") == "3 x 5-8")
        #expect(NextTarget.parse("\(NextTarget.defaultSets) x \(NextTarget.defaultReps)") == .init(sets: 2, low: 8, high: 12))
        for range in NextTarget.repRanges { #expect(NextTarget.parse("2 x \(range)") != nil) }
    }

    @Test func twoWorkingSetsWithWarmUps() {
        // Two warm-ups, then two working sets at the top: up. Today's warm-up does not fill the bar.
        let last = [set(1, "2026-12-20", 12, "20"), set(2, "2026-12-20", 10, "40"),
                    set(3, "2026-12-20", 12, "55"), set(4, "2026-12-20", 12, "55")]
        #expect(next(outcome(last + [set(5, today, 12, "30")], note: "2 x 8-12"))?.short == "Set 1 of 2: 60 lb × 8")
    }

    @Test func aHeavierSecondSetHasItsOwnTarget() {
        let note = "2 x 8-12"
        let last = [set(1, "2026-12-20", 12, "30"), set(2, "2026-12-20", 10, "55"), set(3, "2026-12-20", 7, "60")]
        #expect(next(outcome(last, note: note))?.short == "Set 1 of 2: 55 lb × 11")
        let second = next(outcome(last + [set(4, today, 11, "55")], note: note))
        #expect(second?.short == "Set 2 of 2: 60 lb × 8")
        #expect(second?.gain == "+1 rep")
        #expect(outcome(last + [set(4, today, 11, "55"), set(5, today, 8, "60")], note: note)
            == .done(.init(of: 2, met: true, message: "Next time, aim for 55 lb × 12.")))
        // A weight in between still counts as the second working set.
        #expect(outcome(last + [set(4, today, 11, "55"), set(5, today, 9, "57.5")], note: note)
            == .done(.init(of: 2, met: false, message: "Next time, aim for 55 lb × 12.")))
    }

    @Test func aThirdSetIsABonus() {
        let last = [set(1, "2026-12-20", 10, "55"), set(2, "2026-12-20", 9, "55")]
        let planned = last + [set(3, today, 11, "55"), set(4, today, 10, "55")]
        #expect(outcome(planned) == .done(.init(of: 2, met: true, message: "Next time, aim for 55 lb × 12.")))
        // Fewer reps on the bonus set change neither "met" nor the next target.
        let bonus = planned + [set(5, today, 6, "55")]
        #expect(outcome(bonus) == .done(.init(of: 2, met: true, message: "Next time, aim for 55 lb × 12.", extra: 1)))
        // A light set afterwards is not a bonus set.
        #expect(outcome(bonus + [set(6, today, 15, "30")]) == outcome(bonus))
    }

    @Test func setsWithDifferentWeightsGoUpOnTheirOwn() {
        let first = next(outcome([set(1, "2026-12-20", 12, "55"), set(2, "2026-12-20", 8, "60")]))
        #expect(first?.short == "Set 1 of 2: 60 lb × 8")
        #expect(first?.message == "You did 12 last time. Time to go up.")
        let lighterSecond = [set(1, "2026-12-20", 8, "60"), set(2, "2026-12-20", 12, "50")]
        #expect(next(outcome(lighterSecond))?.short == "Set 1 of 2: 60 lb × 9")
        #expect(next(outcome(lighterSecond + [set(3, today, 9, "60")]))?.short == "Set 2 of 2: 55 lb × 8")
    }

    @Test func goesUpWhenEverySetReachedTheTop() {
        let target = next(outcome([set(1, "2026-12-20", 12, "55"), set(2, "2026-12-20", 12, "55")]))
        #expect(target?.short == "Set 1 of 2: 60 lb × 8")
        #expect(target?.gain == "+5 lb")
        #expect(target?.message == "You hit the top on every set. Time to go up.")
    }

    @Test func addsOneRepOtherwise() {
        let last = [set(1, "2026-12-20", 10, "55"), set(2, "2026-12-20", 9, "55")]
        #expect(next(outcome(last))?.short == "Set 1 of 2: 55 lb × 11")
        #expect(next(outcome(last + [set(3, today, 11, "55")]))?.short == "Set 2 of 2: 55 lb × 10")
    }

    @Test func theLineIsTrueForEverySituation() {
        let last = [set(1, "2026-12-20", 9, "55"), set(2, "2026-12-20", 8, "55"), set(3, "2026-12-20", 12, "55")]
        let note = "3 x 8-12"
        let first = next(outcome(last, note: note))
        #expect(first?.message == "Last time you did 9. Go for 10.")
        #expect(first?.gain == "+1 rep")
        #expect(next(outcome(last + [set(4, today, 10, "55")], note: note))?.message == "First set done. Two to go.")
        #expect(next(outcome(last + [set(4, today, 7, "55")], note: note))?.message == "Set saved. Go for 9 on this one.")
        let third = next(outcome(last + [set(4, today, 10, "55"), set(5, today, 9, "55")], note: note))
        #expect(third?.message == "Second set done. One to go.")
        #expect(third?.gain == nil)
        let atTop = [set(1, "2026-12-20", 12, "55"), set(2, "2026-12-20", 10, "55")]
        #expect(next(outcome(atTop))?.message == "Last time you did 12. Do 12 again.")
        let above = [set(1, "2026-12-20", 14, "55"), set(2, "2026-12-20", 10, "55")]
        #expect(next(outcome(above))?.message == "Go for 12.")
    }

    @Test func neverGoesAboveTheTopOfTheRange() {
        let last = [set(1, "2026-12-20", 12, "55"), set(2, "2026-12-20", 10, "55")]
        #expect(next(outcome(last))?.reps == 12)
        #expect(next(outcome(last + [set(3, today, 12, "55")]))?.reps == 11)
    }

    @Test func aMissingSetStartsAtTheBottomOfTheRange() {
        let last = [set(1, "2026-12-20", 12, "55")]
        #expect(next(outcome(last))?.short == "Set 1 of 2: 55 lb × 12")
        #expect(next(outcome(last + [set(2, today, 12, "55")]))?.short == "Set 2 of 2: 55 lb × 8")
    }

    @Test func withoutWeightOnlyRepsGoUp() {
        let last = [set(1, "2026-12-20", 15, "0"), set(2, "2026-12-20", 12, "0")]
        #expect(next(outcome(last))?.short == "Set 1 of 2: 16 reps")
        #expect(next(outcome([set(1, "2026-12-20", 12, "55")], usesWeight: false))?.weight == "0")
    }

    @Test func warmUpsAndOlderDaysDoNotCount() {
        let sets = [set(1, "2026-12-10", 12, "80"), set(2, "2026-12-20", 15, "30"),
                    set(3, "2026-12-20", 12, "55"), set(4, "2026-12-20", 12, "55"), set(5, today, 15, "30")]
        #expect(next(outcome(sets))?.short == "Set 1 of 2: 60 lb × 8")
    }

    @Test func doneAfterThePlannedSets() {
        let sets = [set(1, "2026-12-20", 12, "55"), set(2, "2026-12-20", 12, "55"), set(3, today, 8, "60"), set(4, today, 8, "60")]
        #expect(outcome(sets) == .done(.init(of: 2, met: true, message: "Next time, aim for 60 lb × 9.")))
        let short = Array(sets.dropLast()) + [set(4, today, 6, "60")]
        #expect(outcome(short) == .done(.init(of: 2, met: false, message: "Next time, aim for 60 lb × 9.")))
    }

    @Test func noTargetWithoutHistoryOrReps() {
        #expect(outcome([]) == nil)
        #expect(outcome([set(1, today, 8, "55")]) == nil)
        #expect(outcome([set(1, "2026-12-20", 0, "0")]) == nil)
    }

    @Test func roundsToTheStepAndConvertsUnits() {
        #expect(NextTarget.stepUp(55, step: 5) == 60)
        #expect(NextTarget.stepUp(55.12, step: 5) == 60)
        #expect(NextTarget.stepUp(59.5, step: 5) == 65)
        #expect(NextTarget.stepUp(25, step: 2.5) == 27.5)
        // 25 kg is 55.1156 lb: shown in the app's unit and rounded up in it.
        let last = [set(1, "2026-12-20", 12, "25", .kg), set(2, "2026-12-20", 12, "25", .kg)]
        #expect(next(outcome(last))?.short == "Set 1 of 2: 60 lb × 8")
        #expect(next(outcome(last, unit: .kg, step: 2.5))?.short == "Set 1 of 2: 27.5 kg × 8")
    }
}

private extension NextTarget.Target {
    var short: String { "Set \(set) of \(of): \(headline)" }
}
