import SwiftUI
import UIKit

/// The set-entry sheet (QuickSetSheet.tsx), with the original's iOS 27 look
/// (measured with iph on 2026-12-09, iPhone 11, iOS 27.2.1):
/// - a partial-height system sheet with a grabber; iOS 26+ draws it as a floating glass card;
/// - reps (left, with - and +) and weight (right, with two stepper rows: kg 1 and 5, lb 2.5 and 10);
/// - chips Label, Plates, Weight, unit, Now; "Add note" and the green check pill at the bottom;
/// - both fields use the decimal pad, which opens on the reps field;
/// - a downward drag on the sheet first hides the keyboard; the next drag (or a tap outside) closes it.
struct EntrySheet: View {
    let request: EntryRequest

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private enum Field { case reps, weight, note, duration }
    @FocusState private var focus: Field?

    // A stable ID per opened sheet: a repeated tap on Save cannot record the set twice.
    @State private var draftId = IDs.make()
    @State private var reps = ""
    @State private var weight = ""
    @State private var unit: WeightUnit = .kg
    /// Weight and unit the conversion starts from, so kg -> lb -> kg returns the typed value.
    @State private var anchor: (value: String, unit: WeightUnit) = ("0", .kg)
    @State private var duration: String?
    @State private var notes = ""
    @State private var date: Date?
    @State private var showDate = false
    @State private var saving = false
    @State private var switchingUnit = false
    @State private var errorText: String?
    @State private var info: String?
    @State private var prepared = false
    // Plates keyboard (PlatesKeyboard.swift). Counts are per plate weight and reset when the sheet opens.
    private let gymStore = PlateGymStore.shared
    @State private var showPlates = false
    /// The sheet's current height. iOS keeps a presented sheet at its old height when the detent list
    /// changes (build 110: the plates pushed the rows out), so the plates move it explicitly.
    @State private var detent: PresentationDetent = .height(EntrySheet.collapsedHeight)
    @State private var plateCounts: [Double: Int] = [:]
    @State private var plateHistory: [PlateTap] = []
    /// The weight text the plates wrote last. Any other text means the user typed, so the counts are cleared.
    @State private var lastPlateWeight: String?
    @State private var showGyms = false
    @State private var newGym: PlateGym?

    /// Collapsed sheet height in points, from the reference (grabber top 631.8 pt on a 896 pt screen).
    static let collapsedHeight: CGFloat = 264

    private var exercise: ExerciseRecord? { app.data.exercise(request.exerciseId) }
    private var source: SetRecord? {
        request.repeatId.flatMap { id in app.data.set(id).flatMap { $0.exerciseId == request.exerciseId ? $0 : nil } }
    }

