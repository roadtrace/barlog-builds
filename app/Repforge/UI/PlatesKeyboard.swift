import SwiftUI
import UIKit

// Plates keyboard: gyms (bar weight and the plates the gym has) and the tile keyboard of the entry sheet.
// Gyms live on this device only, as JSON in UserDefaults (like multisets). They are not part of backups.

// MARK: Model

struct PlateGym: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var unit: WeightUnit
    /// Bar, sled or machine weight in `unit`. 0 means none.
    var startingWeight: Double
    /// Plate weights in `unit`, sorted ascending, unique.
    var plates: [Double]

    static func blank() -> PlateGym {
        PlateGym(id: IDs.make(), name: "", unit: .lb, startingWeight: 0, plates: [])
    }

    /// Starting weight plus 2 x the sum of plate x count (a plate goes on both sides), in the gym's unit.
    func total(counts: [Double: Int]) -> Double {
        startingWeight + 2 * counts.reduce(0.0) { $0 + $1.key * Double($1.value) }
    }

    var subtitle: String {
        let count = plates.count == 1 ? "1 plate" : "\(plates.count) plates"
        return "Start \(Units.numberString(startingWeight)) \(unit.rawValue) · \(count)"
    }

    static func presets(for unit: WeightUnit) -> [Double] {
        unit == .lb ? [1, 2.5, 5, 10, 25, 35, 45, 100] : [0.5, 1.25, 2.5, 5, 10, 15, 20, 25]
    }
}

/// One tap on a plate tile, kept for Undo.
struct PlateTap: Equatable {
    let plate: Double
    let delta: Int
}

/// Saved gyms and the default gym.
@MainActor @Observable
final class PlateGymStore {
    static let shared = PlateGymStore()
    private static let gymsKey = StoredNames.plateGymsKey
    private static let defaultKey = StoredNames.plateGymDefaultKey

    private(set) var gyms: [PlateGym]
    private(set) var defaultId: String?

    var defaultGym: PlateGym? { gyms.first { $0.id == defaultId } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.gymsKey),
           let decoded = try? JSONDecoder().decode([PlateGym].self, from: data) {
            gyms = decoded
        } else {
            gyms = []
        }
        let stored = UserDefaults.standard.string(forKey: Self.defaultKey)
        defaultId = gyms.contains { $0.id == stored } ? stored : gyms.first?.id
    }

    /// Adds or replaces a gym. The first gym, or a gym saved with `makeDefault`, becomes the default.
    func save(_ gym: PlateGym, makeDefault: Bool) {
        if let i = gyms.firstIndex(where: { $0.id == gym.id }) { gyms[i] = gym } else { gyms.append(gym) }
        if makeDefault || defaultGym == nil { defaultId = gym.id }
        persist()
    }

    func remove(_ id: String) {
        gyms.removeAll { $0.id == id }
        if defaultId == id { defaultId = gyms.first?.id }
        persist()
    }

    func setDefault(_ id: String) {
        guard gyms.contains(where: { $0.id == id }) else { return }
        defaultId = id
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(gyms) { UserDefaults.standard.set(data, forKey: Self.gymsKey) }
        if let defaultId { UserDefaults.standard.set(defaultId, forKey: Self.defaultKey) } else { UserDefaults.standard.removeObject(forKey: Self.defaultKey) }
    }
}

// MARK: Settings page

/// Settings -> Plates Keyboard: the list of gyms. Tap a gym to edit it.
struct PlatesSettingsPage: View {
    private let store = PlateGymStore.shared
    @State private var editing: PlateGym?
    @State private var pendingDelete: PlateGym?

