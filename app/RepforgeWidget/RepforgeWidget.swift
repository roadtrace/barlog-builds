import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// App green, Display P3 #3DC872.
private let timerGreen = Color(.displayP3, red: 0x3D / 255, green: 0xC8 / 255, blue: 0x72 / 255)

/// Lock screen card: nearly black, as in the wrapped PWA (user asked for darker on 2026-12-10),
/// with 15% left open so a hint of the system glass shows through.
private struct TimerCard: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(height: 44).padding(.horizontal, 14).padding(.vertical, 12)
            .activityBackgroundTint(Color.black.opacity(0.85)).activitySystemActionForegroundColor(timerGreen)
    }
}

/// The PWA's flat tinted circles and capsules. Glass on the buttons hid their icons on the lock
/// screen in build 39, so only the card keeps a hint of glass.
private extension View {
    func glassBadge<S: Shape>(_ tint: Color, in shape: S) -> some View {
        background(tint, in: shape)
    }
}

struct SessionTimer: View {
    let state: SessionActivityAttributes.ContentState
    var body: some View {
        Group {
            if state.paused {
                let seconds = Int(state.elapsed)
                Text(seconds < 3600 ? String(format: "%d:%02d", seconds / 60, seconds % 60) : String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60))
            } else {
                Text(state.startedAt, style: .timer)
            }
        }.monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).foregroundStyle(state.paused ? Color.yellow : timerGreen)
    }
}

struct SessionControls: View {
    let context: ActivityViewContext<SessionActivityAttributes>
    var body: some View {
        HStack(spacing: 10) {
            Button(intent: FinishSessionIntent(sessionID: context.attributes.sessionID)) {
                Image(systemName: "xmark").font(.system(size: 20, weight: .bold)).foregroundStyle(Color.red).frame(width: 44, height: 44)
                    .glassBadge(Color.red.opacity(0.2), in: Circle())
            }.accessibilityLabel("Finish session")
            Button(intent: SessionControlIntent(sessionID: context.attributes.sessionID)) {
                Image(systemName: context.state.paused ? "arrow.clockwise" : "pause.fill").font(.system(size: 20, weight: .bold))
                    .foregroundStyle(context.state.paused ? Color.yellow : Color.white).frame(width: 44, height: 44)
                    .glassBadge(Color.white.opacity(0.18), in: Circle())
            }.accessibilityLabel(context.state.paused ? "Resume session" : "Pause session")
            Image(systemName: context.attributes.symbol).font(.system(size: 24)).foregroundStyle(context.state.paused ? Color.gray : timerGreen).accessibilityLabel(context.attributes.name)
            Spacer()
            SessionTimer(state: context.state).font(.system(size: 32, weight: .regular)).frame(width: 136, alignment: .trailing).minimumScaleFactor(0.7)
        }.buttonStyle(.plain)
    }
}

struct RepforgeSessionWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivityAttributes.self) { context in
            Group {
                if context.isStale, !context.state.paused, let period = context.state.inactivityPeriodMs {
                    InactivityControls(sessionID: context.attributes.sessionID, period: period)
                } else { SessionControls(context: context) }
            }.modifier(TimerCard())
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    if context.isStale, !context.state.paused, let period = context.state.inactivityPeriodMs {
                        InactivityControls(sessionID: context.attributes.sessionID, period: period)
                    } else { SessionControls(context: context) }
                }
            } compactLeading: {
                Image(systemName: context.attributes.symbol).foregroundStyle(timerGreen)
            } compactTrailing: {
                SessionTimer(state: context.state).frame(maxWidth: 70)
            } minimal: {
                Image(systemName: context.state.paused ? "pause.fill" : context.attributes.symbol).foregroundStyle(context.state.paused ? Color.yellow : Color.green)
            }.keylineTint(timerGreen)
        }
    }
}

struct InactivityControls: View {
    let sessionID: String
    let period: Double
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "flag.checkered").font(.system(size: 23)).foregroundStyle(timerGreen)
                .frame(width: 44, height: 44).glassBadge(timerGreen.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("No new set for 10 minutes.").font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text("Done with your workout?").font(.system(size: 12)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(intent: FinishForgottenWorkoutIntent(sessionID: sessionID, period: period)) {
                Text("Finish").font(.system(size: 15, weight: .semibold)).foregroundStyle(timerGreen)
                    .padding(.horizontal, 12).frame(height: 44).glassBadge(timerGreen.opacity(0.18), in: Capsule())
            }.accessibilityLabel("Finish Workout at last logged set")
            Button(intent: KeepWorkoutGoingIntent(sessionID: sessionID, period: period)) {
                Image(systemName: "xmark").font(.system(size: 18)).foregroundStyle(Color.white)
                    .frame(width: 44, height: 44).glassBadge(Color.white.opacity(0.12), in: Circle())
            }.accessibilityLabel("Keep Going")
        }.buttonStyle(.plain)
    }
}

