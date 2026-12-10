import AppIntents
import Foundation

/// What a Live Activity button asks the app to do.
enum LiveActivityCommand: Sendable {
    case togglePause(sessionID: String)
    case finish(sessionID: String)
    case cancelRest(endsAtMs: Int64)
    case finishForgotten(sessionID: String, period: Int64)
    case keepGoing(sessionID: String, period: Int64)
}

/// The app installs its handler here. LiveActivityIntents run in the app process, so no App Group is
/// needed. In the widget process the handler is nil and `perform()` is never called.
@MainActor
enum LiveActivityBridge {
    static var handler: (@MainActor @Sendable (LiveActivityCommand) async -> Void)?
}

struct SessionControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Control Session"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @Parameter(title: "Session") var sessionID: String
    init() {}
    init(sessionID: String) { self.sessionID = sessionID }
    @MainActor func perform() async throws -> some IntentResult {
        await LiveActivityBridge.handler?(.togglePause(sessionID: sessionID))
        return .result()
    }
}

/// Finish opens the app, so it is a separate intent from the background-only pause/resume.
struct FinishSessionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Finish Session"
    static let isDiscoverable = false
    static let openAppWhenRun = true
    @Parameter(title: "Session") var sessionID: String
    init() {}
    init(sessionID: String) { self.sessionID = sessionID }
    @MainActor func perform() async throws -> some IntentResult {
        await LiveActivityBridge.handler?(.finish(sessionID: sessionID))
        return .result()
    }
}

struct FinishForgottenWorkoutIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Finish Workout"
    static let isDiscoverable = false
    static let openAppWhenRun = true
    @Parameter(title: "Session") var sessionID: String
    @Parameter(title: "Last set") var period: Double
    init() {}
    init(sessionID: String, period: Double) { self.sessionID = sessionID; self.period = period }
    @MainActor func perform() async throws -> some IntentResult {
        await LiveActivityBridge.handler?(.finishForgotten(sessionID: sessionID, period: Int64(period)))
        return .result()
    }
}

struct KeepWorkoutGoingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Keep Going"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @Parameter(title: "Session") var sessionID: String
    @Parameter(title: "Last set") var period: Double
    init() {}
    init(sessionID: String, period: Double) { self.sessionID = sessionID; self.period = period }
    @MainActor func perform() async throws -> some IntentResult {
        await LiveActivityBridge.handler?(.keepGoing(sessionID: sessionID, period: Int64(period)))
        return .result()
    }
}

struct CancelRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Cancel Rest Timer"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @Parameter(title: "Rest deadline") var restEndsAtMs: Double
    init() {}
    init(endsAt: Date) { restEndsAtMs = (endsAt.timeIntervalSince1970 * 1000).rounded() }
    @MainActor func perform() async throws -> some IntentResult {
        await LiveActivityBridge.handler?(.cancelRest(endsAtMs: Int64(restEndsAtMs)))
        return .result()
    }
}
