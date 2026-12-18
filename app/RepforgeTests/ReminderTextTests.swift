import Testing
@testable import Repforge

/// Daily workout reminders: each day says how many days it has been, and no two days in a row match.
struct ReminderTextTests {
    @Test func everyReminderNamesItsDayCount() {
        for step in 0..<Notifier.reminderDaysAhead {
            let n = 3 + step
            let text = Notifier.reminderText(daysOff: n, step: step, exercise: "Bench Press")
            #expect(text.body.hasPrefix("It's been \(n) days since your last workout."))
            #expect(text.body.contains("Last time: Bench Press."))
        }
    }

    @Test func consecutiveTitlesDiffer() {
        let titles = (0..<Notifier.reminderDaysAhead).map { Notifier.reminderText(daysOff: 3 + $0, step: $0, exercise: nil).title }
        for i in 1..<titles.count { #expect(titles[i] != titles[i - 1]) }
        #expect(titles[0] == "3 days off the bar")
        #expect(titles[4] == "One week off the bar")
    }
}
