import Foundation

// Port of the date rules in src/domain/dates.ts and src/data/backup.ts.
// "Local date" is the calendar day (yyyy-MM-dd) where the set was recorded.
// Offsets follow JavaScript getTimezoneOffset(): UTC+2 is -120.
enum Dates {
    static func now() -> Int64 { milliseconds(Date()) }

    static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    /// JavaScript getTimezoneOffset() for that moment in the given time zone.
    static func offsetMinutes(at ms: Int64, in zone: TimeZone = .current) -> Int {
        -zone.secondsFromGMT(for: date(ms)) / 60
    }

    private static func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// Day of the recorded wall-clock time: the UTC day of (ms - offset minutes).
    static func recordedLocalDate(ms: Int64, offsetMinutes: Int) -> String {
        let parts = utcCalendar().dateComponents([.year, .month, .day], from: date(ms - Int64(offsetMinutes) * 60_000))
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// localDate() for a moment in the device's (or given) time zone.
    static func localDate(ms: Int64, in zone: TimeZone = .current) -> String {
        recordedLocalDate(ms: ms, offsetMinutes: offsetMinutes(at: ms, in: zone))
    }

    /// validLocalDate(): yyyy-MM-dd that names a real calendar day.
    static func isValidLocalDate(_ value: String) -> Bool {
        guard let match = value.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})/),
              let year = Int(match.1), let month = Int(match.2), let day = Int(match.3) else { return false }
        let calendar = utcCalendar()
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else { return false }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == year && back.month == month && back.day == day
    }

    /// Accepts the ISO strings JavaScript's toISOString() writes (with or without milliseconds).
    static func isValidISOTimestamp(_ value: String) -> Bool {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if withFraction.date(from: value) != nil { return true }
        return ISO8601DateFormatter().date(from: value) != nil
    }

    static func isoTimestamp(_ ms: Int64) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date(ms))
    }

    /// Wall-clock time as recorded, e.g. "2:17 PM" (en-US, like timeLabel()).
    static func timeLabel(ms: Int64, offsetMinutes: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date(ms - Int64(offsetMinutes) * 60_000))
    }

    /// Day heading of the original app, e.g. "Sun, 25 Oct 2026".
    static func dayHeading(_ localDate: String) -> String {
        guard isValidLocalDate(localDate), let parsed = parseLocalDate(localDate) else { return localDate }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, d MMM yyyy"
        return formatter.string(from: parsed)
    }

    private static func parseLocalDate(_ value: String) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return utcCalendar().date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// lastLogLabel() in src/domain/dates.ts, plus weeks ("2w ago"), which the original shows today.
    static func sinceLabel(ms: Int64?, now: Int64, zone: TimeZone = .current) -> String {
        guard let ms else { return "No sets" }
        let seconds = max(0, (now - ms) / 1000)
        let days = seconds / 86_400
        if seconds < 60 { return "\(seconds) sec ago" }
        if seconds < 3_600 { return "\(seconds / 60) min, \(seconds % 60) sec ago" }
        if localDate(ms: ms, in: zone) == localDate(ms: now, in: zone) { return "\(seconds / 3_600)h ago" }
        if days < 1 { return "Yesterday" }
        if days < 7 { return "\(days)d ago" }
        if days < 30 { return "\(days / 7)w ago" }
        if days < 365 { return "\(days / 30)mo ago" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = zone
        formatter.dateFormat = "M/d/yy"
        return formatter.string(from: date(ms))
    }

    /// Whole days since 1970-01-01 for a "YYYY-MM-DD" date (dayNumber() in streaks.ts).
    static func dayNumber(_ day: String) -> Int64 {
        guard let d = parseLocalDate(day) else { return 0 }
        return Int64((d.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// The local date `days` after `day`.
    static func addDays(_ day: String, _ days: Int) -> String {
        guard let d = parseLocalDate(day), let next = utcCalendar().date(byAdding: .day, value: days, to: d) else { return day }
        let c = utcCalendar().dateComponents([.year, .month, .day], from: next)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Formats a local date ("YYYY-MM-DD") with a date pattern, e.g. "MMMM yyyy".
    static func format(_ day: String, _ pattern: String) -> String {
        guard let d = parseLocalDate(day) else { return day }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = pattern
        return formatter.string(from: d)
    }
}
