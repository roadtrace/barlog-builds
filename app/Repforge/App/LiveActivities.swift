import ActivityKit
import SwiftUI

/// Keeps the two Live Activities in step with the app state, like the web app does:
/// a session activity while a session runs, and a "Next Set" activity while the rest timer runs.
/// All ActivityKit calls run in a Task on the main actor; errors are ignored quietly.
@MainActor
final class LiveActivityController {
    static let shared = LiveActivityController()
    /// How long the rest activity stays on screen in its "GO" state after the rest ran out.
    static let overtimeLimitMs: Int64 = 30 * 60_000

    private struct Snapshot: Sendable {
        struct Session: Sendable {
            var id: String
            var name: String
            var symbol: String
            var state: SessionActivityAttributes.ContentState
            var staleDate: Date?
        }
        var session: Session?
        var restStart: Date?
        var restEnd: Date?
    }

    private var pending: Snapshot?
    private var working = false
    private var expiry: Task<Void, Never>?
    private var installedFor: ObjectIdentifier?

    /// Call on appear, on every relevant change and when the app becomes active.
    func sync(_ app: AppModel) {
        guard case .ready = app.phase else { return }
        install(app)
        pending = snapshot(app.data)
        guard !working else { return }
        working = true
        Task {
            while let next = pending {
                pending = nil
                await apply(next)
            }
            working = false
        }
        // The rest activity shows "GO" after the timer runs out and ends itself overtimeLimit later while the app is open.
        expiry?.cancel()
        let overtime = Double(Self.overtimeLimitMs) / 1000
        if let end = pending?.restEnd ?? app.data.preferences.restTimer.map({ Date(timeIntervalSince1970: Double($0.endsAtMs) / 1000) }),
           end.addingTimeInterval(overtime) > Date() {
            expiry = Task { [weak self, weak app] in
                try? await Task.sleep(for: .seconds(end.addingTimeInterval(overtime).timeIntervalSinceNow + 0.5))
                guard !Task.isCancelled, let app else { return }
                self?.sync(app)
            }
        }
    }

    func install(_ app: AppModel) {
        guard installedFor != ObjectIdentifier(app) else { return }
        installedFor = ObjectIdentifier(app)
        LiveActivityBridge.handler = { [weak app] command in
            guard let app else { return }
            await app.start()
            guard case .ready = app.phase else { return }
            do {
                switch command {
                case .togglePause(let id):
                    try await app.run { d, clock in
                        let pause = d.session(id)?.pausedAtMs == nil
                        try d.setSessionPaused(id, paused: pause, clock)
                    }
                case .finish(let id):
                    // Opens the app on the Finish Workout popup instead of finishing at once (user, 2026-12-10).
                    app.finishRequestId = id
                case .cancelRest(let ends):
                    try await app.run { d, _ in d.cancelRestTimer(endsAtMs: ends) }
                case .finishForgotten(let id, let period):
                    try await app.run { d, clock in _ = try d.finishForgottenSession(id, expectedPeriod: period, clock) }
                case .keepGoing(let id, let period):
                    try await app.run { d, _ in d.acknowledgeInactivity(id, period: period) }
                }
            } catch {
                app.show(error.localizedDescription)
            }
            // With no window open nothing else refreshes the Live Activity, so update it here.
            LiveActivityController.shared.sync(app)
        }
    }

    // MARK: Snapshot