    var body: some View {
        List {
            if store.gyms.isEmpty {
                Section {
                    VStack(spacing: 6) {
                        Text("No gyms yet").font(.headline)
                        Text("Add your gym's plates to log plate-loaded weight with a tap.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            }
            Section {
                ForEach(store.gyms) { gym in
                    Button { editing = gym } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(gym.name).foregroundStyle(.primary)
                                Text(gym.subtitle).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if gym.id == store.defaultId { Text("Default").foregroundStyle(Theme.green) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button("Delete", role: .destructive) { pendingDelete = gym }
                    }
                    .swipeActions(edge: .leading) {
                        if gym.id != store.defaultId {
                            Button("Make Default") { store.setDefault(gym.id) }.tint(Theme.green)
                        }
                    }
                    .contextMenu {
                        if gym.id != store.defaultId {
                            Button { store.setDefault(gym.id) } label: { Label("Make Default", systemImage: "checkmark.circle") }
                        }
                        Button(role: .destructive) { pendingDelete = gym } label: { Label("Delete", systemImage: "trash") }.tint(.red)
                    }
                }
                Button { editing = PlateGym.blank() } label: {
                    Label { Text("New Gym").foregroundStyle(.primary) } icon: { Image(systemName: "plus.circle.fill").foregroundStyle(Theme.green) }
                }
            } footer: {
                Text("Each plate counts on both sides: the weight is the starting weight plus 2 × the plates you tap.")
            }
        }
        .navigationTitle("Plates Keyboard")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { gym in
            PlateGymEditor(gym: gym)
        }
        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
        .alert("Delete this gym?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
               presenting: pendingDelete) { gym in
            Button("Delete", role: .destructive) { store.remove(gym.id); pendingDelete = nil }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { gym in
            Text("\"\(gym.name)\" is removed from this device. Logged sets are not changed.")
        }
        .tint(.primary)
    }
}

/// The gyms page in its own sheet (from the entry sheet's Plates menu).
struct PlatesGymsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PlatesSettingsPage()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: { ConfirmMark() }
                            .buttonStyle(.glassProminent).tint(Theme.green).accessibilityLabel("Done")
                    }
                }
        }
    }
}

// MARK: Editor

/// New gym or edit gym.
struct PlateGymEditor: View {
    let gym: PlateGym
    var onSaved: (PlateGym) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    private let store = PlateGymStore.shared

    @State private var name = ""
    @State private var unit: WeightUnit = .lb
    @State private var startText = ""
    @State private var selected: Set<Double> = []
    @State private var makeDefault = false
    @State private var prepared = false
    @State private var askPlate = false
    @State private var plateText = ""
    @State private var plateError: String?

    private var isNew: Bool { !store.gyms.contains { $0.id == gym.id } }

    /// nil when the text is not a valid weight; empty means 0.
    private var startValue: Double? {
        let text = startText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if text.isEmpty { return 0 }
        guard let value = Double(text), value >= 0, value <= 10_000 else { return nil }
        return Units.rounded(value, places: 4)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !selected.isEmpty && startValue != nil
    }

