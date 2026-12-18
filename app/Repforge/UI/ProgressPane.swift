import SwiftUI
import Charts

/// Analyze and Records views (ProgressViews.tsx), drawn with Swift Charts.
struct ProgressPane: View {
    @Environment(AppModel.self) private var app
    let exerciseId: String
    let mode: HistoryMode

    var body: some View {
        let progress = Progress.exercise(app.data.sets, exerciseId)
        if mode == .records {
            RecordsList(progress: progress, unit: app.unit)
        } else {
            AnalyzeView(exerciseId: exerciseId, progress: progress, unit: app.unit)
        }
    }
}

private func dayLabel(_ day: String, year: Bool = false) -> String { Dates.format(day, year ? "MMM d, yyyy" : "MMM d") }

private enum Metric: String, CaseIterable, Identifiable {
    case weightPerRep, sets, reps, volume
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .weightPerRep, .sets: Theme.secondary
        case .reps: Theme.green
        case .volume: Color(hex: 0x4BD0DD)
        }
    }
    func label(_ unit: WeightUnit) -> String {
        switch self {
        case .weightPerRep: "\(unit.rawValue)/rep"
        case .reps: "rep"
        case .sets: "Sets"
        case .volume: "Volume"
        }
    }
    func value(_ d: Progress.Day, _ unit: WeightUnit) -> Double {
        switch self {
        case .weightPerRep: Progress.inUnit(d.weightPerRep, unit)
        case .sets: Double(d.sets)
        case .reps: Double(d.reps)
        case .volume: Progress.inUnit(d.volume, unit)
        }
    }
}

private struct AnalyzeView: View {
    let exerciseId: String
    let progress: Progress.Summary
    let unit: WeightUnit
    @State private var stats = false
    @State private var all = false
    @State private var selected: String?
    @State private var range: Progress.Range = .sixMonths
    @State private var shift = 0
    @State private var metric: Metric = .volume
    @State private var picked: Int64?

