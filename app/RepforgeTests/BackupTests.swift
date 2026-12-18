import Foundation
import Testing
@testable import Repforge

@Suite struct BackupValidatorTests {
    @Test func parsesValidBackup() throws {
        let backup = try Fixture.backup()
        #expect(backup.data.workouts.first?.color == "#ff453a")
        #expect(backup.data.exercises.count == 2)
        #expect(backup.data.sets.first?.weightValue == "62.5")
        #expect(backup.data.sets.first?.weightUnit == .kg)
        #expect(backup.data.settings.first?.unit == .lb)
        #expect(backup.data.bodyWeights.first?.timeZoneOffsetMinutes == -120)
        #expect(backup.data.recordCount == 9)
    }

    @Test func roundTripKeepsEveryField() throws {
        let backup = try Fixture.backup()
        let encoded = try JSONEncoder().encode(backup)
        let again = try BackupValidator.parse(encoded)
        #expect(again == backup)
        // Optional fields that were absent stay absent (JavaScript `undefined`), not null.
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(!text.contains("null"))
    }

    @Test(arguments: [9, 11])
    func refusesOtherSchemaVersions(schema: Int) {
        #expect(throws: BackupError.self) { try BackupValidator.parse(Fixture.json(schema: schema)) }
    }

    @Test func refusesWrongFormatAndBadJSON() {
        #expect(throws: BackupError.self) { try BackupValidator.parse(Fixture.json(format: "other")) }
        #expect(throws: BackupError.self) { try BackupValidator.parse(Data("not json".utf8)) }
        #expect(throws: BackupError.self) { try BackupValidator.parse(Data(count: BackupValidator.maxBytes + 1)) }
    }

    @Test func refusesUnknownStore() {
        #expect(throws: BackupError.self) { try BackupValidator.parse(Fixture.json(extraStore: true)) }
    }

    @Test func refusesBrokenRecords() {
        // Recorded day must match time and offset.
        #expect(throws: BackupError.self) { try BackupValidator.parse(Fixture.json(setDate: "2023-11-15")) }
        #expect(throws: BackupError.self) { try BackupValidator.parse(Fixture.json(activity: "underwater-chess")) }
        #expect(throws: BackupError.self) { try BackupValidator.parse(Fixture.json(secondRunning: true)) }
        #expect(throws: BackupError.self) { try BackupValidator.parse(Fixture.json(setSession: "missing")) }
        #expect(throws: BackupError.self) { try BackupValidator.parse(Fixture.json(duplicateSet: true)) }
    }

    @Test func acceptsCompletedSession() throws {
        let backup = try BackupValidator.parse(Fixture.json(sessionStatus: "completed"))
        #expect(backup.data.sessions.first?.endedOffsetMinutes == 0)
    }
}

@Suite struct DomainTests {
    @Test func weights() {
        #expect(Units.isWeight("51.19"))
        #expect(!Units.isWeight("51.12345"))
        #expect(!Units.isWeight("1,5"))
        #expect(!Units.isWeight("-5"))
        #expect(Units.isStoredWeight("23.13310000000000000001"))
        #expect(Units.convert("100", from: .kg, to: .lb) == "220.4623")
        #expect(Units.convert("51.19", from: .lb, to: .lb) == "51.19")
        #expect(Units.display("62.5", from: .kg, to: .lb) == "137.79")
        #expect(Units.step("51.19", by: 2.5) == "53.69")
        #expect(Units.step("1", by: -5) == "0")
        #expect(Units.numberString(295) == "295")
    }

    @Test func recordedDatesUseJavaScriptOffsetSign() {
        // UTC+2 has offset -120: 22:13 UTC is 00:13 on the next day.
        #expect(Dates.recordedLocalDate(ms: 1_700_000_000_000, offsetMinutes: -120) == "2023-11-15")
        #expect(Dates.recordedLocalDate(ms: 1_700_000_000_000, offsetMinutes: 0) == "2023-11-14")
        #expect(Dates.offsetMinutes(at: 1_700_000_000_000, in: TimeZone(secondsFromGMT: 7200)!) == -120)
    }

    @Test func localDateValidation() {
        #expect(Dates.isValidLocalDate("2024-02-29"))
        #expect(!Dates.isValidLocalDate("2023-02-29"))
        #expect(!Dates.isValidLocalDate("2023-1-05"))
    }

    @Test func labels() {
        #expect(Dates.timeLabel(ms: 1_700_000_100_000, offsetMinutes: 0) == "10:15 PM")
        #expect(Dates.dayHeading("2026-10-25") == "Sun, 25 Oct 2026")
        let day: Int64 = 86_400_000
        #expect(Dates.sinceLabel(ms: 0, now: 14 * day) == "2w ago")
        #expect(Dates.sinceLabel(ms: 0, now: 40 * day) == "1mo ago")
        #expect(Dates.sinceLabel(ms: nil, now: 0) == "No sets")
    }

    @Test func activities() {
        #expect(Vocabulary.activities.count == 78)
        #expect(Vocabulary.activityKey("High Intensity Interval Training") == "high-intensity-interval-training")
        #expect(Vocabulary.activity(id: "strength-training")?.name == "Strength Training")
    }
}
