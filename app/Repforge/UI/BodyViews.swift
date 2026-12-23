import SwiftUI
import Charts

// Ports of BodyPage, BodyMap, MusclePage, BodyWeightPage and BodyAssignmentSheet.

// MARK: SVG path data -> SwiftUI Path (commands used by the shapes: M m l c q a z)

enum SVGPath {
    static func parse(_ d: String) -> Path {
        var path = Path()
        var scanner = Tokens(d)
        var current = CGPoint.zero, start = CGPoint.zero
        var command: Character = "M"
        while let next = scanner.command(default: command) {
            command = next
            switch command {
            case "M", "m":
                guard let p = scanner.point() else { return path }
                current = command == "m" ? current + p : p
                start = current
                path.move(to: current)
                command = command == "m" ? "l" : "L"   // following pairs are line-tos
            case "L", "l":
                guard let p = scanner.point() else { return path }
                current = command == "l" ? current + p : p
                path.addLine(to: current)
            case "C", "c":
                guard let c1 = scanner.point(), let c2 = scanner.point(), let p = scanner.point() else { return path }
                let base = command == "c" ? current : .zero
                current = base + p
                path.addCurve(to: current, control1: base + c1, control2: base + c2)
            case "Q", "q":
                guard let c = scanner.point(), let p = scanner.point() else { return path }
                let base = command == "q" ? current : .zero
                current = base + p
                path.addQuadCurve(to: current, control: base + c)
            case "A", "a":
                guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(), let p = scanner.point() else { return path }
                let end = command == "a" ? current + p : p
                arc(&path, from: current, to: end, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep)
                current = end
            case "Z", "z":
                path.closeSubpath()
                current = start
            default:
                return path
            }
        }
        return path
    }

    /// SVG endpoint arc -> centre arc, drawn as cubic segments (SVG spec, appendix B.2.4).
    private static func arc(_ path: inout Path, from p1: CGPoint, to p2: CGPoint, rx: Double, ry: Double, rotation: Double, large: Bool, sweep: Bool) {
        var rx = abs(rx), ry = abs(ry)
        if rx == 0 || ry == 0 || p1 == p2 { path.addLine(to: p2); return }
        let phi = rotation * .pi / 180, cosP = cos(phi), sinP = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1 = cosP * dx + sinP * dy, y1 = -sinP * dx + cosP * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cx1 = coef * rx * y1 / ry, cy1 = -coef * ry * x1 / rx
        let cx = cosP * cx1 - sinP * cy1 + (p1.x + p2.x) / 2, cy = sinP * cx1 + cosP * cy1 + (p1.y + p2.y) / 2
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let theta1 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var delta = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi } else if sweep && delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / Double(segments), t = 4.0 / 3.0 * tan(step / 4)
        func point(_ a: Double) -> CGPoint {
            CGPoint(x: cx + rx * cos(a) * cosP - ry * sin(a) * sinP, y: cy + rx * cos(a) * sinP + ry * sin(a) * cosP)
        }
        func derivative(_ a: Double) -> CGPoint {
            CGPoint(x: -rx * sin(a) * cosP - ry * cos(a) * sinP, y: -rx * sin(a) * sinP + ry * cos(a) * cosP)
        }
        var a = theta1
        for _ in 0..<segments {
            let b = a + step
            let s = point(a), e = point(b), da = derivative(a), db = derivative(b)
            path.addCurve(to: e, control1: CGPoint(x: s.x + t * da.x, y: s.y + t * da.y), control2: CGPoint(x: e.x - t * db.x, y: e.y - t * db.y))
            a = b
        }
    }

    private struct Tokens {
        let chars: [Character]
        var i = 0
        init(_ s: String) { chars = Array(s) }

        mutating func skip() { while i < chars.count, chars[i] == " " || chars[i] == "," || chars[i] == "\n" { i += 1 } }

        /// A new command letter, or the previous command repeated when a number follows.
        mutating func command(default previous: Character) -> Character? {
            skip()
            guard i < chars.count else { return nil }
            if chars[i].isLetter { defer { i += 1 }; return chars[i] }
            return previous
        }

        mutating func flag() -> Bool? {
            skip()
            guard i < chars.count, chars[i] == "0" || chars[i] == "1" else { return nil }
            defer { i += 1 }
            return chars[i] == "1"
        }

        mutating func number() -> Double? {
            skip()
            var text = ""
            var dot = false
            if i < chars.count, chars[i] == "-" || chars[i] == "+" { text.append(chars[i]); i += 1 }
            while i < chars.count {
                let c = chars[i]
                if c.isNumber { text.append(c) }
                else if c == ".", !dot { dot = true; text.append(c) }
                else { break }
                i += 1
            }
            return Double(text)
        }

        mutating func point() -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return CGPoint(x: x, y: y)
        }
    }
}

