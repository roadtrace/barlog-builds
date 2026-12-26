import SwiftUI
import UIKit
import ImageIO

/// Reads the bundled exercise pictures off the main thread, at the size that is shown.
@MainActor
enum LibraryPictures {
    private static let cache = NSCache<NSString, UIImage>()

    static func cached(_ name: String, pixels: Int) -> UIImage? { cache.object(forKey: "\(name)@\(pixels)" as NSString) }

    static func image(_ name: String, pixels: Int) async -> UIImage? {
        if let image = cached(name, pixels: pixels) { return image }
        guard let url = ExerciseLibrary.picture(name), let image = await decode(url, pixels: pixels) else { return nil }
        cache.setObject(image, forKey: "\(name)@\(pixels)" as NSString)
        return image
    }

    @concurrent private static func decode(_ url: URL, pixels: Int) async -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

struct LibraryImage: View {
    let name: String
    let pixels: Int
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFit() } else { Color.clear }
        }
        .task(id: name) { image = await LibraryPictures.image(name, pixels: pixels) }
        .accessibilityHidden(true)
    }
}

/// Small picture for list rows.
struct LibraryThumb: View {
    let exercise: LibraryExercise

    var body: some View {
        LibraryImage(name: exercise.pictures.last ?? "", pixels: 132)
            .padding(3)
            .frame(width: 44, height: 44)
            .background(Color.ink(0.07), in: .rect(cornerRadius: 10))
    }
}

/// The start and finish pictures, fading into each other. A tap on a label stops the change and keeps that picture.
struct ExerciseMotion: View {
    let exercise: LibraryExercise
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var finish = false
    @State private var playing = true

    private var both: Bool { exercise.pictures.count > 1 }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                LibraryImage(name: exercise.pictures.first ?? "", pixels: 1100).opacity(both && finish ? 0 : 1)
                if both { LibraryImage(name: exercise.pictures[1], pixels: 1100).opacity(finish ? 1 : 0) }
            }
            .frame(maxWidth: .infinity).frame(height: 290)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: finish)
            if both {
                HStack(spacing: 8) { label("Start", selected: !finish) { show(false) }; label("Finish", selected: finish) { show(true) } }
            }
        }
        .padding(.vertical, 12)
        .task(id: playing) {
            guard both, playing, !reduceMotion else { return }
            while true {
                try? await Task.sleep(for: .seconds(1.4))
                if Task.isCancelled { return }
                finish.toggle()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pictures of \(exercise.name)")
    }

    private func show(_ end: Bool) {
        Haptics.selection()
        playing = false
        finish = end
    }

    private func label(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? Color.inkText : Theme.secondary)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Color.ink(selected ? 0.16 : 0.06), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// "How to do it" with numbered steps, then the tips.
struct LibraryGuide: View {
    let exercise: LibraryExercise

    var body: some View {
        Section {
            ForEach(Array(exercise.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(index + 1)").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 24, height: 24).background(Color.ink(0.1), in: .circle)
                    Text(step)
                }
                .accessibilityElement(children: .combine)
            }
        } header: { header("How to do it") }
        if !exercise.tips.isEmpty {
            Section {
                ForEach(exercise.tips, id: \.self) { Text($0) }
            } header: { header("Tips") }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
    }
}

/// The credit RepDB asks for.
struct LibraryCredit: View {
    var body: some View {
        Link(ExerciseLibrary.credit, destination: ExerciseLibrary.creditURL)
            .font(.footnote).tint(Theme.secondary)
    }
}

/// Choose which library exercise belongs to one of your exercises. Name, sets and notes stay as they are.
struct LibraryPickerSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let exerciseId: String
    @State private var query = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let error { ErrorText(text: error) }
                ForEach(Catalog.searchLibrary(query).filter { $0.info != nil }) { entry in
                    Button { choose(entry) } label: {
                        HStack(spacing: 12) {
                            if let info = entry.info { LibraryThumb(exercise: info) }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name).foregroundStyle(Color.inkText)
                                Text(entry.primary.joined(separator: ", ")).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
            }
            .overlay { if busy { ProgressView() } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search the library")
            .navigationTitle("Choose Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.disabled(busy).accessibilityLabel("Cancel").tint(.primary)
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func choose(_ entry: CatalogEntry) {
        let id = exerciseId
        submit($busy, $error) {
            try await app.run { d, clock in try d.linkCatalog(exercise: id, to: entry.id, clock) }
            Haptics.success()
            dismiss()
        }
    }
}