struct RestCountdown: View {
    let start: Date
    let end: Date
    var body: some View {
        Text(timerInterval: min(start, end)...end, countsDown: true).monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.7)
    }
}

struct RestProgress: View {
    let start: Date
    let end: Date
    var body: some View {
        ProgressView(timerInterval: min(start, end)...end, countsDown: true) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }.progressViewStyle(.circular).tint(timerGreen).labelsHidden()
    }
}

/// The rest is over: the countdown is replaced by "GO" and a timer counting up since the end.
private func restIsOver(_ context: ActivityViewContext<RestActivityAttributes>) -> Bool {
    context.isStale || context.state.endsAt <= Date()
}

struct RestOvertime: View {
    let end: Date
    var body: some View {
        Text("+\(Text(end, style: .timer))").monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.7)
    }
}

struct RestGo: View {
    let context: ActivityViewContext<RestActivityAttributes>
    var body: some View {
        HStack(spacing: 10) {
            Button(intent: CancelRestIntent(endsAt: context.state.endsAt)) {
                Image(systemName: "xmark").font(.system(size: 22, weight: .medium)).foregroundStyle(Color.white)
                    .frame(width: 44, height: 44).glassBadge(Color.white.opacity(0.18), in: Circle())
            }.accessibilityLabel("Cancel rest timer")
            Image(systemName: "bolt.fill").font(.system(size: 18)).foregroundStyle(Color.black)
                .frame(width: 40, height: 40).background(timerGreen, in: Circle())
            Text("GO · Next set").font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            RestOvertime(end: context.state.endsAt)
                .font(.system(size: 32, weight: .regular))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }.foregroundStyle(timerGreen).buttonStyle(.plain)
    }
}

struct RestControls: View {
    let context: ActivityViewContext<RestActivityAttributes>
    var body: some View {
        if restIsOver(context) { RestGo(context: context) } else { countdown }
    }

    @ViewBuilder private var countdown: some View {
        let start = context.state.startedAt ?? context.attributes.startedAt
        HStack(spacing: 10) {
            Button(intent: CancelRestIntent(endsAt: context.state.endsAt)) {
                Image(systemName: "xmark").font(.system(size: 22, weight: .medium)).foregroundStyle(Color.white)
                    .frame(width: 44, height: 44).glassBadge(Color.white.opacity(0.18), in: Circle())
            }.accessibilityLabel("Cancel rest timer")
            RestProgress(start: start, end: context.state.endsAt).controlSize(.large).frame(width: 40, height: 40)
            Text("Next Set").font(.system(size: 16)).lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            RestCountdown(start: start, end: context.state.endsAt)
                .font(.system(size: 32, weight: .regular))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }.foregroundStyle(timerGreen).buttonStyle(.plain)
    }
}

struct RepforgeRestWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            RestControls(context: context).modifier(TimerCard())
                .widgetURL(latestExerciseURL)
        } dynamicIsland: { context in
            let start = context.state.startedAt ?? context.attributes.startedAt
            return DynamicIsland {
                DynamicIslandExpandedRegion(.center) { RestControls(context: context) }
            } compactLeading: {
                if restIsOver(context) {
                    Image(systemName: "bolt.fill").foregroundStyle(timerGreen)
                } else {
                    RestProgress(start: start, end: context.state.endsAt).controlSize(.mini).frame(width: 18, height: 18)
                }
            } compactTrailing: {
                if restIsOver(context) {
                    RestOvertime(end: context.state.endsAt).frame(width: 65).foregroundStyle(timerGreen)
                } else {
                    RestCountdown(start: start, end: context.state.endsAt).frame(width: 65).foregroundStyle(timerGreen)
                }
            } minimal: {
                if restIsOver(context) {
                    Image(systemName: "bolt.fill").foregroundStyle(timerGreen)
                } else {
                    RestProgress(start: start, end: context.state.endsAt).controlSize(.mini).frame(width: 18, height: 18)
                }
            }
            .widgetURL(latestExerciseURL)
            .keylineTint(timerGreen)
        }
    }
}

/// Tapping the rest timer (outside its buttons) opens the app on the latest exercise's page.
/// The scheme is registered in the app's Info.plist (CFBundleURLTypes).
private let latestExerciseURL = URL(string: "repforge://latest-exercise")

@main struct RepforgeWidgets: WidgetBundle {
    var body: some Widget { RepforgeSessionWidget(); RepforgeRestWidget() }
}