    private func snapshot(_ data: BackupData) -> Snapshot {
        let nowMs = Dates.now()
        var result = Snapshot()
        if let s = data.runningSession {
            let elapsed = Double(SessionMath.elapsed(s, at: nowMs)) / 1000
            let paused = s.pausedAtMs != nil
            var period: Double?
            var stale: Date?
            if !paused, s.activityTypeId == Vocabulary.defaultActivityId {
                let last = WorkoutFlow.inactivityPeriod(s, data.sets)
                if s.inactivityAcknowledgedAtMs != last {
                    period = Double(last)
                    stale = Date(timeIntervalSince1970: Double(last + WorkoutFlow.inactivityMs) / 1000)
                }
            }
            result.session = .init(
                id: s.id, name: ActivitySymbol.title(s.activityTypeId), symbol: ActivitySymbol.name(s.activityTypeId),
                state: .init(startedAt: Date().addingTimeInterval(-elapsed), elapsed: elapsed, paused: paused, inactivityPeriodMs: period),
                staleDate: stale)
        }
        if let t = data.preferences.restTimer, t.endsAtMs + Self.overtimeLimitMs > nowMs {
            result.restStart = Date(timeIntervalSince1970: Double(t.startedAtMs) / 1000)
            result.restEnd = Date(timeIntervalSince1970: Double(t.endsAtMs) / 1000)
        }
        return result
    }

    // MARK: ActivityKit

    // Runs off the main actor: Activity objects are not Sendable, so they stay inside these functions.
    nonisolated private func apply(_ snap: Snapshot) async {
        await applySession(snap.session)
        await applyRest(start: snap.restStart, end: snap.restEnd)
    }

    nonisolated private func isLive<A: ActivityAttributes>(_ activity: ActivityKit.Activity<A>) -> Bool {
        activity.activityState == .active || activity.activityState == .stale
    }

    nonisolated private func applySession(_ wanted: Snapshot.Session?) async {
        var hasCurrent = false
        for activity in ActivityKit.Activity<SessionActivityAttributes>.activities {
            if let wanted, wanted.id == activity.attributes.sessionID, isLive(activity) {
                hasCurrent = true
                let old = activity.content.state
                let same = old.paused == wanted.state.paused && old.inactivityPeriodMs == wanted.state.inactivityPeriodMs
                    && abs(old.startedAt.timeIntervalSince(wanted.state.startedAt)) < 1.5
                    && (!old.paused || old.elapsed == wanted.state.elapsed)
                if !same { await activity.update(ActivityContent(state: wanted.state, staleDate: wanted.staleDate, relevanceScore: 50)) }
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        guard let wanted, !hasCurrent, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        _ = try? ActivityKit.Activity.request(
            attributes: SessionActivityAttributes(sessionID: wanted.id, name: wanted.name, symbol: wanted.symbol),
            content: ActivityContent(state: wanted.state, staleDate: wanted.staleDate, relevanceScore: 50), pushType: nil)
    }

    nonisolated private func applyRest(start: Date?, end: Date?) async {
        var hasCurrent = false
        for activity in ActivityKit.Activity<RestActivityAttributes>.activities {
            if let start, let end, isLive(activity) {
                hasCurrent = true
                let state = RestActivityAttributes.ContentState(endsAt: end, startedAt: min(start, end))
                if activity.content.state != state { await activity.update(ActivityContent(state: state, staleDate: end, relevanceScore: 100)) }
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        guard let start, let end, !hasCurrent, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let from = min(start, end)
        _ = try? ActivityKit.Activity.request(
            attributes: RestActivityAttributes(startedAt: from),
            content: ActivityContent(state: .init(endsAt: end, startedAt: from), staleDate: end, relevanceScore: 100), pushType: nil)
    }
}

/// Applied inside SystemSync. Syncs on appear, when the running session or rest timer changes,
/// when sets are added (the inactivity reminder depends on the last set) and when the app becomes active.
struct LiveActivitySync: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onAppear { LiveActivityController.shared.sync(app) }
            .onChange(of: app.data.runningSession) { LiveActivityController.shared.sync(app) }
            .onChange(of: app.data.sets.count) { LiveActivityController.shared.sync(app) }
            .onChange(of: app.data.preferences.restTimer?.endsAtMs) { LiveActivityController.shared.sync(app) }
            .onChange(of: phase) { _, now in if now == .active { LiveActivityController.shared.sync(app) } }
    }
}