    var body: some View {
        // The chart fills the screen and the two segmented controls sit at the bottom, as in the original.
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 7) {
                    if stats { statsView } else { setsView }
                    Picker("Analysis type", selection: $stats) {
                        Text("Sets").tag(false)
                        Text("Stats").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 12)
                .frame(minHeight: geo.size.height)
            }
        }
    }

    // MARK: Sets: reps (green) and weight (orange) per set

    private var shown: [SetRecord] {
        let recent = Set(progress.days.suffix(2).map(\.day))
        return all ? progress.sets : progress.sets.filter { recent.contains($0.performedLocalDate) }
    }

    @ViewBuilder private var setsView: some View {
        let sets = shown
        let current = sets.first { $0.id == selected } ?? sets.last
        VStack(alignment: .center, spacing: 4) {
            if let s = current {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(s.reps == 0 && s.durationSeconds != nil ? "\(s.durationSeconds!) s" : "\(s.reps) rep").foregroundStyle(Theme.green)
                    Text("\(Progress.number(Progress.inUnit(Progress.kg(s), unit))) \(unit.rawValue)").foregroundStyle(Theme.orange)
                }
                .font(.system(size: 30))
                Text("\(selected == nil ? "Last Set" : "Selected Set"):  \(Dates.format(s.performedLocalDate, "dd-MM-yyyy")), \(Dates.timeLabel(ms: s.performedAtMs, offsetMinutes: s.timeZoneOffsetMinutes))")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("No sets yet").font(.title2.bold())
                Text("Log a set to start tracking progress.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        Chart {
            ForEach(Array(sets.enumerated()), id: \.element.id) { i, s in
                LineMark(x: .value("Set", i), y: .value("Weight", Progress.inUnit(Progress.kg(s), unit)), series: .value("Series", "Weight"))
                    .foregroundStyle(Theme.orange)
                PointMark(x: .value("Set", i), y: .value("Weight", Progress.inUnit(Progress.kg(s), unit)))
                    .symbol { HollowDot(color: Theme.orange, large: s.id == current?.id) }
                LineMark(x: .value("Set", i), y: .value("Reps", Double(s.reps)), series: .value("Series", "Reps"))
                    .foregroundStyle(Theme.green)
                PointMark(x: .value("Set", i), y: .value("Reps", Double(s.reps)))
                    .symbol { HollowDot(color: Theme.green, large: s.id == current?.id) }
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartXSelection(value: Binding(get: { sets.firstIndex { $0.id == selected } }, set: { i in
            if let i, sets.indices.contains(i) { selected = sets[i].id }
        }))
        .frame(minHeight: 300, maxHeight: .infinity)
        .accessibilityLabel("Repetitions and weight by set")
        .overlay { if sets.isEmpty { Text("No saved sets").foregroundStyle(.secondary) } }
        Picker("Set range", selection: Binding(get: { all }, set: { all = $0; selected = nil })) {
            Text("Last 2 Sessions").tag(false)
            Text("All").tag(true)
        }
        .pickerStyle(.segmented)
    }

    // MARK: Stats: daily bars over M / 6M / Y

    @ViewBuilder private var statsView: some View {
        let window = Progress.window(anchor: Dates.localDate(ms: Dates.now()), range: range, shift: shift)
        let days = progress.days.filter { $0.at >= window.start && $0.at < window.end }
        let averages = Progress.averages(days)
        HStack(spacing: 6) {
            ForEach(Metric.allCases) { key in
                let raw: Double = switch key {
                case .weightPerRep: Progress.inUnit(averages.weightPerRep, unit)
                case .sets: averages.sets
                case .reps: averages.reps
                case .volume: Progress.inUnit(averages.volume, unit)
                }
                Button { Haptics.selection(); metric = key } label: {
                    VStack(spacing: 2) {
                        Text(Progress.number(key == .sets || key == .reps ? (raw * 10).rounded() / 10 : raw) + (key == .volume ? " \(unit.rawValue)" : ""))
                            .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.6)
                        Text(key.label(unit)).font(.caption2)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .foregroundStyle(metric == key ? (key == .reps ? Color.black : .white) : .primary)
                    .background(metric == key ? AnyShapeStyle(key.color) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(metric == key ? .isSelected : [])
            }
        }
        HStack {
            Text("DAILY AVERAGE")
            Spacer()
            Text("\(Dates.format(Dates.localDate(ms: window.start, in: TimeZone(secondsFromGMT: 0)!), "MMM yyyy")) – \(Dates.format(Dates.localDate(ms: window.end - 86_400_000, in: TimeZone(secondsFromGMT: 0)!), "MMM yyyy"))")
        }
        .font(.caption).foregroundStyle(.secondary)
        Chart(days) { d in
            BarMark(x: .value("Day", Dates.date(d.at), unit: .day), y: .value(metric.label(unit), metric.value(d, unit)), width: .fixed(range == .month ? 9 : 4))
                .foregroundStyle(metric.color)
            if let picked, picked == d.at {
                RuleMark(x: .value("Day", Dates.date(d.at), unit: .day)).foregroundStyle(.secondary.opacity(0.4))
                    .annotation(position: .top) {
                        Text("\(dayLabel(d.day)) · \(Progress.number(metric.value(d, unit))) \(metric.label(unit))").font(.caption2)
                            .padding(4).background(.thinMaterial, in: .rect(cornerRadius: 6))
                    }
            }
        }
        .chartXScale(domain: Dates.date(window.start)...Dates.date(window.end - 86_400_000))
        .chartYAxis { AxisMarks(position: .trailing) }
        .chartXSelection(value: Binding<Date?>(get: { picked.map(Dates.date) }, set: { date in
            guard let date else { picked = nil; return }
            let ms = Dates.milliseconds(date)
            picked = days.min { abs($0.at - ms) < abs($1.at - ms) }?.at
        }))
        // The chart takes the free height, so the two controls below sit where they sit on the Sets view.
        .frame(minHeight: 240, maxHeight: .infinity)
        .overlay { if days.isEmpty { Text("No sets in this period").foregroundStyle(.secondary) } }
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard abs(v.translation.width) >= 50, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
            shift += v.translation.width < 0 ? 1 : -1
        })
        .accessibilityLabel("Daily \(metric.label(unit)) chart")
        HStack {
            Button { shift -= 1 } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous chart period")
            Picker("Chart period", selection: Binding(get: { range }, set: { range = $0; shift = 0 })) {
                ForEach(Progress.Range.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Button { shift += 1 } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next chart period")
        }
    }
}

private struct RecordKey: Identifiable, Hashable { let id: String; let title: String }

private struct RecordsList: View {
    let progress: Progress.Summary
    let unit: WeightUnit
    @State private var open: RecordKey?

    private static let labelColor = Color(dark: 0x98989E, light: 0x8A8A8E)
    private static let chevronColor = Color(dark: 0x59595D, light: 0xC4C4C7)

    var body: some View {
        List {
            if progress.sets.isEmpty {
                ContentUnavailableView("No records yet", systemImage: "trophy", description: Text("Your saved sets will establish your first records."))
            } else {
                Section("Best Efforts") {
                    row("Set Volume", progress.setVolume.last?.value ?? 0, key: RecordKey(id: "set-volume", title: "Set Volume"))
                    row("Session Volume", progress.sessionVolume.last?.value ?? 0, key: RecordKey(id: "session-volume", title: "Session Volume"))
                }
                Section {
                    // The original shows the column heading as the first row of the card, not as a section header.
                    HStack {
                        Text("Repetitions")
                        Spacer()
                        Text("Record")
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Color.inkText)
                    ForEach(progress.repRecords) { r in
                        let label = r.from == r.to ? "\(r.to)" : "\(r.from)–\(r.to)"
                        row(label, r.value, key: RecordKey(id: "reps-\(r.to)", title: "\(r.to)-Rep Max"))
                    }
                }
            }
        }
        .navigationDestination(item: $open) { key in
            RecordChart(points: points(key.id), unit: unit)
                .navigationTitle(key.title)
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func points(_ key: String) -> [Progress.Point] {
        if key == "set-volume" { return progress.setVolume }
        if key == "session-volume" { return progress.sessionVolume }
        let reps = Int(key.dropFirst(5)) ?? 0
        return progress.repRecords.first { $0.to == reps }?.points ?? []
    }

    private func row(_ title: String, _ kg: Double, key: RecordKey) -> some View {
        Button { open = key } label: {
            HStack {
                Text(title).foregroundStyle(Self.labelColor)
                Spacer()
                Text("\(Progress.number(Progress.inUnit(kg, unit))) \(unit.rawValue)").foregroundStyle(.primary)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Self.chevronColor)
            }
            .font(.system(size: 17))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct RecordChart: View {
    let points: [Progress.Point]
    let unit: WeightUnit
    @State private var selected: Int?

    private static let gray = Color(dark: 0x98989E, light: 0x8A8A8E)

    var body: some View {
        Group {
            if points.isEmpty {
                ContentUnavailableView("Record not available", systemImage: "trophy", description: Text("The underlying sets may have changed."))
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(dark: 0x000000, light: 0xF2F2F7).ignoresSafeArea())
    }

    private var content: some View {
        let amounts = points.map { Progress.inUnit($0.value, unit) }
        let index = min(selected ?? points.count - 1, points.count - 1)
        let current = points[index]
        let gain: Double? = index == points.count - 1 && points.count > 1 && amounts[points.count - 2] > 0
            ? (amounts[index] / amounts[points.count - 2] - 1) * 100 : nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(Progress.number(amounts[index])) \(unit.rawValue)")
                            .font(.system(size: 20, weight: .bold)).foregroundStyle(Color.inkText)
                        if let gain, gain > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "arrowtriangle.up.fill").font(.system(size: 10))
                                Text("\(Progress.number(gain))%").font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundStyle(Theme.green)
                        }
                    }
                    if let w = current.weight, let reps = current.reps {
                        Text("\(Progress.number(Progress.inUnit(w, unit))) \(unit.rawValue) · \(reps) reps")
                            .font(.system(size: 12)).foregroundStyle(Self.gray)
                    }
                }
                Spacer()
                Text(dayLabel(current.day, year: true)).font(.system(size: 15)).foregroundStyle(Self.gray)
            }
            .padding(.horizontal, 16)
            Chart(Array(points.enumerated()), id: \.element.id) { i, p in
                LineMark(x: .value("Date", Dates.date(p.at)), y: .value("Record", amounts[i]))
                    .foregroundStyle(Theme.yellow)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                PointMark(x: .value("Date", Dates.date(p.at)), y: .value("Record", amounts[i]))
                    .symbol {
                        Circle().strokeBorder(Theme.yellow, lineWidth: 1.5)
                            .background(Circle().fill(Color(dark: 0x000000, light: 0xF2F2F7)))
                            .frame(width: 7, height: 7)
                    }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis {
                AxisMarks(position: .trailing) { value in
                    AxisGridLine().foregroundStyle(Color.ink(0.15))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(Progress.number(v)).font(.system(size: 11)).foregroundStyle(Self.gray)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisGridLine().foregroundStyle(Color.ink(0.15))
                    AxisValueLabel {
                        if let d = value.as(Date.self) {
                            Text(d, format: .dateTime.month(.abbreviated).day()).font(.system(size: 11)).foregroundStyle(Self.gray)
                        }
                    }
                }
            }
            .chartXSelection(value: Binding<Date?>(get: { Dates.date(current.at) }, set: { date in
                guard let date else { return }
                let ms = Dates.milliseconds(date)
                selected = points.indices.min { abs(points[$0].at - ms) < abs(points[$1].at - ms) }
            }))
            .padding(.leading, 16)
            .frame(maxHeight: .infinity)
            .accessibilityLabel("Personal record progression")
        }
        .padding(.top, 16)
    }
}

/// The hollow chart point of the original (a ring with the background inside).
private struct HollowDot: View {
    let color: Color
    let large: Bool
    var body: some View {
        Circle().fill(Color(.systemBackground)).overlay { Circle().stroke(color, lineWidth: 2) }
            .frame(width: large ? 12 : 9, height: large ? 12 : 9)
    }
}
