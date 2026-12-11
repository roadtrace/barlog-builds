import SwiftUI
import UserNotifications

/// Local notifications for the rest timer, the 10-minute inactivity check, and the workout
/// reminder (WorkoutFlow.tsx and settingsNotifications.ts). Each sync replaces the
/// pending requests, so a changed or cancelled timer never fires an old alert.
enum Notifier {
    static func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    private static let ids = ["rest", "inactivity", "reminder", "congratulations"]

    static func sync(_ data: BackupData, now: Int64 = Dates.now()) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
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
        if let days = prefs.workoutReminderDays, days > 0, let last = data.sets.filter({ $0.performedAtMs <= now }).max(by: { $0.performedAtMs < $1.performedAtMs }) {
            let titles = ["Your gym misses you 🏋️", "\(days) days off the bar", "Ready for a comeback?", "Your muscles are rested 💪"]
            let title = titles[stableIndex(last.id + String(last.performedAtMs), titles.count)]
            let body: String
            if let name = data.exercises.first(where: { $0.id == last.exerciseId })?.name, !name.isEmpty {
                body = "Last time: \(name). Pick up where you left off."
            } else {
                body = "It has been \(days) \(days == 1 ? "day" : "days") since your last workout. One set gets you going."
            }
            await add("reminder", title, body, at: last.performedAtMs + Int64(days) * 86_400_000, now: now)
        }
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
            .task(id: app.data.preferences) { await Notifier.sync(app.data) }
            .task(id: app.data.sets.count) { await Notifier.sync(app.data) }
            .task(id: app.data.runningSession) { await Notifier.sync(app.data) }
            .onChange(of: app.preferences.notepadMode, initial: true) { _, on in UIApplication.shared.isIdleTimerDisabled = on == true }
            .onChange(of: phase) { _, now in if now == .active { Task { await Notifier.sync(app.data) } } }
    }
}