private func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }

// MARK: Body map

private struct BodyFigure: View {
    let shapes: [(id: String, path: Path)]
    let box: CGRect
    let colors: [String: Color]
    let open: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / box.width, geo.size.height / box.height)
            let transform = CGAffineTransform(translationX: -box.minX, y: -box.minY).concatenating(CGAffineTransform(scaleX: scale, y: scale))
            ZStack {
                ForEach(Array(shapes.enumerated()), id: \.offset) { _, shape in
                    let p = shape.path.applying(transform)
                    p.fill(fill(shape.id))
                        .contentShape(p)
                        .onTapGesture { if colors.keys.contains(shape.id) || Vocabulary.muscles.contains(where: { $0.id == shape.id }) { open(shape.id) } }
                }
            }
            .frame(width: box.width * scale, height: box.height * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func fill(_ id: String) -> Color {
        if id == "hair" { return Color(darkWhite: 0.18, lightWhite: 0.80) }
        if id == "neutral" { return Color(darkWhite: 0.28, lightWhite: 0.74) }
        return colors[id] ?? Color(darkWhite: 0.4, lightWhite: 0.66)
    }
}

/// Front and back figures, colored by recovery (BodyMap.tsx).
struct BodyMap: View {
    let colors: [String: Color]
    let open: (String) -> Void
    private static let front = BodyShapes.front.map { (id: $0.id, path: SVGPath.parse($0.d)) }
    private static let back = BodyShapes.back.map { (id: $0.id, path: SVGPath.parse($0.d)) }

    var body: some View {
        HStack(spacing: 0) {
            BodyFigure(shapes: Self.front, box: CGRect(x: 0, y: 0, width: 724, height: 1448), colors: colors, open: open)
                .accessibilityLabel("Front muscle map")
            BodyFigure(shapes: Self.back, box: CGRect(x: 724, y: 0, width: 724, height: 1448), colors: colors, open: open)
                .accessibilityLabel("Back muscle map")
        }
        .frame(height: 360)
        .accessibilityElement(children: .contain)
    }
}

// MARK: Body tab

enum BodyRoute: Hashable { case muscle(String), weight }

