import Foundation
import CryptoKit

// Port of src/data/imports/repforgeCsv.ts and importRepforge.ts: the original app's set-export CSV.
// Keys and receipt IDs match the web app, so a CSV imported in either app is not imported twice.

enum RepforgeCsv {
    static let setHeaders = ["Exercise", "Date", "Repetitions", "Weight (lb)", "Weight (kg)", "Duration (seconds)", "Duration (formatted)", "Note", "Label"]
    static let sessionHeaders = ["Activity Type", "Start Date", "End Date", "Duration (seconds)", "Duration (formatted)", "Calories (kcal)",
                                 "Distance (meters)", "Source", "Location", "Notes", "Custom Metadata"]
    static let maxBytes = 20 * 1024 * 1024

    struct Row: Sendable, Equatable { var number: Int; var cells: [String]; var rowKey: String; var occurrence: Int; var error: String? }
    struct Document: Sendable { var kind: String; var fileKey: String; var rows: [Row] }
    struct Options: Sendable, Equatable { var offsetMinutes: Int; var weightPreference: WeightUnit }

    private static func fail(_ message: String) -> StoreError { StoreError(message: message) }

    /// RFC 4180 fields: quoted commas/newlines, doubled quotes, CRLF and BOM.
    static func parse(_ input: String) throws -> [[String]] {
        guard input.utf8.count <= maxBytes else { throw fail("CSV exceeds the 20 MB limit.") }
        var text = Substring(input)
        if text.first == "\u{FEFF}" { text = text.dropFirst() }
        guard !text.contains("\0") else { throw fail("CSV contains an invalid null character.") }
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false, closed = false
        func endField() { row.append(field); field = ""; closed = false }
        func endRow() throws {
            endField()
            if row.count > 1 || row.contains(where: { !$0.isEmpty }) { rows.append(row) }
            row = []
            if rows.count > 10_001 { throw fail("CSV exceeds 10,000 records.") }
        }
        let chars = Array(text.unicodeScalars)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.unicodeScalars.append("\""); i += 1 } else { quoted = false; closed = true }
                } else { field.unicodeScalars.append(c) }
            } else if c == "," { endField() }
            else if c == "\r" || c == "\n" {
                if c == "\r", i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                try endRow()
            } else if c == "\"", field.isEmpty, !closed { quoted = true }
            else {
                if closed || c == "\"" { throw fail("Invalid CSV quoting. No data was changed.") }
                field.unicodeScalars.append(c)
            }
            i += 1
        }
        if quoted { throw fail("CSV has an unterminated quoted field.") }
        if !field.isEmpty || !row.isEmpty || closed { try endRow() }
        return rows
    }

    static func nameKey(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping }
    static func looseNameKey(_ name: String) -> String { nameKey(name).replacing(/\s+/, with: " ").lowercased() }
    static func sourceName(_ row: Row) -> String { nameKey(row.cells.first ?? "") }

    static func parseOffset(_ text: String) throws -> Int {
        guard let m = text.wholeMatch(of: /([+-])(\d{2}):(\d{2})/), let h = Int(m.2), let mm = Int(m.3), mm <= 59 else {
            throw fail("Use a UTC offset such as +08:00 or -05:00.")
        }
        let minutes = h * 60 + mm
        guard minutes <= 840 else { throw fail("UTC offset must be between -14:00 and +14:00.") }
        return m.1 == "-" ? -minutes : minutes
    }

    struct Values: Sendable { var time: HistoricalTime; var reps: Int; var weightValue: String; var weightUnit: WeightUnit; var notes: String }

    static func values(_ row: Row, _ options: Options) throws -> Values {
        let c = row.cells, name = sourceName(row)
        guard c.count == 9 else { throw fail("Expected exactly nine set-export columns.") }
        guard !c.contains(where: { $0.utf16.count > 5000 }) else { throw fail("A CSV field exceeds the 5,000-character preservation limit.") }
        guard !name.isEmpty, name.utf16.count <= 120 else { throw fail("Exercise name must contain 1–120 characters.") }
        let rep = c[2].trimmingCharacters(in: .whitespaces)
        guard rep.wholeMatch(of: /\d+(?:\.0+)?/) != nil, let reps = Double(rep), reps >= 1, reps <= 10_000 else {
            throw fail("Repetitions must be an integer from 1 to 10,000 (10.0 is supported).")
        }
        let lb = c[3].trimmingCharacters(in: .whitespaces), kg = c[4].trimmingCharacters(in: .whitespaces)
        for w in [lb, kg] where !w.isEmpty && !Units.isStoredWeight(w) {
            throw fail("Invalid weight: use nonnegative decimal values up to 1,000,000 with at most 20 decimal places.")
        }
        guard !(lb.isEmpty && kg.isEmpty) else { throw fail("Both weight columns are empty.") }
        guard c[5].trimmingCharacters(in: .whitespaces).isEmpty, c[6].trimmingCharacters(in: .whitespaces).isEmpty else {
            throw fail("Duration-based records are not supported by M1.5. This record will not be imported.")
        }
        guard c[8].utf16.count <= 500 else { throw fail("Note exceeds 5,000 characters or label exceeds 500 characters.") }
        let preferred = options.weightPreference
        let unit: WeightUnit = !(preferred == .lb ? lb : kg).isEmpty ? preferred : (preferred == .lb ? .kg : .lb)
        let time = try HistoricalTime.parse(c[1].trimmingCharacters(in: .whitespaces), offsetMinutes: options.offsetMinutes)
        return Values(time: time, reps: Int(reps), weightValue: unit == .lb ? lb : kg, weightUnit: unit, notes: c[7])
    }

    /// JSON.stringify of an array of strings, byte for byte.
    static func json(_ items: [String]) -> String {
        "[" + items.map(jsonString).joined(separator: ",") + "]"
    }

    static func jsonString(_ s: String) -> String {
        var out = "\""
        for unit in s.unicodeScalars {
            switch unit {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if unit.value < 0x20 { out += String(format: "\\u%04x", unit.value) } else { out.unicodeScalars.append(unit) }
            }
        }
        return out + "\""
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func document(_ text: String) throws -> Document {
        var rows = try parse(text)
        guard !rows.isEmpty else { throw fail("CSV is empty. Choose an original \(Brand.name) export.") }
        let header = rows.removeFirst().map { $0.trimmingCharacters(in: .whitespaces) }
        func matches(_ expected: [String]) -> Bool { header.count == expected.count && Set(header).count == expected.count && expected.allSatisfy(header.contains) }
        let kind = matches(setHeaders) ? "sets" : matches(sessionHeaders) ? "sessions" : nil
        guard let kind else { throw fail("Unrecognized \(Brand.name) headers. Choose the original set-export or sessions CSV without editing its columns.") }
        let expected = kind == "sets" ? setHeaders : sessionHeaders
        let cells = rows.map { row in row.count == header.count ? expected.map { row[header.firstIndex(of: $0)!] } : row }
        let canonical = cells.map(json)
        let sorted = canonical.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
        let fileKey = sha256("[" + jsonString(kind) + "," + "[" + sorted.joined(separator: ",") + "]]")
        var occurrences: [String: Int] = [:]
        let out = cells.enumerated().map { index, c -> Row in
            let key = sha256(canonical[index])
            let occurrence = (occurrences[key] ?? 0) + 1
            occurrences[key] = occurrence
            var row = Row(number: index + 2, cells: c, rowKey: key, occurrence: occurrence)
            do {
                if kind == "sessions" { throw fail("Session records are not supported in M1.5. No sessions will be created.") }
                _ = try values(row, Options(offsetMinutes: 480, weightPreference: .lb))
            } catch { row.error = error.localizedDescription }
            return row
        }
        return Document(kind: kind, fileKey: fileKey, rows: out)
    }

    // MARK: Preview and commit (importRepforge.ts)

    struct Choices: Sendable, Equatable { var exercises: [String: String] = [:]; var rows: [String: String] = [:]; var acceptInvalid = false }
    struct ExerciseMatch: Sendable, Identifiable { var name: String; var target: String?; var candidates: [ExerciseRecord]; var needsReview: Bool; var id: String { name } }
    enum Status: String, Sendable { case add, skip, existing, review, invalid }
    struct Action: Sendable, Identifiable { var row: Row; var id: String; var status: Status; var exerciseName: String; var reason: String? }
    struct Preview: Sendable {
        var document: Document; var options: Options; var choices: Choices
        var exercises: [ExerciseMatch]; var actions: [Action]; var errors: [String]
        var invalid: Int; var matchedExercises: Int; var newExercises: Int; var newSets: Int; var skipped: Int; var unresolved: Int; var canImport: Bool
    }

    static func recordId(_ d: Document, _ r: Row) -> String { "\(d.fileKey):\(r.rowKey):\(r.occurrence)" }

    static func plan(_ document: Document, _ options: Options, _ choices: Choices, _ data: BackupData) throws -> Preview {
        guard abs(options.offsetMinutes) <= 840 else { throw fail("Invalid import timezone or weight policy.") }
        let receipts = Dictionary(data.importRecords.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var errors: [String] = []
        var counts: [String: Int] = [:], sameSourceTime: [String: Int] = [:]
        let valid = document.rows.filter { $0.error == nil }
        for row in valid {
            counts[row.rowKey, default: 0] += 1
            sameSourceTime[sourceName(row) + "\u{0}" + row.cells[1].trimmingCharacters(in: .whitespaces), default: 0] += 1
        }
        var activeNames: [String] = []
        for row in valid where receipts[recordId(document, row)] == nil && !activeNames.contains(sourceName(row)) { activeNames.append(sourceName(row)) }
        var matching: [String: ExerciseMatch] = [:]
        for name in activeNames {
            let candidates = data.exercises.filter { looseNameKey($0.name) == looseNameKey(name) }
            let exact = candidates.filter { nameKey($0.name) == name }
            let variant = activeNames.contains { $0 != name && looseNameKey($0) == looseNameKey(name) }
            let needsReview = exact.count > 1 || (exact.isEmpty && !candidates.isEmpty) || variant
            var target: String? = exact.count == 1 && !variant ? exact[0].id : (!needsReview ? "new" : nil)
            if let selected = choices.exercises[name], selected == "new" || candidates.contains(where: { $0.id == selected }) { target = selected }
            matching[name] = ExerciseMatch(name: name, target: target, candidates: candidates, needsReview: needsReview && target == nil)
        }
        let importedKeys = Set(data.sets.compactMap { $0.csvSource?.rowKey })
        let existingTimes = Set(data.sets.map { "\($0.exerciseId):\($0.performedAtMs)" })
        var incomingTimes: [String: Int] = [:]
        for row in valid where receipts[recordId(document, row)] == nil {
            let name = sourceName(row)
            guard let target = matching[name]?.target else { continue }
            let at = try values(row, options).time.performedAtMs
            incomingTimes["\(target == "new" ? "new:\(name)" : target):\(at)", default: 0] += 1
        }
        var actions: [Action] = []
        for row in document.rows {
            let id = recordId(document, row), name = sourceName(row)
            if let error = row.error { actions.append(Action(row: row, id: id, status: .invalid, exerciseName: name, reason: error)); continue }
            if let existing = receipts[id] {
                if existing.offsetMinutes != options.offsetMinutes || existing.weightPreference != options.weightPreference {
                    errors.append("This export was already processed with a different UTC offset or weight-column policy. Use the original policy; no records will be changed.")
                }
                actions.append(Action(row: row, id: id, status: .existing, exerciseName: name, reason: "This exact export record already has an import receipt."))
                continue
            }
            if choices.rows[id] == "skip" { actions.append(Action(row: row, id: id, status: .skip, exerciseName: name, reason: "Explicitly skipped by the user.")); continue }
            guard let target = matching[name]?.target else {
                actions.append(Action(row: row, id: id, status: .review, exerciseName: name, reason: "Resolve the exercise name match first.")); continue
            }
            let v = try values(row, options)
            let lb = row.cells[3].trimmingCharacters(in: .whitespaces), kg = row.cells[4].trimmingCharacters(in: .whitespaces)
            let conflict = !lb.isEmpty && !kg.isEmpty && abs((Double(kg) ?? 0) - (Double(lb) ?? 0) * Units.kilogramsPerPound) > max(0.01, (Double(kg) ?? 0) * 0.000001)
            let targetTime = "\(target == "new" ? "new:\(name)" : target):\(v.time.performedAtMs)"
            let potential = (counts[row.rowKey] ?? 0) > 1 || (sameSourceTime[name + "\u{0}" + row.cells[1].trimmingCharacters(in: .whitespaces)] ?? 0) > 1
                || (incomingTimes[targetTime] ?? 0) > 1 || importedKeys.contains(row.rowKey) || existingTimes.contains("\(target):\(v.time.performedAtMs)") || conflict
            if potential && choices.rows[id] == nil {
                actions.append(Action(row: row, id: id, status: .review, exerciseName: name, reason: conflict
                    ? "The kg/lb columns disagree. Choose which column to store, then explicitly import or skip."
                    : "Identical source rows, overlapping export, or an existing set at this time. Review instead of assuming a duplicate."))
                continue
            }
            actions.append(Action(row: row, id: id, status: .add, exerciseName: name))
        }
        let addNames = Set(actions.filter { $0.status == .add }.map(\.exerciseName))
        let newExercises = matching.values.filter { $0.target == "new" && addNames.contains($0.name) }.count
        var matched = Set(matching.values.compactMap { $0.target == "new" ? nil : $0.target })
        for a in actions where a.status == .existing {
            if let setId = receipts[a.id]?.setId, let e = data.sets.first(where: { $0.id == setId })?.exerciseId { matched.insert(e) }
        }
        let unresolved = actions.filter { $0.status == .review }.count
        let invalid = actions.filter { $0.status == .invalid }.count
        let newSets = actions.filter { $0.status == .add }.count
        if data.sets.count + newSets > 100_000 || data.exercises.count + newExercises > 100_000
            || data.importRecords.count + actions.filter({ $0.status == .add || $0.status == .skip }).count > 100_000 {
            errors.append("Import would exceed the 100,000-record backup limit.")
        }
        var unique: [String] = []
        for e in errors where !unique.contains(e) { unique.append(e) }
        let canImport = document.kind == "sets" && actions.contains { [.add, .skip, .existing].contains($0.status) }
            && unresolved == 0 && unique.isEmpty && (invalid == 0 || choices.acceptInvalid)
        return Preview(document: document, options: options, choices: choices, exercises: activeNames.compactMap { matching[$0] }, actions: actions,
                       errors: unique, invalid: invalid, matchedExercises: matched.count, newExercises: newExercises, newSets: newSets,
                       skipped: actions.filter { $0.status == .skip || $0.status == .existing }.count, unresolved: unresolved, canImport: canImport)
    }
}

extension BackupData {
    struct CsvResult: Sendable { var added: Int; var createdExercises: Int; var skipped: Int; var rejected: Int }

    /// commitRepforgeImport(): re-plans on the current data and refuses if anything changed since the preview.
    mutating func importCsv(_ preview: RepforgeCsv.Preview, baseline: [String], _ clock: Clock) throws -> CsvResult {
        guard RepforgeCsv.baseline(self) == baseline else { throw StoreError(message: "Data changed since this preview. Build a new preview before importing.") }
        let current = try RepforgeCsv.plan(preview.document, preview.options, preview.choices, self)
        guard current.canImport else { throw StoreError(message: "Resolve the preview warnings before importing. No data was changed.") }
        let now = clock.now
        var targets: [String: String] = [:]
        for match in current.exercises where current.actions.contains(where: { $0.status == .add && $0.exerciseName == match.name }) {
            if match.target != "new", let target = match.target { targets[match.name] = target; continue }
            let id = IDs.make()
            targets[match.name] = id
            exercises.append(ExerciseRecord(id: id, name: match.name, defaultPrescriptionText: "", sortOrder: Double(now + Int64(targets.count)),
                                            createdAt: now, updatedAt: now))
        }
        for action in current.actions where action.status == .add || action.status == .skip {
            var setId: String?
            if action.status == .add, let exerciseId = targets[action.exerciseName] {
                let v = try RepforgeCsv.values(action.row, current.options)
                let id = IDs.make()
                setId = id
                sets.append(SetRecord(id: id, exerciseId: exerciseId, reps: v.reps, weightValue: v.weightValue, weightUnit: v.weightUnit,
                                      performedAtMs: v.time.performedAtMs, performedLocalDate: v.time.performedLocalDate,
                                      timeZoneOffsetMinutes: v.time.timeZoneOffsetMinutes, timeZone: v.time.timeZone, notes: v.notes,
                                      csvSource: CsvSource(rowKey: action.row.rowKey, cells: action.row.cells), createdAt: now, updatedAt: now))
            }
            importRecords.append(ImportRecord(id: action.id, fileKey: current.document.fileKey, rowKey: action.row.rowKey, occurrence: action.row.occurrence,
                                              decision: action.status == .add ? "imported" : "skipped", setId: setId,
                                              offsetMinutes: current.options.offsetMinutes, weightPreference: current.options.weightPreference, createdAt: now))
        }
        return CsvResult(added: current.newSets, createdExercises: current.newExercises, skipped: current.skipped, rejected: current.invalid)
    }
}

extension RepforgeCsv {
    /// A cheap fingerprint of the rows an import reads: IDs and update times.
    static func baseline(_ d: BackupData) -> [String] {
        d.exercises.map { "e\($0.id)@\($0.updatedAt)@\($0.name)" }.sorted()
            + d.sets.map { "s\($0.id)@\($0.updatedAt)@\($0.exerciseId)@\($0.performedAtMs)" }.sorted()
            + d.importRecords.map { "r\($0.id)" }.sorted()
    }
}
