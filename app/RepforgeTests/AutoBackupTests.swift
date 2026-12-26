import Testing
import Foundation
@testable import Repforge

/// Automatic backup in a temporary folder with made-up data. "now" starts on 2023-11-14 at 22:21:40 UTC.
@MainActor
struct AutoBackupTests {
    private static let day: Int64 = 86_400_000

    private func clock(_ days: Int64 = 0, seconds: Int64 = 0) -> Clock {
        Clock(now: 1_700_000_500_000 + days * Self.day + seconds * 1000, zone: TimeZone(secondsFromGMT: 0)!)
    }

    private func makeFolder() throws -> BackupFolder {
        let url = FileManager.default.temporaryDirectory.appending(path: "backup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return BackupFolder(url: url, name: "App")
    }

    private func all(_ folder: BackupFolder) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)).sorted()
    }

    private func text(_ folder: BackupFolder, _ file: String) throws -> String {
        String(decoding: try Data(contentsOf: folder.url.appending(path: file)), as: UTF8.self)
    }

    private func write(_ folder: BackupFolder, _ file: String, _ bytes: Data = Data("mine".utf8)) throws {
        try bytes.write(to: folder.url.appending(path: file))
    }

    private func makeSettings() throws -> UserDefaults { try #require(UserDefaults(suiteName: "backup-tests-\(UUID().uuidString)")) }

    // MARK: Files

    @Test func oneFilePerDay() throws {
        let folder = try makeFolder()
        var memory = try folder.save(Data("a".utf8), sets: 10, memory: .init(), clock())
        memory = try folder.save(Data("b".utf8), sets: 11, memory: memory, clock(seconds: 60))
        #expect(try all(folder) == ["App-auto-2023-11-14.json"])
        #expect(try text(folder, "App-auto-2023-11-14.json") == "b")
        memory = try folder.save(Data("c".utf8), sets: 12, memory: memory, clock(1))
        #expect(try all(folder) == ["App-auto-2023-11-14.json", "App-auto-2023-11-15.json"])
        #expect(memory == .init(file: "App-auto-2023-11-15.json", small: false, most: 12))
    }

    @Test func onlyOldAutomaticFilesAreDeleted() throws {
        let folder = try makeFolder()
        let others = ["2023-notes.txt", "App-2023-01-01.json", "App-auto-2020-01-01.csv", "App-auto-2020-01-01-copy.json", "App-auto-notes.json",
                      "Other-auto-2020-01-01.json", "x-App-auto-2020-01-01.json"]
        for file in others { try write(folder, file) }
        var memory = BackupFolder.Memory()
        for i in 0..<13 { memory = try folder.save(Data("\(i)".utf8), sets: 10, memory: memory, clock(Int64(i))) }
        let own = try folder.files()
        #expect(own.count == BackupFolder.keep)
        #expect(own.first == "App-auto-2023-11-17.json" && own.last == "App-auto-2023-11-26.json")
        #expect(try all(folder).filter { !own.contains($0) } == others.sorted())
        for file in others { #expect(try text(folder, file) == "mine") }
    }

    @Test func farFewerSetsNeverReplaceOrDelete() throws {
        let folder = try makeFolder()
        var memory = BackupFolder.Memory()
        for i in 0..<10 { memory = try folder.save(Data("good\(i)".utf8), sets: 100, memory: memory, clock(Int64(i))) }
        let good = try folder.files()
        // The same day, then later days, with only a few sets.
        memory = try folder.save(Data("few".utf8), sets: 3, memory: memory, clock(9, seconds: 60))
        #expect(memory.small && memory.most == 100 && memory.file == "App-auto-2023-11-23-222240.json")
        memory = try folder.save(Data("few2".utf8), sets: 4, memory: memory, clock(9, seconds: 120))   // no new file each time
        for i in 10..<14 { memory = try folder.save(Data("few".utf8), sets: 5, memory: memory, clock(Int64(i))) }
        #expect(try folder.files().count == 15)
        for (i, file) in good.enumerated() { #expect(try text(folder, file) == "good\(i)") }
        // The data is back: normal again.
        memory = try folder.save(Data("back".utf8), sets: 100, memory: memory, clock(14))
        #expect(!memory.small)
        #expect(try folder.files().count == BackupFolder.keep)
    }

    @Test(arguments: [(50, false), (49, true), (100, false), (101, false)])
    func halfIsTheLimit(sets: Int, small: Bool) throws {
        #expect(try makeFolder().save(Data("a".utf8), sets: sets, memory: .init(most: 100), clock()).small == small)
    }

    @Test func aFolderWithEarlierBackupsIsRespected() throws {
        let folder = try makeFolder()
        #expect(folder.mostSets() == 0)
        try write(folder, "App-2023-01-01.json")          // not an automatic file
        #expect(folder.mostSets() == 0)
        try write(folder, "App-auto-2023-01-01.json", Fixture.json())
        #expect(folder.mostSets() == 1)
        try write(folder, "App-auto-2023-01-02.json", Data(repeating: 65, count: 100_000))
        #expect(folder.mostSets() == .max)                 // unreadable: delete nothing
        let memory = try folder.save(Data("a".utf8), sets: 5000, memory: .init(most: folder.mostSets()), clock())
        #expect(memory.small)
    }

    // MARK: Turning on, saving and failing

    @Test func aBackupCanBeImportedAgain() async throws {
        let folder = try makeFolder(), defaults = try makeSettings(), backup = AutoBackup(defaults: defaults)
        let data = try Fixture.backup().data
        #expect(backup.summary == "Off")
        await backup.run(data, appVersion: "1", clock: clock())
        #expect(try all(folder).isEmpty)
        try await backup.use(folder.url)
        await backup.run(data, appVersion: "1", clock: clock())
        #expect(backup.state?.problem == nil && backup.state?.savedAt != nil && backup.state?.changed == false && backup.summary == "On")
        let file = try #require(try all(folder).first)
        #expect(file == "\(Brand.name)-auto-2023-11-14.json")
        #expect(try BackupValidator.parse(Data(contentsOf: folder.url.appending(path: file))).data == data)
        // After a restart of the app the setting is still there and still works.
        let later = AutoBackup(defaults: defaults)
        #expect(later.state == backup.state)
        later.dataChanged()
        await later.run(data, appVersion: "1", clock: clock(1))
        #expect(try all(folder).count == 2)
        later.turnOff()
        #expect(AutoBackup(defaults: defaults).state == nil)
        #expect(try all(folder).count == 2)
    }

    @Test func nothingIsSavedWithoutAChange() async throws {
        let folder = try makeFolder(), backup = AutoBackup(defaults: try makeSettings())
        let data = try Fixture.backup().data
        try await backup.use(folder.url)
        await backup.run(data, appVersion: "1", clock: clock())
        await backup.run(data, appVersion: "1", clock: clock(1))
        #expect(try all(folder).count == 1)
        await backup.run(data, appVersion: "1", clock: clock(1), force: true)   // Back Up Now
        #expect(try all(folder).count == 2)
    }

    @Test func anEmptyAppSavesNothing() async throws {
        let folder = try makeFolder(), backup = AutoBackup(defaults: try makeSettings())
        var data = try Fixture.backup().data
        data.sets = []
        try await backup.use(folder.url)
        await backup.run(data, appVersion: "1", clock: clock())
        #expect(try all(folder).isEmpty && backup.state?.problem == nil)
        await backup.run(data, appVersion: "1", clock: clock(), force: true)
        #expect(try all(folder).isEmpty && backup.state?.problem != nil)
    }

    @Test func aMissingFolderIsReportedAndTriedAgain() async throws {
        let folder = try makeFolder(), backup = AutoBackup(defaults: try makeSettings())
        let data = try Fixture.backup().data
        try await backup.use(folder.url)
        try FileManager.default.removeItem(at: folder.url)
        await backup.run(data, appVersion: "1", clock: clock())
        #expect(backup.summary == "Problem" && backup.state?.changed == true && backup.state?.savedAt == nil)
        let other = try makeFolder()
        try await backup.use(other.url)
        await backup.run(data, appVersion: "1", clock: clock())
        #expect(backup.summary == "On")
        #expect(try all(other).count == 1)
    }

    /// Data that could not be imported again must not replace a good file.
    @Test func brokenDataIsNotSaved() async throws {
        let folder = try makeFolder(), backup = AutoBackup(defaults: try makeSettings())
        var data = try Fixture.backup().data
        try await backup.use(folder.url)
        await backup.run(data, appVersion: "1", clock: clock())
        let good = try text(folder, try #require(try all(folder).first))
        data.sets[0].exerciseId = "gone"
        backup.dataChanged()
        await backup.run(data, appVersion: "1", clock: clock())
        #expect(backup.state?.problem != nil)
        let files = try all(folder)
        #expect(files.count == 1)
        #expect(try text(folder, files[0]) == good)
    }
}
