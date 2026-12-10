import ActivityKit
import Foundation

/// Compiled into both the app and the widget extension. Same names and fields as the web app's
/// Live Activities (ios/App/App/SessionActivity.swift).
struct SessionActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Start of the running clock: now minus the elapsed time (so pauses are already removed).
        var startedAt: Date
        /// Elapsed seconds; shown as a fixed time while paused.
        var elapsed: TimeInterval
        var paused: Bool
        /// Set only while the "No new set for 10 minutes" reminder can show (the activity goes stale).
        var inactivityPeriodMs: Double? = nil
    }
    var sessionID: String
    var name: String
    var symbol: String
}

struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var endsAt: Date
        var startedAt: Date? = nil
    }
    var startedAt: Date
}
