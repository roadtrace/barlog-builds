import SwiftUI

enum AppTab: Hashable {
    case sets, sessions, body, today
}

/// The original's shell: four floating glass tabs (system iOS 26 tab bar) and, above them,
/// a glass capsule with the session type and a green "New Session" pill (bottom accessory).
struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var tab: AppTab = .sets
    @State private var todayDay: String?
    @State private var newSession = false

    private var running: SessionRecord? { app.data.runningSession }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Sets", systemImage: "dumbbell.fill", value: AppTab.sets) {
                SetsTab()
            }
            // While a session runs, the original names this tab "Active" with the activity's icon.
            Tab(running == nil ? "Sessions" : "Active",
                systemImage: running.map { ActivitySymbol.name($0.activityTypeId) } ?? "stopwatch.fill",
                value: AppTab.sessions) {
                SessionsTab(openNew: $newSession)
            }
            Tab("Body", systemImage: "figure.arms.open", value: AppTab.body) {
                BodyTab()
            }
            Tab("Today", systemImage: "list.bullet.below.rectangle", value: AppTab.today) {
                TodayTab(day: $todayDay)
            }
        }
        .tabViewBottomAccessory {
            SessionAccessory { tab = .sessions; newSession = true }
        }
        // Scrolling down shrinks the tabs to one icon and moves the session bar beside it.
        .tabBarMinimizeBehavior(.onScrollDown)
        // Tapping the rest timer Live Activity opens the latest exercise's page.
        .onOpenURL { url in
            guard !WatchLink.shared.opened(url), url.host == "latest-exercise" else { return }
            app.openLatestExercise()
        }
        // Any request to open an exercise (Live Activity tap, rest timer bar tap) shows the Sets tab.
        .onChange(of: app.openExercise != nil) { _, open in if open { tab = .sets } }
        .modifier(InactivityCheck())
        .modifier(SystemSync())
        .onChange(of: app.data.runningSession?.id) { old, new in
            // A finished session opens Today on its start day, as the web app does.
            if let old, new == nil, let s = app.data.session(old), s.status == "completed" {
                todayDay = s.startedLocalDate
                tab = .today
            }
        }
        .overlay(alignment: .bottom) { NoticeOverlay().padding(.bottom, 130) }
        .animation(.snappy, value: app.notice)
        .overlay(alignment: .top) { CelebrationBanners() }
        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
        .alert("Would you like to start a Strength Training Session?",
               isPresented: Binding(get: { app.startPrompt }, set: { app.startPrompt = $0 })) {
            Button("Start Session") {
                Task {
                    do {
                        try await app.run { d, clock in _ = try d.startSession(id: IDs.make(), activityTypeId: Vocabulary.defaultActivityId, clock) }
                        Haptics.impact()
                    } catch { app.show(error.localizedDescription) }
                }
            }
            Button("Not Now") {}
        }
        .tint(.primary)
    }
}

struct PlaceholderTab: View {
    let title: String
    let stage: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView(title, systemImage: "hammer",
                                   description: Text("This screen comes in \(stage) of the native app."))
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