    var body: some View {
        VStack(spacing: 0) {
            if exercise == nil || (request.repeatId != nil && source == nil) {
                Text("Exercise or original set not found. Close this sheet to return.").foregroundStyle(Theme.red).padding(.top, 30)
            } else {
                if let info {
                    Text(info).font(.footnote).foregroundStyle(.secondary).padding(.top, 8).transition(.opacity)
                }
                if source != nil {
                    Text("Repeat set · Save records a new set at the current time. Notes start empty.")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
                }
                if duration != nil {
                    HStack {
                        Text("Duration (seconds)").foregroundStyle(.secondary)
                        TextField("60", text: Binding(get: { duration ?? "" }, set: { duration = $0 }))
                            .keyboardType(.numberPad).focused($focus, equals: .duration).multilineTextAlignment(.trailing)
                            .accessibilityLabel("Duration in seconds")
                    }
                    .padding(.top, 10)
                }
                valuesRow
                    .padding(.top, 26)
                chipsRow
                    .padding(.top, 22)
                if let errorText {
                    Text(errorText).font(.footnote).foregroundStyle(Theme.red)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }
                // Original: the line runs edge to edge.
                Divider().padding(.horizontal, -23).padding(.top, 16)
                bottomRow
                    .padding(.top, 14)
            }
            Spacer(minLength: 0)
            if platesVisible, let gym = gymStore.defaultGym {
                PlatesPanel(gym: gym, counts: plateCounts, canUndo: !plateHistory.isEmpty,
                            onTap: tapPlate, onKeyboard: showKeyboard, onUndo: undoPlate)
                    .padding(.horizontal, -12)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 23)
        .contentShape(.rect)
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
            // First pull down hides the keyboard; the system sheet drag closes the sheet after that.
            if value.translation.height > 20, focus != nil { focus = nil }
        })
        // One fixed height. Changing the detent with the keyboard (builds 31-38) left the sheet cut off
        // after the keyboard closed; the user accepts the extra space above the keyboard.
        .presentationDetents(platesVisible ? [baseDetent, platesDetent] : [baseDetent], selection: $detent)
        // Follow the plates: tall while they show, normal otherwise.
        .onChange(of: platesVisible, initial: true) { _, visible in
            let target = visible ? platesDetent : baseDetent
            if detent != target { withAnimation(.snappy) { detent = target } }
        }
        .onChange(of: baseDetent) { _, base in
            if !platesVisible, detent != base { detent = base }
        }
        // Dragging the tall sheet down to the normal height hides the plates.
        .onChange(of: detent) { _, value in
            if value == baseDetent, showPlates { withAnimation { showPlates = false } }
        }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(saving)
        .onAppear(perform: prepare)
        .onChange(of: reps) { _, value in
            // Both fields use the decimal pad (no letters), so drop anything that is not a digit here.
            let digits = value.filter(\.isWholeNumber)
            if digits != value { reps = digits }
        }
        .onChange(of: focus) { _, field in
            // The system keyboard is back (a field was tapped): the plates keyboard gives way to it.
            if field != nil, showPlates { withAnimation { showPlates = false } }
        }
        .onChange(of: gymStore.defaultGym) { _, _ in clearPlateCounts() }
        .sheet(isPresented: $showDate) {
            SetDateSheet(initial: date ?? Date()) { picked in date = picked }
        }
        .sheet(isPresented: $showGyms) { PlatesGymsSheet() }
        .sheet(item: $newGym) { gym in
            PlateGymEditor(gym: gym) { saved in pickGym(saved.id) }
        }
    }

    private var platesVisible: Bool { showPlates && gymStore.defaultGym != nil && exercise != nil }

    /// Normal height: the fixed collapsed height plus the duration row and repeat caption when shown.
    private var baseDetent: PresentationDetent {
        .height(Self.collapsedHeight + (duration != nil ? 40 : 0) + (source != nil ? 24 : 0))
    }

    /// With the plates: the normal height plus the panel and the home-indicator inset.
    private var platesDetent: PresentationDetent {
        .height(Self.collapsedHeight + (duration != nil ? 40 : 0) + (source != nil ? 24 : 0)
                + PlatesPanel.height + PlatesPanel.bottomInset)
    }

    // MARK: Rows

    private var valuesRow: some View {
        let metrics = exercise?.trackedMetrics
        return HStack(alignment: .center, spacing: 0) {
            if metrics?.reps != false {
                HStack(spacing: 0) {
                    valueField($reps, unitLabel: "rep", accessibility: "Repetitions", field: .reps)
                    Spacer(minLength: 4)
                    StepButton(symbol: "minus", accessibility: "Decrease repetitions") { stepReps(-1) }
                    StepButton(symbol: "plus", accessibility: "Increase repetitions") { stepReps(1) }
                }
                .frame(maxWidth: .infinity)
            }
            if metrics?.reps != false && metrics?.weight != false {
                Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 64).padding(.horizontal, 8)
            }
            if metrics?.weight != false {
                HStack(spacing: 0) {
                    valueField($weight, unitLabel: unit.rawValue, accessibility: "Weight", field: .weight)
                        .onChange(of: weight) { _, newValue in
                            if focus == .weight { anchor = (newValue, unit) }
                            if newValue != lastPlateWeight { clearPlateCounts() }
                        }
                    Spacer(minLength: 4)
                    VStack(spacing: 8) {
                        WeightStepRow(step: unit == .kg ? 1 : 2.5) { stepWeight($0) }
                        WeightStepRow(step: unit == .kg ? 5 : 10) { stepWeight($0) }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// No scrolling: the five chips share the popup width and shrink their text if needed.
    /// The row may use up to 12 pt more on each side than the other content, as in the original.
    private var chipsRow: some View {
        chips
            .frame(maxWidth: .infinity)
            .padding(.horizontal, -12)
    }

    private var chips: some View {
        HStack(spacing: 6) {
            Chip(title: "Label", symbol: "star.circle.fill", symbolColor: Theme.orange) { showInfo("Set labels are not available yet.") }
            platesChip
            Chip(title: "Weight", symbol: "figure.arms.open", symbolColor: .primary) { applyBodyWeight() }
            Chip(title: unit.rawValue.uppercased(), symbol: "scalemass", symbolColor: .primary) { switchUnit() }
                .disabled(switchingUnit)
            Chip(title: date == nil ? "Now" : "Date", symbol: "calendar", symbolColor: .primary) { showDate = true }
                .accessibilityLabel("Set date and time")
        }
        .font(.system(size: 15))
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    /// Tap shows the default gym's tiles; press and hold opens the dropdown: pick a gym (it becomes the default),
    /// edit gyms, or hide the tiles.
    private var platesChip: some View {
        let active = platesVisible ? gymStore.defaultGym : nil
        let title = active.map { $0.startingWeight > 0 ? "\($0.name) | \(Units.numberString($0.startingWeight))" : $0.name } ?? "Plates"
        return Menu {
            if gymStore.gyms.isEmpty {
                Button("Add a Gym…") { newGym = PlateGym.blank() }
            } else {
                ForEach(gymStore.gyms) { gym in
                    Button { pickGym(gym.id) } label: {
                        if gym.id == gymStore.defaultId { Label(gym.name, systemImage: "checkmark") } else { Text(gym.name) }
                    }
                }
                Divider()
                Button("Edit Gyms…") { showGyms = true }
                if platesVisible { Button("Hide Plates") { hidePlates() } }
            }
        } label: {
            ChipFace(title: title, symbol: "star.circle.fill", symbolColor: Theme.orange)
        } primaryAction: {
            // Tap: the default gym's tiles at once (or "add a gym" when there is none).
            // Press and hold: the dropdown above, to switch or edit gyms.
            if let gym = gymStore.defaultGym { pickGym(gym.id) } else { newGym = PlateGym.blank() }
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .layoutPriority(1)
        .accessibilityLabel(title)
    }

    private var bottomRow: some View {
        HStack(spacing: 8) {
            TextField("Add note", text: $notes, axis: .vertical)
                .lineLimit(1...3)
                .focused($focus, equals: .note)
                .submitLabel(.done)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Set note")
            Button(action: save) {
                Group {
                    if saving { ProgressView().tint(.white) } else { Image(systemName: "checkmark").font(.system(size: 21, weight: .semibold)) }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Theme.pillGreen, in: .capsule)
            }
            .buttonStyle(.plain)
            .disabled(saving)
            .accessibilityLabel("Save set")
            .frame(maxWidth: .infinity)
        }
    }

    /// Number field ("8 rep", "61.19 lb") with the decimal pad, like the original
    /// (measured: field 36.5 pt high, unit label 18 pt high, so 31 pt digits and a 15 pt unit).
    private func valueField(_ text: Binding<String>, unitLabel: String, accessibility: String, field: Field) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            TextField("0", text: text)
                // Long values ("102.25") get smaller digits so the value and unit stay on one line.
                .font(.system(size: Self.digitSize(text.wrappedValue), weight: .regular))
                .keyboardType(.decimalPad)
                .fixedSize()
                .focused($focus, equals: field)
                .accessibilityLabel(accessibility)
            Text(unitLabel).font(.system(size: 15)).lineLimit(1).fixedSize()
        }
        .lineLimit(1)
        .monospacedDigit()
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    /// 31 pt for up to 5 characters (measured), then about 3.5 pt smaller per extra character.
    static func digitSize(_ value: String) -> CGFloat {
        max(19, 31 - CGFloat(max(0, value.count - 5)) * 3.5)
    }

    // MARK: Actions

    /// Starts from the repeated set, else the most recent set converted to the preferred unit,
    /// else 8 reps and 0 weight (as QuickSetSheet does).
    private func prepare() {
        guard !prepared else { return }
        prepared = true
        let preferred = app.unit
        let last = source ?? app.data.sets.filter { $0.exerciseId == request.exerciseId }.max { $0.performedAtMs < $1.performedAtMs }
        unit = source?.weightUnit ?? preferred
        reps = last.map { String($0.reps) } ?? "8"
        if let source {
            weight = source.weightValue
            anchor = (source.weightValue, source.weightUnit)
        } else if let last {
            let converted = Units.convert(last.weightValue, from: last.weightUnit, to: preferred)
            weight = (last.csvSource != nil || last.copiedFromSetId != nil)
                ? Units.numberString(Units.rounded(Double(converted) ?? 0, places: 4)) : converted
            anchor = (last.weightValue, last.weightUnit)
        } else {
            weight = "0"
            anchor = ("0", preferred)
        }
        let seconds = source?.durationSeconds
            ?? (exercise?.trackedMetrics?.duration == true ? (last?.durationSeconds ?? 60) : (last?.reps == 0 ? last?.durationSeconds : nil))
        duration = seconds.map(String.init)
        focus = exercise?.trackedMetrics?.reps == false ? .weight : .reps
    }

    // MARK: Plates keyboard

    /// Makes the gym the default, then swaps the system keyboard for the plates keyboard.
    private func pickGym(_ id: String) {
        gymStore.setDefault(id)
        clearPlateCounts()
        focus = nil
        withAnimation { showPlates = true }
    }

    private func hidePlates() {
        withAnimation { showPlates = false }
    }

    /// The keyboard icon: hide the tiles and bring the system keyboard back on the weight field.
    private func showKeyboard() {
        withAnimation { showPlates = false }
        focus = .weight
    }

    private func clearPlateCounts() {
        plateCounts = [:]
        plateHistory = []
        lastPlateWeight = nil
    }

    private func tapPlate(_ plate: Double, _ delta: Int) {
        let next = (plateCounts[plate] ?? 0) + delta
        guard next >= 0 else { return }   // "-" at 0 does nothing
        plateCounts[plate] = next
        plateHistory.append(PlateTap(plate: plate, delta: delta))
        Haptics.selection()
        writePlateTotal()
    }

    private func undoPlate() {
        guard let last = plateHistory.popLast() else { return }
        plateCounts[last.plate] = max(0, (plateCounts[last.plate] ?? 0) - last.delta)
        Haptics.selection()
        writePlateTotal()
    }

    /// Weight = start + 2 x plates, in the gym's unit, converted to the sheet's unit.
    private func writePlateTotal() {
        guard let gym = gymStore.defaultGym else { return }
        let total = Units.rounded(gym.total(counts: plateCounts), places: 4)
        let text = Units.convert(Units.numberString(total), from: gym.unit, to: unit)
        lastPlateWeight = text
        weight = text
        anchor = (text, unit)
    }

    private func showInfo(_ text: String) {
        withAnimation { info = text }
        Task {
            try? await Task.sleep(for: .seconds(3))
            if info == text { withAnimation { info = nil } }
        }
    }

    private func stepReps(_ delta: Int) {
        let minimum = duration != nil ? 0 : 1
        reps = String(min(10_000, max(minimum, (Int(reps) ?? 0) + delta)))
    }

    private func stepWeight(_ delta: Double) {
        weight = Units.step(weight.replacingOccurrences(of: ",", with: "."), by: delta)
        anchor = (weight, unit)
    }

    private func applyBodyWeight() {
        guard let latest = app.data.bodyWeights.max(by: { a, b in
            a.measuredAtMs != b.measuredAtMs ? a.measuredAtMs < b.measuredAtMs : a.id > b.id
        }) else {
            showInfo("No body weight recorded. Add it in Body → Weight.")
            return
        }
        anchor = (latest.value, latest.unit)
        weight = Units.convert(latest.value, from: latest.unit, to: unit)
        showInfo("Body weight applied.")
    }

    /// Converts the shown weight and saves the preferred unit; restores both if saving fails.
    private func switchUnit() {
        guard !switchingUnit else { return }
        let previousUnit = unit, previousWeight = weight
        let next: WeightUnit = unit == .kg ? .lb : .kg
        switchingUnit = true
        weight = Units.convert(anchor.value.isEmpty ? "0" : anchor.value, from: anchor.unit, to: next)
        unit = next
        Task {
            do {
                try await app.run { d, clock in d.updatePreferences(clock) { $0.unit = next } }
            } catch {
                unit = previousUnit
                weight = previousWeight
                errorText = "Could not save the preferred unit. Your input is unchanged."
            }
            switchingUnit = false
        }
    }

    private func save() {
        guard !saving, let exercise else { return }
        saving = true
        errorText = nil
        var localTime: String?
        if let date {
            let ms = Dates.milliseconds(date)
            localTime = String(Dates.isoTimestamp(ms - Int64(Dates.offsetMinutes(at: ms)) * 60_000).prefix(19))
        }
        let draft = SetDraft(id: draftId, exerciseId: exercise.id, workoutId: request.workoutId,
                             reps: exercise.trackedMetrics?.reps == false ? "0" : reps.trimmingCharacters(in: .whitespaces),
                             weight: exercise.trackedMetrics?.weight == false ? "0" : weight,
                             unit: unit, notes: notes, repeatFromSetId: request.repeatId,
                             durationSeconds: duration.flatMap { Int($0) }, localTime: localTime)
        let isNew = app.data.set(draftId) == nil
        let noSession = app.data.runningSession == nil
        Task {
            do {
                let saved = try await app.run { d, clock in try d.saveSet(draft, clock) }
                if isNew { app.celebrate(newSet: saved, noSessionRunning: noSession) } else { Haptics.success() }
                saving = false
                app.show("Set saved")
                dismiss()
            } catch {
                errorText = error.localizedDescription
                saving = false
            }
        }
    }
}

/// Date and time for a backfilled set (SetDateSheet.tsx).
struct SetDateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let initial: Date
    let save: (Date) -> Void
    @State private var value = Date()
    @State private var prepared = false

    var body: some View {
        // Original: a half-height glass sheet, X and green check, the calendar straight on the sheet
        // (no card), future days unavailable, and a "Time" row at the bottom.
        NavigationStack {
            VStack(spacing: 0) {
                DatePicker("Date", selection: $value, in: Self.range.lowerBound...max(Date(), initial), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(Theme.green)
                HStack {
                    Text("Time")
                    Spacer()
                    DatePicker("Time", selection: $value, displayedComponents: .hourAndMinute).labelsHidden()
                }
                .padding(.top, 4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { save(value); dismiss() } label: { Image(systemName: "checkmark") }
                        .buttonStyle(.glassProminent).tint(Theme.green).accessibilityLabel("Done")
                }
            }
            .onAppear { if !prepared { prepared = true; value = initial } }
        }
        .presentationDetents([.height(520)])
    }

    static let range: ClosedRange<Date> = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c.date(from: DateComponents(year: 1900, month: 1, day: 1))!...c.date(from: DateComponents(year: 2199, month: 12, day: 31))!
    }()
}

// MARK: Parts

private struct StepButton: View {
    let symbol: String
    let accessibility: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3.weight(.light)).frame(width: 30, height: 56)
                // A plain button only reacts on the glyph's pixels; make the whole 30 x 56 pt box tappable.
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(accessibility)
    }
}

/// One weight stepper row: "- 2.5 +".
/// Each button is tappable 7 pt beyond its sides and 4 pt above and below (half of the 8 pt row gap),
/// without changing the layout.
private struct WeightStepRow: View {
    let step: Double
    let onStep: (Double) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { onStep(-step) } label: { Image(systemName: "minus").frame(width: 20, height: 24).padding(.horizontal, 7).padding(.vertical, 4).contentShape(Rectangle()).padding(.horizontal, -7).padding(.vertical, -4) }
                .accessibilityLabel("Remove")
            Text(Units.numberString(step)).font(.caption).foregroundStyle(.secondary).frame(minWidth: 17)
            Button { onStep(step) } label: { Image(systemName: "plus").frame(width: 20, height: 24).padding(.horizontal, 7).padding(.vertical, 4).contentShape(Rectangle()).padding(.horizontal, -7).padding(.vertical, -4) }
                .accessibilityLabel("Add")
        }
        .buttonStyle(.plain)
        .font(.body.weight(.light))
    }
}

/// The look of a chip, shared by the tap chips and the Plates dropdown.
private struct ChipFace: View {
    let title: String
    let symbol: String
    let symbolColor: Color

    var body: some View {
        // Original chips: rounded rectangles sized to their text, about 7 pt apart; the text shrinks (down to 70%) on narrow phones.
        HStack(spacing: 7) {
            Image(systemName: symbol).foregroundStyle(symbolColor)
            Text(title).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.primary)
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(Color.ink(0.04), in: .rect(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.ink(0.16)))
    }
}

private struct Chip: View {
    let title: String
    let symbol: String
    let symbolColor: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ChipFace(title: title, symbol: symbol, symbolColor: symbolColor)
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }
}
