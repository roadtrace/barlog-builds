import SwiftUI

// Ports of HistoryPage.tsx, ComparisonPanel.tsx and EditSetPage.tsx.

enum HistoryMode: Hashable { case sets, analyze, records }

struct HistoryView: View {
    @Environment(AppModel.self) private var app
    let exerciseId: String
    let workoutId: String?
    @Binding var path: [SetsRoute]
    @Binding var entry: EntryRequest?

    @State private var mode: HistoryMode = .sets
    @State private var showMultisets = false
    @State private var option: ExerciseOption?
    @State private var repeating = false
    @State private var pendingRepeat: (source: String, id: String)?
    @State private var repeatError: String?

    private var data: BackupData { app.data }

    var body: some View {
        if let exercise = data.exercise(exerciseId) {
            page(exercise)
        } else {
            ContentUnavailableView("Exercise not found", systemImage: "questionmark.folder")
        }
    }

    private func page(_ exercise: ExerciseRecord) -> some View {
        let unit = app.unit
        let sets = data.sets.filter { $0.exerciseId == exerciseId }.sorted(by: Progress.ordered)
        let groups = Dictionary(grouping: sets, by: \.performedLocalDate)
        let days = groups.keys.sorted(by: >)
        let comparisons = WorkoutFlow.comparisons(sets)
        let marks = RecordMarks(sets)
        let archived = exercise.archivedAt != nil || (workoutId.flatMap { data.workout($0) }?.archivedAt != nil)
        let showTip = (data.preferences.exerciseLists?[ListKey.make(workoutId)]?.showHelp ?? false) && !sets.isEmpty
            && !data.preferences.dismissedTipIds.contains("history-repeat")

        return VStack(spacing: 0) {
            ModeBar(mode: $mode) { app.show("1RM settings are unavailable.") }
                .padding(.horizontal, 16)
                .padding(.top, 16.5)
                .padding(.bottom, 16)
            switch mode {
            case .sets:
                List {
                    if let repeatError {
                        HStack {
                            ErrorText(text: repeatError)
                            Button("Retry repeat") { if let p = pendingRepeat { repeatSet(p.source, archived: archived) } }
                        }
                    }
                    if showTip {
                        TipCard(id: "history-repeat", title: "Repeat Sets Instantly", text: "Swipe right to record that same set again.")
                            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                    if archived {
                        Text("Archived · History is preserved. Restore from Manage or Exercise options to log again.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !archived, let target = data.nextTarget(exerciseId: exerciseId, workoutId: workoutId, unit: unit) {
                        // Own section: its default spacing put the next date 36 pt below the card. This gives 20 pt.
                        Section {
                            NextTargetCard(outcome: target)
                                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 6, trailing: 16))
                                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        }
                        .listSectionSpacing(0)
                    }
                    ForEach(days, id: \.self) { day in
                        let daySets = exercise.setOrder == "newest" ? Array(groups[day]!.reversed()) : groups[day]!
                        Section {
                            if day == days.first, let comparison = comparisons[day] {
                                ComparisonPanel(comparison: comparison, unit: unit)
                                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                                    .listRowBackground(Color(.secondarySystemGroupedBackground))
                            }
                            ForEach(Array(daySets.enumerated()), id: \.element.id) { index, set in
                                NavigationLink(value: SetsRoute.editSet(setId: set.id, workoutId: workoutId)) {
                                    SetRowView(index: index, set: set, previous: index > 0 ? daySets[index - 1] : nil, unit: unit,
                                               isRecord: marks.weightSets.contains(set.id))
                                }
                                .listRowBackground(Color(.secondarySystemGroupedBackground))
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    // Original: orange capsule with icon and text side by side.
                                    Button { repeatSet(set.id, archived: archived) } label: {
                                        Label("Repeat", systemImage: "repeat").labelStyle(.titleAndIcon)
                                    }
                                    .tint(Theme.orange)
                                }
                                // Original: a full left swipe deletes at once; the row slides away.
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) { Haptics.selection(); delete(set) } label: {
                                        Label("Delete", systemImage: "trash").labelStyle(.titleAndIcon)
                                    }
                                    .tint(Color(hex: 0xEB524D))
                                }
                                .accessibilityHint("Swipe right to repeat this set")
                            }
                        } header: {
                            // Original: gray heading, "Today"/"Yesterday" for recent days,
                            // and a yellow "Volume" badge on a day that beat every earlier day's volume.
                            HStack(spacing: 6) {
                                Text(Self.heading(day))
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                Spacer(minLength: 8)
                                if marks.volumeDays.contains(day) {
                                    Label("Volume", systemImage: "trophy.fill")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 10).padding(.vertical, 3)
                                        .background(Theme.yellow, in: .capsule)
                                }
                            }
                            .font(.headline).foregroundStyle(Color(dark: 0x8D8D92, light: 0x8A8A8E)).textCase(nil)
                        }
                    }
                    if sets.isEmpty {
                        ContentUnavailableView {
                            Label("Log Your First Set", systemImage: "scalemass")
                        } description: { Text("After you complete it.") } actions: {
                            Button("Log a set") { log(exercise, archived: archived) }
                        }
                        .listRowBackground(Color.clear)
                    }
                    Color.clear.frame(height: 80).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
                .listStyle(.plain)
            case .analyze:
                ProgressPane(exerciseId: exerciseId, mode: .analyze)
            case .records:
                ProgressPane(exerciseId: exerciseId, mode: .records)
            }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if mode == .sets {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { app.show("History filters are unavailable.") } label: { Image(systemName: "line.3.horizontal.decrease") }
                        .tint(.primary).accessibilityLabel("Filter sets")
                }
            }
            if mode == .sets { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
            ToolbarItem(placement: .topBarTrailing) { ExerciseOptionsMenu(exercise: exercise, option: $option).tint(.primary) }
        }
        .overlay(alignment: .bottom) {
            if mode == .sets {
                HStack(alignment: .bottom, spacing: 12) {
                    Button { log(exercise, archived: archived) } label: {
                        Image(systemName: "plus").font(.system(size: 34, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 70, height: 70)
                    }
                    .glassEffect(.regular.tint(Theme.green).interactive(), in: .circle)
                    .accessibilityLabel("Log a set")
                    Button { showMultisets = true } label: {
                        Image(systemName: "square.3.layers.3d").font(.title3).foregroundStyle(Color.inkText).frame(width: 44, height: 44)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Multisets")
                    .offset(x: 0, y: -13)
                }
                .padding(.leading, 69)
                .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showMultisets) { MultisetSheet(exerciseId: exercise.id) }
        .sheet(item: $option) { option in ExerciseOptionSheet(exerciseId: exercise.id, option: option) }
    }

    static func heading(_ day: String) -> String {
        let days = Dates.dayNumber(Dates.localDate(ms: Dates.now())) - Dates.dayNumber(day)
        if days == 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        return Dates.dayHeading(day)
    }

    private func log(_ exercise: ExerciseRecord, archived: Bool) {
        if archived { app.show("Restore the archived exercise/workout before logging."); return }
        entry = EntryRequest(exerciseId: exercise.id, workoutId: workoutId)
    }

    /// repeatSet(): saves a copy now. A failed repeat keeps its ID, so Retry cannot save it twice.
    private func repeatSet(_ source: String, archived: Bool) {
        guard !repeating, !archived else { return }
        if let pending = pendingRepeat, pending.source != source {
            repeatError = "Retry the pending repeat before repeating a different set."
            return
        }
        repeating = true
        repeatError = nil
        let request = pendingRepeat ?? (source, IDs.make())
        pendingRepeat = request
        let workoutId = workoutId
        Task {
            do {
                _ = try await app.run { d, clock in try d.repeatSet(request.source, id: request.id, workoutId: workoutId, clock) }
                pendingRepeat = nil
                Haptics.success()
                app.show("Set repeated")
            } catch {
                repeatError = "\(error.localizedDescription) Your repeat is pending. Retry below."
            }
            repeating = false
        }
    }

    private func delete(_ set: SetRecord) {
        Task {
            do { try await app.remove("Set deleted") { d, _ in try d.deleteSet(set.id, expected: set) } }
            catch { app.show(error.localizedDescription) }
        }
    }
}

/// The next set to aim for (NextTarget.swift): big numbers, what it adds, one line, and a bar with one part per set.
private struct NextTargetCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let outcome: NextTarget.Outcome

    /// Richer green at the top left, fading to the bottom right; softer in light mode.
    private var cardFill: LinearGradient {
        let strong = colorScheme == .dark ? 0.36 : 0.26, weak = colorScheme == .dark ? 0.10 : 0.08
        return LinearGradient(colors: [Theme.green.opacity(strong), Theme.green.opacity(weak)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var badgeFill: LinearGradient {
        LinearGradient(colors: [Theme.green.mix(with: .white, by: 0.35), Theme.green.mix(with: .black, by: 0.08)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// What the card shows. One view draws every state, so the bar can animate from one state to the next.
    private struct Face {
        var title: String, symbol: String, progress: String, headline: String, gain: String?, message: String
        var done: Int, planned: Int
        var extra = 0
        var finished = false
    }

    private var face: Face {
        switch outcome {
        case .next(let target):
            return Face(title: "Next target", symbol: "target", progress: "Set \(target.set) of \(target.of)",
                        headline: target.headline, gain: target.gain, message: target.message, done: target.set - 1, planned: target.of)
        case .done(let finish) where finish.extra > 0:
            return Face(title: "Bonus", symbol: "flame.fill", progress: "\(finish.of) + \(finish.extra) sets",
                        headline: finish.extra == 1 ? "Bonus set done" : "\(finish.extra) bonus sets done", gain: nil, message: finish.message,
                        done: finish.of, planned: finish.of, extra: finish.extra, finished: true)
        case .done(let finish):
            return Face(title: finish.met ? "Target done" : "Sets done", symbol: "checkmark.circle.fill",
                        progress: "\(finish.of) of \(finish.of)", headline: finish.met ? "All sets done" : "All sets saved",
                        gain: nil, message: finish.message, done: finish.of, planned: finish.of, finished: true)
        }
    }

    var body: some View {
        let face = face
        // A short pulse for the last planned set and for every bonus set.
        let pulse = face.finished ? 1 + face.extra : 0
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: face.symbol).symbolEffect(.bounce, value: pulse)
                    Text(face.title)
                }
                .foregroundStyle(Theme.green)
                Spacer(minLength: 8)
                Text(face.progress).foregroundStyle(.secondary)
            }
            .font(.footnote.weight(.semibold))
            HStack(spacing: 10) {
                Text(face.headline).font(.system(size: 32, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                if let gain = face.gain { badge(gain) }
            }
            .padding(.top, 4)
            Text(face.message).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            bar(face)
                .padding(.vertical, -2)  // The bar's row is 10 pt high for bonus parts; the card keeps its 6 pt spacing.
                .padding(.top, 12)
        }
        .monospacedDigit()
        .padding(16)
        .background(cardFill, in: .rect(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(Theme.green.opacity(face.extra > 0 ? 0.9 : 0.45), lineWidth: face.extra > 0 ? 1.5 : 1)
        }
        .phaseAnimator([1.0, 1.03, 1.0], trigger: pulse) { card, scale in
            card.scaleEffect(reduceMotion ? 1 : scale)
        } animation: { _ in .spring(duration: 0.28, bounce: 0.4) }
        .accessibilityElement(children: .combine)
    }

    private func badge(_ gain: String) -> some View {
        HStack(spacing: 5) {
            TradeUpIcon().stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .frame(width: 14, height: 7)
            Text(gain).font(.footnote.weight(.bold)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(badgeFill, in: .capsule)
    }

    /// One part per planned set; a bonus set adds a taller, brighter part and the others make room for it.
    private func bar(_ face: Face) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<(face.planned + face.extra), id: \.self) { part in
                if part < face.planned {
                    Capsule().fill(part < face.done ? Theme.green : Color.ink(0.16)).frame(height: 6)
                } else {
                    Capsule().fill(badgeFill).frame(height: 10)
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0, anchor: .trailing).combined(with: .opacity))
                }
            }
        }
        .frame(height: 10)
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.35), value: face.done + face.extra)
    }
}

