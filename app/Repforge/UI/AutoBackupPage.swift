import SwiftUI
import UniformTypeIdentifiers

/// Settings > Account > Automatic Backup. Own feature (AutoBackup.swift).
struct AutoBackupPage: View {
    @Environment(AppModel.self) private var app
    private let backup = AutoBackup.shared
    @State private var picking = false
    /// Earlier backups in the new folder are read first. In a cloud folder they may have to be downloaded.
    @State private var reading = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                if let state = backup.state {
                    LabeledContent("Folder", value: state.folder)
                    LabeledContent("Last backup") {
                        if backup.working {
                            ProgressView()
                        } else if let at = state.savedAt {
                            Text(at, format: .dateTime.day().month().hour().minute())
                        } else {
                            Text("None yet")
                        }
                    }
                    Button("Back Up Now") { Task { await backup.run(app.data, appVersion: app.appVersion, force: true) } }
                        .disabled(backup.working)
                    Button("Choose Another Folder") { choose() }.disabled(reading)
                    Button("Turn Off", role: .destructive) { backup.turnOff() }
                } else {
                    Button("Choose Folder") { choose() }.disabled(reading)
                }
                if reading { LabeledContent("Checking the folder…") { ProgressView() } }
                if let problem = error ?? backup.state?.problem { ErrorText(text: problem) }
            } footer: {
                Text("Saves a copy when you leave the app after a change: one file per day, the newest \(BackupFolder.keep) are kept. A folder in iCloud Drive also survives a lost phone. The files are not encrypted.")
            }
            if backup.state?.memory.small == true {
                Section {
                    Text("There are far fewer sets than in an earlier backup, so all older copies are kept.").foregroundStyle(.secondary)
                }
            }
            Section {
                Text("To restore, go back and choose Import JSON, then pick a file from this folder. It replaces the data in the app.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Automatic Backup")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): use(url)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private func choose() {
        // Demo data must not reach a real folder.
        if DemoData.isOn { use(FileManager.default.temporaryDirectory) } else { picking = true }
    }

    private func use(_ folder: URL) {
        error = nil
        reading = true
        Task {
            defer { reading = false }
            do {
                try await backup.use(folder)
                reading = false
                await backup.run(app.data, appVersion: app.appVersion)
            } catch {
                self.error = "Could not use this folder. \(error.localizedDescription)"
            }
        }
    }
}
