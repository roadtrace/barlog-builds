import SwiftUI
import UserNotifications

/// Local notifications for the rest timer, the 10-minute inactivity check, the workout reminder and
/// the daily congratulations (WorkoutFlow.tsx and settingsNotifications.ts). Each sync replaces the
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
            await add("rest", "Next Set", "Rest is over.", at: timer.endsAtMs, now: now)
        }
        if let active = data.runningSession, active.activityTypeId == Vocabulary.defaultActivityId, active.pausedAtMs == nil {
            let period = WorkoutFlow.inactivityPeriod(active, data.sets)
            if active.inactivityAcknowledgedAtMs != period {
                await add("inactivity", "Are you done with your workout?", "No new set for 10 minutes.", at: period + 600_000, now: now)
            }
        }
        if let days = prefs.workoutReminderDays, days > 0, let latest = data.sets.map(\.performedAtMs).filter({ $0 <= now }).max() {
            await add("reminder", "Time to train", "It has been \(days) \(days == 1 ? "day" : "days") since your last workout.",
                      at: latest + Int64(days) * 86_400_000, now: now)
        }
        if prefs.streakCongratulations == true {
            let today = Dates.localDate(ms: now)
            if data.sets.contains(where: { $0.performedLocalDate == today }) {
                var parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
                parts.hour = 20
                if let at = Calendar.current.date(from: parts) {
                    await add("congratulations", "Nice work today", "Your streak continues.", at: Dates.milliseconds(at), now: now)
                }
            }
        }
    }

    private static func add(_ id: String, _ title: String, _ body: String, at ms: Int64, now: Int64) async {
        guard ms > now + 1000 else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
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