/// The capsule bar under the title: Sets, Analyze, 1RM and Records.
struct ModeBar: View {
    @Binding var mode: HistoryMode
    let oneRepMax: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                item(.sets, "Sets", "scalemass.fill", .white)
                item(.analyze, "Analyze", "chart.line.uptrend.xyaxis", Theme.green)
                Button(action: oneRepMax) { Image(systemName: "dial.low").frame(width: 46, height: 37) }
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .accessibilityLabel("1RM")
                item(.records, "Records", "trophy.fill", Theme.yellow)
            }
        }
        .foregroundStyle(.primary)
    }

    @ViewBuilder
    private func item(_ value: HistoryMode, _ title: String, _ symbol: String, _ color: Color) -> some View {
        let selected = mode == value
        Button {
            Haptics.selection()
            withAnimation(.snappy) { mode = value }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                if selected { Text(title).lineLimit(1) }
            }
            .font(.title3)
            .foregroundStyle(selected ? .black : .primary)
            .frame(maxWidth: selected ? .infinity : 46, minHeight: 37)
            .frame(width: selected ? nil : 46)
            .background(selected ? color : .clear, in: .capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(selected ? .identity : .regular.interactive(), in: .capsule)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SetRowView: View {
    let index: Int
    let set: SetRecord
    let previous: SetRecord?
    let unit: WeightUnit
    var isRecord = false

    // Sizes and positions measured on the iPhone from the original (points, 2026-12-09):
    // index x 25, time x 52, pill x 44 (28 high), number 20 pt, unit 15 pt at half strength,
    // weight ends 14 pt before the chevron, reps end 25 pt before the weight.
    var body: some View {
        HStack(spacing: 0) {
            Text("\(index + 1)").font(.system(size: 12)).foregroundStyle(Color(dark: 0x59595D, light: 0xC4C4C7))
                .frame(width: 20.5, alignment: .leading)
            Group {
                if let previous {
                    Text("+ \(Format.elapsed(abs(set.performedAtMs - previous.performedAtMs)))")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Color(dark: 0x262628, light: 0xE5E5EA), in: .capsule)
                        .overlay(Capsule().strokeBorder(Color(dark: 0x303032, light: 0xD1D1D6), lineWidth: 1))
                } else {
                    Text(Dates.timeLabel(ms: set.performedAtMs, offsetMinutes: set.timeZoneOffsetMinutes))
                        .font(.system(size: 15)).foregroundStyle(Theme.secondary)
                        .padding(.leading, 7.5)
                }
            }
            .lineLimit(1)
            if isRecord {
                Image(systemName: "trophy.fill").font(.system(size: 15)).foregroundStyle(Theme.yellow).padding(.leading, 10)
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(set.reps > 0 ? set.reps : (set.durationSeconds ?? 0))").font(.system(size: 20, weight: .medium))
                Text(set.reps > 0 ? "rep" : "sec").font(.system(size: 15, weight: .medium)).opacity(0.5)
                if set.reps > 0, let d = set.durationSeconds { Text("\(d)s").font(.system(size: 15)).opacity(0.5) }
            }
            .foregroundStyle(isRecord ? Theme.yellow : Theme.green)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Format.weight(set, unit)).font(.system(size: 20, weight: .medium))
                Text(unit.rawValue).font(.system(size: 15, weight: .medium)).opacity(0.5)
            }
            .foregroundStyle(isRecord ? Theme.yellow : Theme.orange)
            .frame(minWidth: 76, alignment: .trailing)
            .padding(.leading, 8)
        }
        .padding(.leading, 3.5)
        .lineLimit(1)
        .fontDesign(.rounded) // the original uses SF Pro Rounded in set rows
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

/// Record markers shown in the set list, derived from the original (tested with added sets, 2026-12-11):
/// - a trophy on each set that is on the "best front": no OTHER set (any day) has at least the same reps and
///   at least the same weight with one of the two strictly greater. Of exact ties (same reps and weight)
///   only the earliest set keeps the trophy. A beaten set loses its trophy.
/// - a "Volume" badge on the one day with the highest total volume (ties keep the earlier day).
struct RecordMarks {
    var weightSets = Set<String>()
    var volumeDays = Set<String>()

    init(_ sets: [SetRecord]) {
        let ordered = sets.sorted(by: Progress.ordered).filter { $0.reps > 0 }
        let eps = 1e-9
        for (i, s) in ordered.enumerated() {
            let kg = Progress.kg(s)
            var hasTrophy = true
            for (j, o) in ordered.enumerated() where j != i {
                let okg = Progress.kg(o)
                if o.reps >= s.reps, okg >= kg - eps, o.reps > s.reps || okg > kg + eps {
                    hasTrophy = false
                    break
                }
                // An earlier set with the same reps and weight keeps the trophy instead.
                if j < i, o.reps == s.reps, abs(okg - kg) <= eps {
                    hasTrophy = false
                    break
                }
            }
            if hasTrophy { weightSets.insert(s.id) }
        }
        var volumes: [String: Double] = [:]
        for s in ordered { volumes[s.performedLocalDate, default: 0] += Progress.kg(s) * Double(s.reps) }
        var best: (day: String, volume: Double)?
        for day in volumes.keys.sorted() {
            let v = volumes[day]!
            if v > 0, best == nil || v > best!.volume + 1e-9 { best = (day, v) }
        }
        if let best { volumeDays.insert(best.day) }
    }
}

/// "Compared to previous": this exercise's latest day against its previous recorded day.
struct ComparisonPanel: View {
    // Copy of the web app's panel (ComparisonPanel.tsx + "Compact comparison" CSS in globals.css):
    // the original shows this only in its paid version.
    let comparison: WorkoutFlow.Comparison
    let unit: WeightUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 16))
                Text("COMPARED TO PREVIOUS").font(.system(size: 12))
            }
            .foregroundStyle(Theme.secondary)
            Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 10) {
                GridRow {
                    cell("Sets", Double(comparison.current.sets), comparison.previous.map { Double($0.sets) }, weighted: false, color: Color(web: 0xFF375F))
                    cell("Repetitions", Double(comparison.current.reps), comparison.previous.map { Double($0.reps) }, weighted: false, color: Theme.green)
                }
                GridRow {
                    cell("Volume (\(unit.rawValue))", comparison.current.volume, comparison.previous?.volume, weighted: true, color: Color(web: 0x34C7D9))
                    cell("\(unit.rawValue)/rep", comparison.current.weightPerRep, comparison.previous?.weightPerRep, weighted: true, color: Color(web: 0xFFAE00))
                }
            }
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 14, trailing: 18))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Compared to Previous")
    }

    private func cell(_ title: String, _ current: Double?, _ previous: Double?, weighted: Bool, color: Color) -> some View {
        let convert: (Double) -> Double = { weighted ? Progress.inUnit($0, unit) : $0 }
        let delta = WorkoutFlow.delta(current, previous)
        let inactive = current == nil || (current == 0 && (previous == nil || previous == 0))
        return HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 7).opacity(inactive ? 0.2 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14))
                Text(current.map { Progress.number(convert($0)) } ?? "\u{2014}").font(.system(size: 16)).monospacedDigit()
                if !inactive {
                    if let delta {
                        let arrow = delta.amount < 0 ? "\u{25BC}" : "\u{25B2}"
                        let amount = Progress.number((convert(abs(delta.amount)) * 10).rounded() / 10)
                        let percent = delta.percent.map { Progress.number((abs($0) * 10).rounded() / 10) + "%" } ?? "\u{2014}"
                        Text("\(arrow) \(amount) (\(percent))").font(.system(size: 14))
                            .foregroundStyle(delta.amount > 0 ? Theme.green : Theme.secondary)
                    } else {
                        Text("\u{2014}").font(.system(size: 14))
                    }
                }
            }
            .foregroundStyle(Theme.secondary)
            .opacity(inactive ? 0.7 : 1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Edit Set (EditSetPage.tsx)

struct EditSetView: View {
    @Environment(AppModel.self) private var app
    let setId: String
    let workoutId: String?
    @Binding var path: [SetsRoute]
    @Binding var entry: EntryRequest?

    var body: some View {
        if let set = app.data.set(setId) {
            SetEditor(original: set, workoutId: workoutId, path: $path, entry: $entry).id(set.id)
        } else {
            ContentUnavailableView("Set not found", systemImage: "questionmark", description: Text("It may have been deleted."))
        }
    }
}

private struct SetEditor: View {
    @Environment(AppModel.self) private var app
    let original: SetRecord
    let workoutId: String?
    @Binding var path: [SetsRoute]
    @Binding var entry: EntryRequest?
    @Environment(\.dismiss) private var dismiss

    @State private var initial: SetRecord?
    @State private var reps = ""
    @State private var weight = ""
    @State private var unit: WeightUnit = .kg
    @State private var weightEdited = false
    @State private var anchor: (value: String, unit: WeightUnit) = ("0", .kg)
    @State private var duration: String?
    @State private var notes = ""
    @State private var date = Date()
    @State private var offsetText = "+00:00"
    @State private var confirming = false
    @State private var busy = false
    @State private var error: String?

    private var base: SetRecord { initial ?? original }

    var body: some View {
        Form {
            Section {
                LabeledContent("Exercise", value: app.data.exercise(base.exerciseId)?.name ?? "")
            }
            Section {
                HStack {
                    TextField("0", text: $reps).keyboardType(.numberPad).font(.title2).frame(maxWidth: 90)
                        .accessibilityLabel("Repetitions")
                    Text("Repetitions").foregroundStyle(.secondary)
                    Spacer()
                    Button { stepReps(-1) } label: { Image(systemName: "minus") }.buttonStyle(.bordered).tint(.primary)
                        .accessibilityLabel("Decrease repetitions")
                    Button { stepReps(1) } label: { Image(systemName: "plus") }.buttonStyle(.bordered).tint(.primary)
                        .accessibilityLabel("Increase repetitions")
                }
                HStack {
                    TextField("0", text: $weight).keyboardType(.decimalPad).font(.title2).frame(maxWidth: 110)
                        .accessibilityLabel("Weight")
                        .onChange(of: weight) { _, value in
                            if value != anchorDisplay { weightEdited = true; anchor = (value, unit) }
                        }
                    Button("Weight (\(unit.rawValue))") { switchUnit() }.buttonStyle(.borderless)
                        .accessibilityLabel("Switch weight unit")
                    Spacer()
                    Button("−\(Units.numberString(unit == .kg ? 1 : 2.5))") { stepWeight(unit == .kg ? -1 : -2.5) }.buttonStyle(.bordered).tint(.primary)
                    Button("+\(Units.numberString(unit == .kg ? 5 : 10))") { stepWeight(unit == .kg ? 5 : 10) }.buttonStyle(.bordered).tint(.primary)
                }
            }
            Section("Notes") {
                TextField("Comment", text: $notes, axis: .vertical).accessibilityLabel("Set note")
            }
            if duration != nil {
                Section("Duration (seconds)") {
                    TextField("60", text: Binding(get: { duration ?? "" }, set: { duration = $0 })).keyboardType(.numberPad)
                }
            }
            Section {
                LabeledContent {
                    Text(base.csvSource.flatMap { $0.cells.count > 8 && !$0.cells[8].isEmpty ? $0.cells[8] : nil } ?? "Not implemented")
                        .foregroundStyle(.secondary)
                } label: { Label("Label", systemImage: "tag") }
            }
            Section {
                DatePicker("Date & time", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    .environment(\.timeZone, TimeZone(secondsFromGMT: (try? Self.offset(offsetText)).map { $0 * 60 } ?? 0) ?? .gmt)
            } footer: {
                Text("Exact Time: \(timeText) · UTC\(offsetText)")
            }
            Section {
                TextField("+08:00", text: $offsetText).accessibilityLabel("Recorded UTC offset")
            } header: { Text("Recorded UTC offset") } footer: {
                Text("Keep the recorded offset when travelling. Change it if the chosen time uses a different daylight-saving offset.")
            }
            if let source = base.csvSource {
                Section("Original CSV record (preserved)") {
                    Text("\(source.cells.count > 1 ? source.cells[1] : "") (\(HistoricalTime.offsetLabel(source.originalOffsetMinutes ?? -base.timeZoneOffsetMinutes)))")
                    Text("CSV: \(source.cells.count > 3 && !source.cells[3].isEmpty ? source.cells[3] : "—") lb / \(source.cells.count > 4 && !source.cells[4].isEmpty ? source.cells[4] : "—") kg")
                    if source.cells.count > 7, !source.cells[7].isEmpty { Text(source.cells[7]) }
                }
                .font(.footnote)
            }
            Section {
                Button(role: .destructive) { confirming = true } label: { DeleteLabel(title: "Delete") }.disabled(busy)
                    // Anchored to the button: on iOS 26 the dialog opens beside it, as in the original.
                    .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
                    .confirmationDialog("Delete this set?", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Delete set permanently", role: .destructive) { commit(remove: true) }
                        Button("Keep set", role: .cancel) {}
                    } message: {
                        Text("Delete this set from the shared exercise history? It will disappear from every workout. This cannot be undone." +
                             (base.csvSource != nil ? " Re-importing the same CSV will not restore it." : ""))
                    }
                    .tint(.primary)
            }
            Section {
                Button("Repeat this set") {
                    entry = EntryRequest(exerciseId: base.exerciseId, workoutId: workoutId, repeatId: base.id)
                }
                .disabled(busy || app.data.exercise(base.exerciseId)?.archivedAt != nil
                          || (workoutId.flatMap { app.data.workout($0) }?.archivedAt != nil))
            }
            if let error { ErrorText(text: error) }
        }
        .navigationTitle("Edit Set")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Save") { commit(remove: false) }.disabled(busy).tint(.primary) }
        }
        .onAppear(perform: prepare)
    }

    private var anchorDisplay: String { weightEdited ? anchor.value : base.weightValue }

    private var timeText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: ((try? Self.offset(offsetText)) ?? 0) * 60)
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }

    /// parseOffset(): "+08:00" → 480 (east-positive minutes).
    static func offset(_ text: String) throws -> Int {
        guard let m = text.wholeMatch(of: /([+-])(\d{2}):(\d{2})/), let h = Int(m.2), let mi = Int(m.3), mi <= 59, h * 60 + mi <= 840 else {
            throw StoreError(message: "Use a UTC offset such as +08:00 or -05:00.")
        }
        return (m.1 == "-" ? -1 : 1) * (h * 60 + mi)
    }

    private func prepare() {
        guard initial == nil else { return }
        initial = original
        reps = String(original.reps)
        weight = original.weightValue
        unit = original.weightUnit
        anchor = (original.weightValue, original.weightUnit)
        duration = original.durationSeconds.map(String.init)
        notes = original.notes
        offsetText = String(HistoricalTime.offsetLabel(-original.timeZoneOffsetMinutes).dropFirst(3))
        date = Dates.date(original.performedAtMs)
    }

    private func stepReps(_ delta: Int) {
        let minimum = duration != nil ? 0 : 1
        reps = String(min(10_000, max(minimum, (Int(reps) ?? 0) + delta)))
    }

    private func stepWeight(_ delta: Double) {
        weight = Units.step(weight, by: delta)
        weightEdited = true
        anchor = (weight, unit)
    }

    private func switchUnit() {
        let next: WeightUnit = unit == .kg ? .lb : .kg
        submit($busy, $error) {
            try await app.run { d, clock in d.updatePreferences(clock) { $0.unit = next } }
            weight = Units.convert(anchor.value.isEmpty ? "0" : anchor.value, from: anchor.unit, to: next)
            unit = next
            weightEdited = true
        }
    }

    private func commit(remove: Bool) {
        let base = base
        let reps = reps, notes = notes
        let weightValue = weightEdited ? weight : base.weightValue
        let weightUnit = weightEdited ? unit : base.weightUnit
        let durationSeconds = duration.flatMap { Int($0) }
        let date = date, offsetText = offsetText
        let back = { if !path.isEmpty { path.removeLast() } else { dismiss() } }
        submit($busy, $error) {
            if remove {
                try await app.run { d, _ in try d.deleteSet(base.id, expected: base) }
                app.show("Set deleted")
            } else {
                let offset = try Self.offset(offsetText)
                let local = String(Dates.isoTimestamp(Dates.milliseconds(date) + Int64(offset) * 60_000).prefix(19))
                try await app.run { d, clock in
                    try d.editSet(base.id, reps: reps, weight: weightValue, unit: weightUnit, notes: notes, localTime: local,
                                  offsetMinutes: offset, durationSeconds: durationSeconds, expected: base, clock)
                }
                app.show("Set updated")
            }
            back()
        }
    }
}