struct BodyTab: View {
    @Environment(AppModel.self) private var app
    @State private var path: [BodyRoute] = []
    @State private var settings = false
    @State private var adding = false
    @State private var newName = ""
    @State private var newId = IDs.make()
    @State private var assignMuscle: IdBox?
    @State private var unassignedSheet = false
    @State private var busy = false

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                list(now: Dates.milliseconds(context.date))
            }
            .navigationTitle("Body")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { settings = true } label: { Image(systemName: "arrow.clockwise") }.tint(.primary).accessibilityLabel("Body settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { newId = IDs.make(); newName = ""; adding = true } label: { Image(systemName: "plus") }.tint(.primary).accessibilityLabel("Add custom muscle")
                }
            }
            .navigationDestination(for: BodyRoute.self) { route in
                switch route {
                case .muscle(let id): MuscleView(muscleId: id)
                case .weight: BodyWeightView()
                }
            }
        }
        .sheet(isPresented: $settings) { RecoverySheet() }
        .sheet(item: $assignMuscle) { BodyAssignmentSheet(muscleId: $0.id, exerciseId: nil) }
        .sheet(isPresented: $unassignedSheet) { UnassignedView().presentationDetents([.large]) }
        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
        .alert("Add Custom Muscle", isPresented: $adding) {
            TextField("Muscle name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Add") { addMuscle() }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || busy)
        }
        .tint(.primary)
    }

    private struct Row: Identifiable { let id: String; let name: String; let index: Int; let status: Anatomy.Status; var color: Color? }

    /// Muscles, most recently trained first; never-trained ones keep their list order.
    private func muscleRows(now: Int64) -> [Row] {
        let days = app.preferences.recoveryDays ?? 3
        var rows: [Row] = []
        for (i, m) in Anatomy.allMuscles(app.data.customMuscles).enumerated() {
            let status = Anatomy.status(m.id, app.data.exercises, app.data.sets, recoveryDays: days, now: now)
            var color: Color?
            if let p = status.progress { color = Self.recoveryColor(p) }
            rows.append(Row(id: m.id, name: m.name, index: i, status: status, color: color))
        }
        return rows.sorted { a, b in
            let x = a.status.latest ?? Int64.min, y = b.status.latest ?? Int64.min
            return x != y ? x > y : a.index < b.index
        }
    }

    private func mapColors(_ rows: [Row]) -> [String: Color] {
        var out: [String: Color] = [:]
        for r in rows { if let c = r.color { out[r.id] = c } }
        return out
    }

    @ViewBuilder private func list(now: Int64) -> some View {
        let rows = muscleRows(now: now)
        let unassigned = app.data.exercises.filter { $0.archivedAt == nil && ($0.muscleIds ?? []).isEmpty }.count
        let latest = app.data.bodyWeights.filter { $0.measuredAtMs <= now }
            .max { $0.measuredAtMs != $1.measuredAtMs ? $0.measuredAtMs < $1.measuredAtMs : $0.id < $1.id }
        List {
            Section {
                NavigationLink(value: BodyRoute.weight) {
                    HStack {
                        Label {
                            Text("Weight")
                        } icon: {
                            Image(systemName: "figure.arms.open").foregroundStyle(Theme.purple)
                        }
                        Spacer()
                        Text(latest.map { "\(Self.oneDecimal(Units.display($0.value, from: $0.unit, to: app.unit))) \(app.unit.rawValue)" } ?? "No entries").foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                // Legend centred above the figures, as in the original (measured on the iPhone).
                VStack(spacing: 36) {
                    HStack(spacing: 10) {
                        legend("Just Trained", Self.trainedRed)
                        legend("Rested", Theme.green)
                    }
                    .font(.footnote)
                    .frame(maxWidth: .infinity)
                    BodyMap(colors: mapColors(rows)) { path.append(.muscle($0)) }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            if unassigned > 0 {
                Section {
                    // Opens a sheet (as the original does); the chevron is drawn by hand because this is a Button, not a NavigationLink.
                    Button { unassignedSheet = true } label: {
                        HStack {
                            Label("Unassigned Exercises", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.orange)
                            Spacer()
                            Text("\(unassigned)").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Section {
                ForEach(rows) { m in
                    NavigationLink(value: BodyRoute.muscle(m.id)) {
                        HStack(spacing: 12) {
                            Circle().fill(m.color ?? Color(darkWhite: 0.4, lightWhite: 0.66)).frame(width: 12, height: 12)
                            Text(m.name)
                            Spacer()
                            if let at = m.status.latest { Text(Dates.sinceLabel(ms: at, now: now)).foregroundStyle(.secondary) }
                        }
                    }
                    .accessibilityLabel("\(m.name), \(m.status.latest.map { Dates.sinceLabel(ms: $0, now: now) } ?? (m.status.assigned > 0 ? "No logged sets" : "No assigned exercises"))")
                }
            }
        }
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        // Original: 8 pt dot and 12 pt text.
        HStack(spacing: 4) { Circle().fill(color).frame(width: 8, height: 8); Text(title).font(.system(size: 12)).foregroundStyle(.secondary) }
    }

    static let trainedRed = Color(hex: 0xEB524D)

    /// Recovery color measured from the original (Display P3): red when just trained,
    /// orange about a third of the way, green when rested. A straight red-to-green mix
    /// gives brown in between, which the original does not show.
    /// The yellow stop at two thirds is an assumption (not yet seen on the phone).
    static func recoveryColor(_ progress: Double) -> Color {
        let stops: [(Double, Double, Double)] = [(0xEB, 0x52, 0x4D), (0xEF, 0x8A, 0x4D), (0xF8, 0xD7, 0x48), (0x3D, 0xC8, 0x72)]
        let p = min(1, max(0, progress)) * Double(stops.count - 1)
        let i = min(Int(p), stops.count - 2), t = p - Double(i)
        let a = stops[i], b = stops[i + 1]
        return Color(.displayP3, red: (a.0 + (b.0 - a.0) * t) / 255, green: (a.1 + (b.1 - a.1) * t) / 255, blue: (a.2 + (b.2 - a.2) * t) / 255)
    }

    /// The original rounds the Body page weight to one decimal (145.51 shows as 145.5).
    static func oneDecimal(_ value: String) -> String {
        guard let v = Double(value) else { return value }
        return Progress.number((v * 10).rounded() / 10)
    }

    private func addMuscle() {
        let id = newId, name = newName
        busy = true
        Task {
            do {
                _ = try await app.run { d, clock in try d.createMuscle(id: id, name: name, clock) }
                assignMuscle = IdBox(id: id)
            } catch { app.show(error.localizedDescription) }
            busy = false
        }
    }
}

private struct RecoverySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Full Recovery Time") {
                    ForEach(Vocabulary.recoveryDays.sorted(), id: \.self) { days in
                        Button {
                            submit($busy, $error) {
                                try await app.run { d, clock in d.updatePreferences(clock) { $0.recoveryDays = days } }
                                dismiss()
                            }
                        } label: {
                            HStack {
                                // Plain white like the original's rows (.primary inside the button showed gray).
                                Text("\(days) \(days == 1 ? "day" : "days")").foregroundStyle(Color.inkText)
                                Spacer()
                                if days == (app.preferences.recoveryDays ?? 3) { Image(systemName: "checkmark") }
                            }
                        }
                        .disabled(busy)
                    }
                }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle("Body Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy).tint(.primary) } }
        }
        .presentationDetents([.medium])
    }
}

struct MuscleView: View {
    @Environment(AppModel.self) private var app
    let muscleId: String
    @State private var day: String?
    @State private var assigning = false

    var body: some View {
        if let muscle = Anatomy.allMuscles(app.data.customMuscles).first(where: { $0.id == muscleId }) {
            TodayContent(day: $day, muscleId: muscleId)
                .navigationTitle(muscle.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { assigning = true } label: { Image(systemName: "line.3.horizontal.decrease") }.tint(.primary)
                            .accessibilityLabel("Assign exercises to \(muscle.name)")
                    }
                }
                .sheet(isPresented: $assigning) { BodyAssignmentSheet(muscleId: muscleId, exerciseId: nil) }
        } else {
            ContentUnavailableView("Muscle not found", systemImage: "questionmark")
        }
    }
}

// MARK: Unassigned exercises (sheet)

extension Anatomy {
    /// Order of the muscle list in the original's exercise page; custom muscles follow.
    static let muscleOrder = ["chest", "back", "shoulders", "biceps", "triceps", "abs", "glutes", "calves", "forearms", "quads",
                              "hamstrings", "adductors", "abductors", "tibialis-anterior", "obliques", "serratus-anterior"]

    /// Guesses the muscles an exercise trains from keywords in its name. Returns built-in muscle ids only.
    /// A keyword matches at the start of a word ("curl" matches "curls"); `exact` keywords must be a whole word.
    static func suggestedMuscles(for name: String) -> [String] {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let padded = " " + words.joined(separator: " ") + " "
        func has(_ keys: String..., exact: Bool = false) -> Bool {
            keys.contains { exact ? padded.contains(" \($0) ") : padded.contains(" \($0)") }
        }
        var out: [String] = []
        func add(_ ids: String...) { for id in ids where !out.contains(id) { out.append(id) } }

        let wrist = has("wrist")
        let legWord = has("leg")
        if has("bench", "chest", "fly", "flye", "push up", "pushup", "pec") { add("chest") }
        if has("tricep", "pushdown", "push down", "skull", "dip") { add("triceps") }
        if has("curl") && !legWord && !wrist { add("biceps") }
        if has("hammer") { add("biceps", "forearms") }
        if wrist { add("forearms") }
        let pull = has("pulldown", "pull down", "pull up", "pullup", "chin")
        if pull { add("back", "biceps") }
        if has("row") || has("lat", "lats", exact: true) { add("back") }
        if has("shoulder", "overhead press", "military", "lateral raise", "delt", "face pull", "arnold") { add("shoulders") }
        if has("squat", "lunge") { add("quads", "glutes") }
        if has("leg press", "leg extension") { add("quads") }
        if has("deadlift") { add("hamstrings", "glutes", "back") }
        if has("rdl", exact: true) || has("romanian", "leg curl", "hamstring") { add("hamstrings", "glutes") }
        if has("hip thrust", "glute", "bridge") { add("glutes") }
        if has("calf", "calves") { add("calves") }
        if has("crunch", "sit up", "situp", "plank") || has("ab", "abs", exact: true) { add("abs") }
        if has("oblique", "twist") { add("obliques") }
        if has("adduct") { add("adductors") }
        if has("abduct") { add("abductors") }
        if has("tibialis") { add("tibialis-anterior") }
        let known = Set(Vocabulary.muscles.map(\.id))
        return out.filter(known.contains)
    }
}

struct UnassignedView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let exercises = app.data.exercises.filter { $0.archivedAt == nil && ($0.muscleIds ?? []).isEmpty }
        let suggestions = exercises.compactMap { e -> (id: String, muscles: [String])? in
            let s = Anatomy.suggestedMuscles(for: e.name)
            return s.isEmpty ? nil : (e.id, s)
        }
        NavigationStack {
            List {
                if !suggestions.isEmpty {
                    Section {
                        Button { autoAssign(suggestions) } label: {
                            HStack {
                                Label("Auto-Assign All (\(suggestions.count))", systemImage: "sparkles")
                                if busy { Spacer(); ProgressView() }
                            }
                            .foregroundStyle(Theme.green)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                    }
                }
                Section {
                    ForEach(exercises, id: \.id) { e in
                        NavigationLink(value: e.id) {
                            Text(e.name).font(.system(size: 17)).foregroundStyle(Color.inkText)
                        }
                    }
                }
                if let error { ErrorText(text: error) }
            }
            .overlay { if exercises.isEmpty { ContentUnavailableView("All exercises assigned", systemImage: "checkmark.circle") } }
            .navigationTitle("Unassigned Exercises")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { ExerciseMusclesPage(exerciseId: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Cancel").tint(.primary)
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    /// One write for all exercises: if any fails, none are changed.
    private func autoAssign(_ suggestions: [(id: String, muscles: [String])]) {
        let current = Dictionary(uniqueKeysWithValues: app.data.exercises.map { ($0.id, $0.muscleIds ?? []) })
        let jobs = suggestions.map { (id: $0.id, muscles: $0.muscles, expected: current[$0.id] ?? []) }
        submit($busy, $error) {
            try await app.run { d, _ in
                for job in jobs { try d.assignExerciseMuscles(job.id, muscleIds: job.muscles, expected: job.expected) }
            }
        }
    }
}

/// The white silhouette of one muscle, cut from the body map and scaled to fit 22 x 22 points.
struct MuscleIcon: View {
    let id: String

    private static let cache: [String: Path] = {
        var out: [String: Path] = [:]
        for shapes in [BodyShapes.front, BodyShapes.back] {   // the front figure wins when both sides have the muscle
            var grouped: [String: Path] = [:]
            for s in shapes where s.id != "hair" && s.id != "neutral" {
                grouped[s.id, default: Path()].addPath(SVGPath.parse(s.d))
            }
            for (key, path) in grouped where out[key] == nil { out[key] = path }
        }
        return out
    }()

    var body: some View {
        Canvas { context, size in
            guard let path = Self.cache[id] else { return }
            let box = path.boundingRect
            guard box.width > 0, box.height > 0 else { return }
            // Each muscle fills its own 19 x 22 pt box with 8% padding (PWA MuscleGlyph, matched to the original).
            let pad = max(box.width, box.height) * 0.08
            let scale = min(size.width / (box.width + 2 * pad), size.height / (box.height + 2 * pad))
            let transform = CGAffineTransform(translationX: -box.midX, y: -box.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
            context.fill(path.applying(transform), with: .color(Color.inkText))
        }
        .frame(width: 19, height: 22)
        .accessibilityHidden(true)
    }
}

/// Muscles of one exercise. Each tap saves at once, as in the original.
struct ExerciseMusclesPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let exerciseId: String
    @State private var busy = false
    @State private var error: String?
    @State private var adding = false
    @State private var newName = ""
    @State private var newId = IDs.make()

    var body: some View {
        if let exercise = app.data.exercise(exerciseId) {
            let current = exercise.muscleIds ?? []
            let rows = ordered(Anatomy.allMuscles(app.data.customMuscles))
            List {
                Section {
                    ForEach(rows, id: \.id) { m in
                        let on = current.contains(m.id)
                        Button { toggle(m.id, current: current) } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    Circle().fill(on ? Theme.green : Color.ink(0.12))
                                    Image(systemName: on ? "checkmark" : "plus")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(on ? Color.white : Theme.green)
                                }
                                .frame(width: 22, height: 22)
                                MuscleIcon(id: m.id)
                                Text(m.name).font(.system(size: 17)).foregroundStyle(Color.inkText)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        // Separator starts at the muscle name: 22 + 14 + 19 + 14 points.
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 69 }
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                } header: {
                    // PWA/original: small gray "MUSCLES" caption above the card.
                    Text("MUSCLES").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                Section {
                    Button { newId = IDs.make(); newName = ""; adding = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus").font(.system(size: 22)).foregroundStyle(Theme.green)
                            Text("Add Custom Muscle").font(.system(size: 17)).foregroundStyle(Theme.green)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
                if let error { ErrorText(text: error) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(exercise.name).font(.system(size: 12)).foregroundStyle(Color.inkText) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { ConfirmMark() }
                        .buttonStyle(.glassProminent).tint(Theme.green).accessibilityLabel("Done")
                }
            }
            .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
            .alert("Add Custom Muscle", isPresented: $adding) {
                TextField("Muscle name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Add") { addMuscle() }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            .tint(.primary)
        } else {
            ContentUnavailableView("Exercise not found", systemImage: "questionmark")
        }
    }

    /// Built-in muscles in the original's order, then custom and any other muscles in their own order.
    private func ordered(_ all: [(id: String, name: String)]) -> [(id: String, name: String)] {
        let first = Anatomy.muscleOrder.compactMap { id in all.first { $0.id == id } }
        let rest = all.filter { m in !Anatomy.muscleOrder.contains(m.id) }
        return first + rest
    }

    private func toggle(_ id: String, current: [String]) {
        Haptics.selection()
        let next = current.contains(id) ? current.filter { $0 != id } : current + [id]
        let exerciseId = exerciseId
        submit($busy, $error) {
            try await app.run { d, _ in try d.assignExerciseMuscles(exerciseId, muscleIds: next, expected: current) }
        }
    }

    private func addMuscle() {
        let id = newId, name = newName
        submit($busy, $error) {
            _ = try await app.run { d, clock in try d.createMuscle(id: id, name: name, clock) }
            newId = IDs.make(); newName = ""
        }
    }
}

/// Which exercises train a muscle, or which muscles an exercise trains.
struct BodyAssignmentSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let muscleId: String?
    let exerciseId: String?
    @State private var initial: [String]?
    @State private var selected: Set<String> = []
    @State private var query = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let exercise = exerciseId.flatMap { app.data.exercise($0) }
        let muscle = muscleId.flatMap { id in Anatomy.allMuscles(app.data.customMuscles).first { $0.id == id } }
        let title = exercise != nil ? "Muscles for “\(exercise!.name)”" : "Add to “\(muscle?.name ?? "")”"
        let rows: [(id: String, name: String)] = exercise != nil
            ? Anatomy.allMuscles(app.data.customMuscles)
            : app.data.exercises.filter { $0.archivedAt == nil || (initial ?? []).contains($0.id) }.map { ($0.id, $0.name) }
        let shown = rows.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        NavigationStack {
            List {
                ForEach(shown, id: \.id) { row in
                    let on = selected.contains(row.id)
                    Button {
                        Haptics.selection()
                        if on { selected.remove(row.id) } else { selected.insert(row.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle.fill")
                                .font(on ? .body : .system(size: 7))
                                .frame(width: 20)
                                .foregroundStyle(on ? Theme.green : Color.secondary)
                            Text(row.name).foregroundStyle(.primary)
                            Spacer()
                            if exercise == nil, let at = app.data.sets.filter({ $0.exerciseId == row.id }).map(\.performedAtMs).max() {
                                Text(Dates.sinceLabel(ms: at, now: Dates.now())).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(busy)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                if let error { ErrorText(text: error) }
            }
            .searchable(text: $query, prompt: exercise != nil ? "Search muscles" : "Search exercises")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy).tint(.primary) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save() }.disabled(busy || initial == nil).tint(.primary) }
            }
            .onAppear {
                guard initial == nil else { return }
                let ids = exerciseId.map { app.data.exercise($0)?.muscleIds ?? [] }
                    ?? app.data.exercises.filter { $0.muscleIds?.contains(muscleId ?? "") == true }.map(\.id)
                initial = ids
                selected = Set(ids)
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save() {
        guard let initial else { return }
        let ids = Array(selected), muscleId = muscleId, exerciseId = exerciseId
        submit($busy, $error) {
            if let exerciseId {
                try await app.run { d, _ in try d.assignExerciseMuscles(exerciseId, muscleIds: ids, expected: initial) }
            } else if let muscleId {
                try await app.run { d, _ in try d.assignMuscle(muscleId, exerciseIds: ids, expected: initial) }
            }
            dismiss()
        }
    }
}

// MARK: Body weight (BodyWeightPage.tsx)

private struct WeightPoint { let at: Int64; let amount: Double; let id: String }

private func weightPoints(_ rows: [BodyWeightRecord], window: (start: Int64, end: Int64), unit: WeightUnit) -> [WeightPoint] {
    var out: [WeightPoint] = []
    for row in rows.reversed() {
        let at = Progress.dayTimestamp(row.measuredLocalDate)
        guard at >= window.start, at < window.end else { continue }
        out.append(WeightPoint(at: at, amount: Double(Units.convert(row.value, from: row.unit, to: unit)) ?? 0, id: row.id))
    }
    return out
}

private struct WeightEditing: Identifiable { let id: String; let record: BodyWeightRecord? }

struct BodyWeightView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: WeightEditing?
    @State private var goal = false
    @State private var range: Progress.Range = .sixMonths
    @State private var shift = 0

    var body: some View {
        let unit = app.unit
        let rows = app.data.bodyWeights.sorted { $0.measuredAtMs != $1.measuredAtMs ? $0.measuredAtMs > $1.measuredAtMs : $0.id > $1.id }
        // The original centres the range on the latest entry, not on today.
        let window = Progress.window(anchor: rows.first?.measuredLocalDate ?? Dates.localDate(ms: Dates.now()), range: range, shift: shift)
        let points = weightPoints(rows, window: window, unit: unit)
        let average = points.isEmpty ? nil : points.reduce(0) { $0 + $1.amount } / Double(points.count)
        let target = app.preferences.weightGoal.flatMap { Double(Units.convert($0.value, from: $0.unit, to: unit)) }
        let utc = TimeZone(secondsFromGMT: 0)!
        List {
            Section {
                Picker("Range", selection: Binding(get: { range }, set: { range = $0; shift = 0 })) {
                    ForEach(Progress.Range.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if average != nil { Text("AVERAGE").font(.caption).foregroundStyle(.secondary) }
                        Text(average.map { "\(Progress.number($0)) \(unit.rawValue)" } ?? "No Data").font(.title2.bold())
                        Text("\(Dates.format(Dates.localDate(ms: window.start, in: utc), "MMM yyyy")) – \(Dates.format(Dates.localDate(ms: window.end, in: utc), "MMM yyyy"))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .accessibilityAction(named: "Previous weight chart period") { shift -= 1 }
                .accessibilityAction(named: "Next weight chart period") { shift += 1 }
                Chart {
                    ForEach(points, id: \.id) { p in
                        LineMark(x: .value("Date", Dates.date(p.at)), y: .value("Weight", p.amount)).foregroundStyle(Theme.purple)
                        PointMark(x: .value("Date", Dates.date(p.at)), y: .value("Weight", p.amount)).foregroundStyle(Theme.purple)
                    }
                    if let target {
                        RuleMark(y: .value("Goal", target)).foregroundStyle(Color(white: 0.52))
                            .annotation(position: .top, alignment: .leading) { Text("Goal: \(Progress.number(target))").font(.caption2).foregroundStyle(.secondary) }
                    }
                }
                .chartXScale(domain: Dates.date(window.start)...Dates.date(window.end))
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxis { AxisMarks(position: .trailing) }
                .frame(height: 260)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 20).onEnded { v in
                    guard abs(v.translation.width) > 55, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    Haptics.selection()
                    shift += v.translation.width < 0 ? 1 : -1
                })
                .accessibilityLabel("Body weight history chart")
                HStack(spacing: 8) {
                    Button { editing = WeightEditing(id: IDs.make(), record: nil) } label: {
                        Label("New Entry", systemImage: "plus").frame(maxWidth: .infinity).padding(.vertical, 8)
                            .foregroundStyle(.white).background(Theme.purple, in: .capsule)
                    }
                    Button { goal = true } label: {
                        Label("Set Goal", systemImage: "scope").frame(maxWidth: .infinity).padding(.vertical, 8)
                            .foregroundStyle(Theme.purple).background(Color(.tertiarySystemFill), in: .capsule)
                    }
                }
                .font(.title3)
                .buttonStyle(.plain)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            if rows.isEmpty {
                ContentUnavailableView("No Weight Data Yet", systemImage: "figure.stand", description: Text("Start tracking your weight."))
            }
            Section {
                ForEach(rows, id: \.id) { row in
                    Button { editing = WeightEditing(id: row.id, record: row) } label: {
                        HStack {
                            Text(Units.display(row.value, from: row.unit, to: unit)).foregroundStyle(.primary)
                            Spacer()
                            Text(Dates.format(row.measuredLocalDate, "MMMM d, yyyy")).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.primary)
                    .accessibilityLabel("Edit weight \(Units.display(row.value, from: row.unit, to: unit)) \(unit.rawValue) on \(row.measuredLocalDate)")
                }
            }
        }
        .navigationTitle("Body Weight")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { WeightEntrySheet(id: $0.id, entry: $0.record) }
        .sheet(isPresented: $goal) { WeightGoalSheet() }
    }
}

private struct WeightEntrySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: String
    let entry: BodyWeightRecord?
    @State private var value = ""
    @State private var date = Date()
    @State private var prepared = false
    @State private var confirming = false
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        let unit = entry?.unit ?? app.unit
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); Image(systemName: "figure.stand").font(.system(size: 45)).foregroundStyle(Theme.purple); Spacer() }
                        .listRowBackground(Color.clear)
                }
                Section {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                    DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                    LabeledContent(unit.rawValue) {
                        TextField("0", text: $value).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($focused)
                            .accessibilityLabel("Body weight")
                    }
                }
                if entry != nil {
                    Section { Button("Delete weight", role: .destructive) { confirming = true }.disabled(busy) }
                        // Anchored to the button: on iOS 26 the dialog opens beside it, as in the original.
                        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
                        .confirmationDialog("Delete this weight entry?", isPresented: $confirming, titleVisibility: .visible) {
                            Button("Delete weight permanently", role: .destructive) { remove() }
                            Button("Keep weight", role: .cancel) {}
                        }
                        .tint(.primary)
                }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle(entry == nil ? "Weight" : "Edit Weight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy).tint(.primary) }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(unit) }.disabled(busy || !Anatomy.isBodyWeight(value)).tint(.primary) }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                if let entry { value = entry.value; date = Dates.date(entry.measuredAtMs) }
                focused = true
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save(_ unit: WeightUnit) {
        let ms = Dates.milliseconds(date)
        let offset = entry?.timeZoneOffsetMinutes ?? Dates.offsetMinutes(at: ms)
        let local = HistoricalTime.recorded(ms: ms, offsetMinutes: offset)
        let id = id, value = value, entry = entry
        submit($busy, $error) {
            try await app.run { d, clock in try d.saveBodyWeight(id: id, value: value, unit: unit, localTime: local, expected: entry, clock) }
            dismiss()
        }
    }

    private func remove() {
        guard let entry else { return }
        submit($busy, $error) {
            try await app.run { d, _ in try d.deleteBodyWeight(entry.id, expected: entry) }
            dismiss()
        }
    }
}

private struct WeightGoalSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @State private var prepared = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let unit = app.unit
        let latest = app.data.bodyWeights.max { $0.measuredAtMs < $1.measuredAtMs }
        let current = latest.flatMap { Double(Units.convert($0.value, from: $0.unit, to: unit)) }
        let valid = Anatomy.isBodyWeight(value)
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); Image(systemName: "trophy.fill").font(.system(size: 36)).foregroundStyle(Theme.yellow); Spacer() }
                        .listRowBackground(Color.clear)
                }
                Section {
                    LabeledContent(unit.rawValue) {
                        TextField("0", text: $value).keyboardType(.decimalPad).multilineTextAlignment(.trailing).accessibilityLabel("Weight goal")
                    }
                    if app.preferences.weightGoal != nil {
                        Button("Remove Goal", role: .destructive) { save(remove: true) }.disabled(busy)
                    }
                }
                Section("Current Status") {
                    LabeledContent("Current Weight", value: current.map { "\(Progress.number($0)) \(unit.rawValue)" } ?? "—")
                    LabeledContent("Current Goal", value: valid ? "\(value) \(unit.rawValue)" : "—")
                    LabeledContent("Distance to Goal", value: current != nil && valid ? "\(Progress.number(abs((Double(value) ?? 0) - current!))) \(unit.rawValue)" : "—")
                }
                if let error { ErrorText(text: error) }
            }
            .navigationTitle("Weight Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy).tint(.primary) }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(remove: false) }.disabled(busy || !valid).tint(.primary) }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                if let g = app.preferences.weightGoal { value = Units.convert(g.value, from: g.unit, to: unit) }
            }
        }
    }

    private func save(remove: Bool) {
        let goal = remove ? nil : WeightGoal(value: value, unit: app.unit)
        submit($busy, $error) {
            try await app.run { d, clock in d.updatePreferences(clock) { $0.weightGoal = goal } }
            dismiss()
        }
    }
}
