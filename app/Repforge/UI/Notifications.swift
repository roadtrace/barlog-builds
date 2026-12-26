import SwiftUI
import UserNotifications

/// Local notifications for the rest timer, the 10-minute inactivity check, and the workout
/// reminder (WorkoutFlow.tsx and settingsNotifications.ts). Each sync replaces the
/// pending requests, so a changed or cancelled timer never fires an old alert.
enum Notifier {
    static func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// Daily workout reminders: one per day from the chosen day, for this many days ahead. Each sync
    /// (every app open and every change) schedules them again from the last set, so they never run out
    /// while the app is used now and then. iOS keeps at most 64 pending notifications per app.
    static let reminderDaysAhead = 30
    private static let reminderIds = (0..<reminderDaysAhead).map { "reminder-\($0)" }
    private static let ids = ["rest", "inactivity", "reminder", "congratulations"] + reminderIds

    static func sync(_ data: BackupData, now: Int64 = Dates.now()) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        var status = await center.notificationSettings().authorizationStatus
        // A running session needs the "Are you done with your workout?" alert after 10 minutes
        // without a set: ask once (iOS shows its prompt only while the answer is not yet given).
        if status == .notDetermined, data.runningSession != nil {
            status = (try? await requestPermission()) == true ? .authorized : .denied
        }
        guard status == .authorized else { return }
        let prefs = data.preferences
        if let timer = prefs.restTimer, timer.endsAtMs > now {
            let text = restContent(data, timer)
            await add("rest", text.title, text.body, at: timer.endsAtMs, now: now, active: true)
        }
        if let active = data.runningSession, active.activityTypeId == Vocabulary.defaultActivityId, active.pausedAtMs == nil {
            let period = WorkoutFlow.inactivityPeriod(active, data.sets)
            if active.inactivityAcknowledgedAtMs != period {
                await add("inactivity", "Are you done with your workout?", "No new set for 10 minutes.", at: period + 600_000, now: now)
            }
        }
        // From the chosen day after the last set, one reminder every day at the time of that set,
        // each saying how many days it has been. A new set moves all of them.
        if let days = prefs.workoutReminderDays, days > 0, let last = data.sets.filter({ $0.performedAtMs <= now }).max(by: { $0.performedAtMs < $1.performedAtMs }) {
            let exercise = data.exercises.first(where: { $0.id == last.exerciseId })?.name
            for step in 0..<reminderDaysAhead {
                let off = days + step
                let text = reminderText(daysOff: off, step: step, exercise: exercise)
                await add(reminderIds[step], text.title, text.body, at: last.performedAtMs + Int64(off) * 86_400_000, now: now)
            }
        }
    }

    /// Reminder text for `daysOff` days without a set; `step` is 0 for the first reminder.
    /// Milestone days get their own title; other days rotate so two days in a row never match.
    static func reminderText(daysOff n: Int, step: Int, exercise: String?) -> (title: String, body: String) {
        let milestones = [7: "One week off the bar", 14: "Two weeks off — start small", 21: "Three weeks away",
                          30: "A month without a workout", 60: "Two months off — let's restart"]
        let titles = ["Your gym misses you 🏋️ Day \(n)", "\(n) days off the bar", "Day \(n) without a workout",
                      "\(n) days rested. Time to lift? 💪", "Comeback time: day \(n)", "Don't let \(n) become \(n + 1)"]
        let title = step == 0 ? "\(n) days off the bar" : milestones[n] ?? titles[step % titles.count]
        var body = "It's been \(n) \(n == 1 ? "day" : "days") since your last workout."
        if let exercise, !exercise.isEmpty { body += " Last time: \(exercise)." }
        body += n >= 7 ? " Even one set keeps the habit alive." : " One set gets you going."
        return (title, body)
    }

    /// A number that stays the same for the same text (String.hashValue changes on every launch).
    private static func stableIndex(_ text: String, _ count: Int) -> Int {
        Int(text.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) } % UInt64(count))
    }

    private static func restContent(_ data: BackupData, _ timer: RestTimer) -> (title: String, body: String) {
        let titles = ["GO time 💪", "Rest's up — lift!", "Back to the bar", "Your next set is calling", "Recharged. Let's go."]
        let title = titles[stableIndex(timer.setId, titles.count)]
        guard let set = data.sets.first(where: { $0.id == timer.setId }),
              let name = data.exercises.first(where: { $0.id == set.exerciseId })?.name else {
            return (title, "Rest is over. Next set!")
        }
        let next = data.sets.filter { $0.exerciseId == set.exerciseId && $0.performedLocalDate == set.performedLocalDate }.count + 1
        return (title, "Set \(next) of \(name) is waiting.")
    }

    private static func add(_ id: String, _ title: String, _ body: String, at ms: Int64, now: Int64, active: Bool = false) async {
        guard ms > now + 1000 else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if active { content.interruptionLevel = .active }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(ms - now) / 1000, repeats: false)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

/// Re-schedules notifications whenever the records change, and keeps the screen awake in Notepad Mode.
struct SystemSync: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .modifier(LiveActivitySync())
            .task { await AutoBackup.shared.open(app) }
            .task(id: app.data.preferences) { await Notifier.sync(app.data) }
            .task(id: app.data.sets.count) { await Notifier.sync(app.data) }
            .task(id: app.data.runningSession) { await Notifier.sync(app.data) }
            .onChange(of: app.preferences.notepadMode, initial: true) { _, on in UIApplication.shared.isIdleTimerDisabled = on == true }
            .onChange(of: phase) { _, now in
                if now == .background { AutoBackup.shared.leave(app) }
                guard now == .active else { return }
                Task { await Notifier.sync(app.data) }
                Task { await AutoBackup.shared.open(app) }
                WatchLink.shared.refresh()  // the date may have changed
            }
    }
}