    private var presets: [Double] { PlateGym.presets(for: unit) }
    private var custom: [Double] { selected.filter { !presets.contains($0) }.sorted() }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Gym", text: $name)
                        .accessibilityLabel("Gym name")
                    Picker("Unit", selection: $unit) {
                        Text("lb").tag(WeightUnit.lb)
                        Text("kg").tag(WeightUnit.kg)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    HStack {
                        Text("Starting Weight")
                        TextField("0", text: $startText)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .accessibilityLabel("Starting weight")
                        Text(unit.rawValue).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Bar, sled or machine weight. Use 0 for none.")
                }
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                        ForEach(presets, id: \.self) { plate in plateChip(plate) }
                        ForEach(custom, id: \.self) { plate in plateChip(plate) }
                    }
                    .padding(.vertical, 4)
                    Button {
                        plateText = ""
                        plateError = nil
                        askPlate = true
                    } label: {
                        Label { Text("Add Plate…").foregroundStyle(.primary) } icon: { Image(systemName: "plus.circle.fill").foregroundStyle(Theme.green) }
                    }
                } header: {
                    Text("Plates")
                } footer: {
                    if let plateError { Text(plateError).foregroundStyle(Theme.red) } else { Text("Tap a plate to add or remove it. Pick at least one.") }
                }
                Section {
                    Toggle("Make Default", isOn: $makeDefault).tint(Theme.green)
                }
            }
            .navigationTitle(isNew ? "New Gym" : "Edit Gym")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Cancel").tint(.primary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) { ConfirmMark() }
                        .buttonStyle(.glassProminent).tint(Theme.green)
                        .disabled(!canSave)
                        .accessibilityLabel("Save gym")
                }
            }
            .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
            .alert("Add Plate", isPresented: $askPlate) {
                TextField("Weight", text: $plateText).keyboardType(.decimalPad)
                Button("Add") { addPlate() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Weight of one plate in \(unit.rawValue).")
            }
            .tint(.primary)
            .onAppear {
                guard !prepared else { return }
                prepared = true
                name = gym.name
                unit = gym.unit
                startText = gym.startingWeight == 0 ? "" : Units.numberString(gym.startingWeight)
                selected = Set(gym.plates)
                makeDefault = store.defaultId == gym.id || (isNew && store.gyms.isEmpty)
            }
        }
    }

    private func plateChip(_ plate: Double) -> some View {
        let on = selected.contains(plate)
        return Button {
            if on { selected.remove(plate) } else { selected.insert(plate) }
            Haptics.selection()
        } label: {
            Text(Units.numberString(plate))
                .font(.system(size: 16, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(on ? Theme.green : Color.ink(0.08), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(Units.numberString(plate)) \(unit.rawValue) plate")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func addPlate() {
        let text = plateText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text), value > 0, value <= 1000 else {
            plateError = "Enter a plate weight above 0."
            return
        }
        plateError = nil
        selected.insert(Units.rounded(value, places: 4))
    }

    private func save() {
        guard canSave, let start = startValue else { return }
        let saved = PlateGym(id: gym.id, name: name.trimmingCharacters(in: .whitespaces), unit: unit,
                             startingWeight: start, plates: selected.sorted())
        store.save(saved, makeDefault: makeDefault)
        onSaved(saved)
        dismiss()
    }
}

// MARK: Keyboard panel

/// The tile row and the bar under the entry sheet, in place of the system keyboard.
struct PlatesPanel: View {
    let gym: PlateGym
    let counts: [Double: Int]
    let canUndo: Bool
    let onTap: (Double, Int) -> Void
    let onKeyboard: () -> Void
    let onUndo: () -> Void

    /// Height of the whole panel in points, about the system number pad's height on iOS 26
    /// (tiles 216, gap 8, bar 40, top padding 10, bottom padding 8).
    static let height: CGFloat = 282
    /// The sheet's bottom safe area (home indicator) on Face ID iPhones; the panel sits above it.
    static let bottomInset: CGFloat = 34
    private static let tileHeight: CGFloat = 216

    private static let tileFill = Color(dark: 0x58585C, light: 0xD1D1D6)

    var body: some View {
        VStack(spacing: 8) {
            if gym.plates.count <= 7 {
                HStack(spacing: 6) {
                    ForEach(gym.plates, id: \.self) { plate in tile(plate).frame(maxWidth: .infinity) }
                }
                .frame(height: Self.tileHeight)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(gym.plates, id: \.self) { plate in tile(plate).frame(width: 52) }
                    }
                }
                .frame(height: Self.tileHeight)
            }
            HStack {
                Button(action: onKeyboard) {
                    Image(systemName: "keyboard").font(.system(size: 20)).frame(width: 56, height: 36).contentShape(Rectangle())
                }
                .accessibilityLabel("Show keyboard")
                Spacer()
                Button(action: onUndo) {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 19)).frame(width: 56, height: 36).contentShape(Rectangle())
                }
                .disabled(!canUndo)
                .opacity(canUndo ? 1 : 0.35)
                .accessibilityLabel("Undo last plate")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.inkText.opacity(0.8))
            .frame(height: 40)
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(height: Self.height)
    }

    private func tile(_ plate: Double) -> some View {
        let count = counts[plate] ?? 0
        let label = Units.numberString(plate)
        return VStack(spacing: 0) {
            Button { onTap(plate, 1) } label: {
                Group {
                    if count > 0 {
                        Text("\(count)").font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
                            .frame(width: 22, height: 22).background(Color.white, in: .circle)
                    } else {
                        Image(systemName: "plus").font(.system(size: 18))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Add \(label) plate")
            Text(label).font(.system(size: 22)).lineLimit(1).minimumScaleFactor(0.6)
                .frame(height: 28).accessibilityHidden(true)
            Button { onTap(plate, -1) } label: {
                Image(systemName: "minus").font(.system(size: 18))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Remove \(label) plate")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.inkText.opacity(0.7))
        .background(Self.tileFill, in: .rect(cornerRadius: 6))
    }
}

// MARK: - Plates as the weight field's keyboard

/// The plate tiles replace the system keyboard of the entry popup's weight field (UIKit `inputView`),
/// the way the original does it. iOS then sizes and animates the tiles like a keyboard, so the popup
/// keeps its normal layout. Builds 108-111 put the tiles inside the popup and had to resize it, which
/// iOS 26 does not do reliably while a sheet is open: the rows were cut.
@MainActor
@Observable
final class PlatesInput {
    static let shared = PlatesInput()

    /// The gym whose plates show; nil when the plates keyboard is off.
    private(set) var gym: PlateGym?
    private(set) var counts: [Double: Int] = [:]
    private(set) var history: [PlateTap] = []
    /// True while the tiles are the weight field's keyboard.
    private(set) var isShowing = false

    @ObservationIgnored private var weight: Binding<String>?
    @ObservationIgnored private var unit: WeightUnit = .lb
    /// The weight text the plates wrote last; any other text means it was changed another way.
    @ObservationIgnored private var lastWritten: String?
    /// The text field that began editing last (from CaretAtEnd's notification).
    @ObservationIgnored private weak var current: UITextField?
    @ObservationIgnored private weak var installedOn: UITextField?
    /// One-shot: the next field that begins editing is the weight field the popup just focused.
    @ObservationIgnored private var armed = false
    @ObservationIgnored private var container: UIInputView?
    @ObservationIgnored private var host: UIHostingController<PlatesInputView>?

    /// Panel height above the home indicator: the panel itself.
    static let keyboardHeight: CGFloat = PlatesPanel.height

    func didBegin(_ field: UITextField) {
        current = field
        if armed {
            armed = false
            install(on: field)
        }
    }

    /// Starts the plates for a gym. `weightFocused` says whether the weight field already has the
    /// keyboard; otherwise the caller focuses it and the tiles attach when it begins editing.
    func start(gym: PlateGym, weight: Binding<String>, unit: WeightUnit, weightFocused: Bool) {
        self.gym = gym
        self.weight = weight
        self.unit = unit
        clearCounts()
        if weightFocused, let field = current, field.isFirstResponder {
            install(on: field)
        } else {
            armed = true
        }
    }

    /// The system keyboard comes back (keyboard button, another field, popup closed).
    func stop() {
        armed = false
        if let field = installedOn {
            field.inputView = nil
            field.reloadInputViews()
        }
        installedOn = nil
        isShowing = false
    }

    /// The popup closed: forget everything.
    func end() {
        stop()
        gym = nil
        weight = nil
        clearCounts()
    }

    func setUnit(_ unit: WeightUnit) { self.unit = unit }

    func updateGym(_ gym: PlateGym?) {
        guard let current = self.gym else { return }
        if let gym, gym.id == current.id, gym == current { return }
        if let gym { self.gym = gym; clearCounts() } else { end() }
    }

    /// Called when the weight text changes: typed, stepped or converted values reset the counts.
    func weightChanged(_ text: String) {
        if text != lastWritten { clearCounts() }
    }

    func tap(_ plate: Double, _ delta: Int) {
        let next = (counts[plate] ?? 0) + delta
        guard next >= 0 else { return }   // "-" at 0 does nothing
        counts[plate] = next
        history.append(PlateTap(plate: plate, delta: delta))
        Haptics.selection()
        Sounds.play(.tick)
        write()
    }

    func undo() {
        guard let last = history.popLast() else { return }
        counts[last.plate] = max(0, (counts[last.plate] ?? 0) - last.delta)
        Haptics.selection()
        Sounds.play(.tick)
        write()
    }

    private func clearCounts() {
        counts = [:]
        history = []
        lastWritten = nil
    }

    /// Weight = start + 2 x plates, in the gym's unit, converted to the popup's unit.
    private func write() {
        guard let gym, let weight else { return }
        let total = Units.rounded(gym.total(counts: counts), places: 4)
        let text = Units.convert(Units.numberString(total), from: gym.unit, to: unit)
        lastWritten = text
        weight.wrappedValue = text
    }

    private func install(on field: UITextField) {
        field.inputView = keyboardView()
        field.reloadInputViews()
        installedOn = field
        isShowing = true
    }

    /// A keyboard-style container (system keyboard background) holding the SwiftUI tiles, sized by
    /// its constraints so it sits above the home indicator like the system keyboard.
    private func keyboardView() -> UIInputView {
        if let container { return container }
        let box = UIInputView(frame: CGRect(x: 0, y: 0, width: 0, height: Self.keyboardHeight), inputViewStyle: .keyboard)
        box.allowsSelfSizing = true
        let hosting = UIHostingController(rootView: PlatesInputView())
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 6),
            hosting.view.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6),
            hosting.view.topAnchor.constraint(equalTo: box.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: box.safeAreaLayoutGuide.bottomAnchor),
            hosting.view.heightAnchor.constraint(equalToConstant: Self.keyboardHeight),
        ])
        container = box
        host = hosting
        return box
    }
}

/// The tiles shown as the weight field's keyboard; reads the shared plates state.
struct PlatesInputView: View {
    private let input = PlatesInput.shared

    var body: some View {
        if let gym = input.gym {
            PlatesPanel(gym: gym, counts: input.counts, canUndo: !input.history.isEmpty,
                        onTap: { input.tap($0, $1) }, onKeyboard: { input.stop() }, onUndo: { input.undo() })
        } else {
            Color.clear.frame(height: PlatesInput.keyboardHeight)
        }
    }
}
