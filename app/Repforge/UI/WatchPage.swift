import SwiftUI

/// Settings > Connect Watch. Own feature; only shown when the app has a watch connection (WatchLink.swift).
struct WatchPage: View {
    @Environment(AppModel.self) private var app
    private let link = WatchLink.shared

    var body: some View {
        List {
            Section {
                if let name = link.status.name {
                    LabeledContent(name, value: link.status.text)
                    Button("Choose Another Watch") { link.choose() }
                    Button("Disconnect", role: .destructive) { link.forget() }
                } else {
                    Button("Choose Watch") { link.choose() }
                }
            } footer: {
                Text("Opens Garmin Connect, where you pick your watch.")
            }
            Section {
                Picker("Workout", selection: Binding(get: { link.shownWorkout(in: app.data) ?? "" }, set: { link.show($0) })) {
                    ForEach(app.data.activeWorkouts, id: \.id) { Text($0.name).tag($0.id) }
                }
                .tint(Theme.secondary)
            } footer: {
                Text("The watch shows this workout. It changes when you open another workout in the app.")
            }
            if link.status.name != nil {
                Section {
                    LabeledContent("Last sets received") {
                        if let at = link.receivedAt { Text(at, format: .dateTime.hour().minute()) } else { Text("None yet") }
                    }
                    if link.unreachable { ErrorText(text: "The watch did not answer. Open the app on the watch to try again.") }
                    if let why = link.refused { ErrorText(text: "A set was not saved: \(why) It is still on the watch.") }
                } footer: {
                    Text("Sets stay on the watch until they are saved here.")
                }
            }
        }
        .navigationTitle("Connect Watch")
        .navigationBarTitleDisplayMode(.inline)
    }
}
