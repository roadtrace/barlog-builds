import SwiftUI

// Ports of TodayPage and WorkoutCalendarSheet.

struct TodayTab: View {
    @Binding var day: String?

    var body: some View {
        NavigationStack {
            TodayContent(day: $day, muscleId: nil)
                .navigationTitle("Today")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// The day statistics page. With a muscle, it shows only sets of exercises assigned to it (MusclePage.tsx).
struct TodayContent: View {
    @Environment(AppModel.self) private var app
    @Binding var day: String?
    let muscleId: String?
    @State private var calendar = false
    @State private var editingSet: String?
    @State private var openingExercise: String?
    @State private var editingSession: String?
    @State private var entry: EntryRequest?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let today = Dates.localDate(ms: Dates.milliseconds(context.date))
            let start = muscleId == nil ? today : (sets.map(\.performedLocalDate).filter { $0 <= today }.max() ?? today)
            content(selected: day.flatMap { Dates.isValidLocalDate($0) ? $0 : nil } ?? start, today: today)
        }
        .navigationDestination(item: $editingSet) { id in EditSetView(setId: id, workoutId: nil, path: .constant([]), entry: $entry) }
        .navigationDestination(item: $editingSession) { id in SessionEditor(sessionId: id) }
        .navigationDestination(item: $openingExercise) { id in HistoryView(exerciseId: id, workoutId: nil, path: .constant([]), entry: $entry) }
        .sheet(item: $entry) { EntrySheet(request: $0) }
    }

    private var sets: [SetRecord] {
        guard let muscleId else { return app.data.sets }
        let ids = Set(app.data.exercises.filter { $0.muscleIds?.contains(muscleId) == true }.map(\.id))
        return app.data.sets.filter { ids.contains($0.exerciseId) }
    }

    private var sessions: [SessionRecord] { muscleId == nil ? app.data.sessions : [] }

    private var activeDays: Set<String> {
        Set(sets.map(\.performedLocalDate) + sessions.filter { $0.status == "completed" }.map(\.startedLocalDate))
    }

    @ViewBuilder private func content(selected: String, today: String) -> some View {
        let stats = Today.stats(sets: sets, sessions: sessions, day: selected)
        let unit = app.unit
        let empty = muscleId == nil && stats.sets == 0
        let session: [(String, String)] = muscleId == nil
            ? [("Session Time", SessionMath.duration(stats.sessionTime, seconds: app.preferences.sessionDurationFormat == "hms"))] : []
        let metrics: [(String, String)] = [
            ("Sets", "\(stats.sets)"), ("Repetitions", "\(stats.reps)"), ("Exercises", "\(stats.exerciseIds.count)"),
            ("Volume", "\(Progress.number(Progress.inUnit(stats.volumeKg, unit))) \(unit.rawValue)"),
            ("Duration", empty ? "--" : rest(stats.duration)), ("Avg Rest", empty ? "--" : rest(Int64(stats.avgRest))),
        ] + session
        List {
            Section {
                metricGrid(metrics)
                    .listRowInsets(EdgeInsets(top: 18, leading: 20, bottom: 18, trailing: 20))
            }
            .accessibilityLabel("Daily statistics for \(selected)")
            if !stats.logs.isEmpty {
                Section {
                    // Copy of the web app's Set Details (TodayPage.tsx + .today-details CSS), same as the original:
                    // one card; each exercise name, then every set on its own line ("8 rep · 65 kg") with its note.
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(stats.exerciseIds, id: \.self) { id in
                            VStack(alignment: .leading, spacing: 0) {
                                Button { openingExercise = id } label: {
                                    Text(app.data.exercise(id)?.name ?? "Unavailable exercise")
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                ForEach(stats.logs.filter { $0.exerciseId == id }, id: \.id) { set in
                                    Button { editingSet = set.id } label: {
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text((set.reps > 0 ? "\(set.reps) rep · " : "")
                                                 + (set.durationSeconds.map { $0 > 0 ? "\($0) sec · " : "" } ?? "")
                                                 + "\(Format.weight(set, unit)) \(unit.rawValue)")
                                            if !set.notes.isEmpty { Text(set.notes) }
                                        }
                                        .foregroundStyle(.secondary)
                                        .padding(.vertical, 2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .font(.system(size: 14))
                    .lineSpacing(1)
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                } header: {
                    Text("Set Details").font(.title2.weight(.bold)).foregroundStyle(Color.primary).textCase(nil)
                }
            }
            if !stats.sessions.isEmpty {
                Section {
                    ForEach(stats.sessions, id: \.id) { s in
                        Button { editingSession = s.id } label: {
                            HStack {
                                SessionRow(session: s, withSeconds: app.preferences.sessionDurationFormat == "hms",
                                           date: Dates.timeLabel(ms: s.startedAtMs, offsetMinutes: s.timeZoneOffsetMinutes))
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    Text("Sessions").font(.title2.weight(.bold)).foregroundStyle(Color.primary).textCase(nil)
                }
            }
        }
        .contentMargins(.top, 43, for: .scrollContent)
        .safeAreaInset(edge: .top, spacing: 0) {
            // Fixed day strip with a hairline under it, as in the original.
            VStack(spacing: 0) {
                week(selected: selected, today: today)
                    .padding(.horizontal, 12)
                    .padding(.top, 4.5)
                    .padding(.bottom, 10)
                Divider()
            }
            .background(Color(.systemBackground))
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { calendar = true } label: { Image(systemName: "calendar") }.tint(.primary).accessibilityLabel("Choose workout date")
                ShareLink(item: summary(selected, stats: stats, metrics: metrics)) { Image(systemName: "square.and.arrow.up") }.tint(.primary)
                    .accessibilityLabel("Share daily summary")
            }
        }
        .sheet(isPresented: $calendar) {
            WorkoutCalendarSheet(selected: selected, today: today, activeDays: activeDays) { day = $0 }
        }
    }

    private func metricGrid(_ metrics: [(String, String)]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
            ForEach(Array(stride(from: 0, to: metrics.count, by: 2)), id: \.self) { i in
                GridRow {
                    metricCell(metrics[i])
                    if i + 1 < metrics.count { metricCell(metrics[i + 1]) } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                }
            }
        }
    }

    private func metricCell(_ m: (String, String)) -> some View {
        let zero = m.1 == "--" || m.1.hasPrefix("0 ") || m.1 == "0" || m.1 == "0s" || m.1 == "00:00" || m.1 == "00:00:00"
        let colors: [String: Color] = ["Sets": Theme.red, "Repetitions": Theme.green, "Exercises": Theme.blue, "Volume": Theme.cyan,
                                       "Duration": Theme.yellow, "Avg Rest": Theme.orange, "Session Time": Theme.yellow]
        let color: Color = zero ? .secondary : colors[m.0] ?? .primary
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(m.0).font(.system(size: 15))
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(m.1).font(.system(size: 20, design: .rounded)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func week(selected: String, today: String) -> some View {
        let weekday = (Int(Dates.format(selected, "e")) ?? 1) - 1
        let days = (0..<7).map { Dates.addDays(selected, $0 - weekday) }
        let active = activeDays
        return HStack(spacing: 8) {
            ForEach(days, id: \.self) { d in
                Button { select(d) } label: {
                    // Measured from the original (points): square 47 x 45.5, day number 16 pt,
                    // weekday letter 10 pt above the square, ring drawn on the square's edge.
                    VStack(spacing: 5.5) {
                        Text(Dates.format(d, "EEEEE")).font(.subheadline).foregroundStyle(.secondary)
                        // A selected day with no activity stays gray with a gray ring (original);
                        // today's number is green when its square is not green.
                        let green = active.contains(d)
                        Text(Dates.format(d, "d"))
                            .font(.system(size: 16, weight: d == selected ? .bold : .regular))
                            .foregroundStyle(green ? Color.black : d == today ? Theme.green : Color(dark: 0x5A5A5E, light: 0x8A8A8E))
                            .frame(maxWidth: .infinity).frame(height: 45.5)
                            .background(green ? AnyShapeStyle(Theme.green)
                                        : d <= today ? AnyShapeStyle(Color(.secondarySystemGroupedBackground)) : AnyShapeStyle(Color.clear),
                                        in: .rect(cornerRadius: 12))
                            .overlay {
                                if d == selected {
                                    RoundedRectangle(cornerRadius: 12).strokeBorder(green ? Theme.green : Color(dark: 0x5A5A5E, light: 0xC4C4C7), lineWidth: 2.5)
                                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color(dark: 0x000000, light: 0xFFFFFF), lineWidth: 2).padding(2.5) }
                                }
                            }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(d)
                .accessibilityAddTraits(d == selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 20).onEnded { v in
            guard abs(v.translation.width) > 55, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
            select(Dates.addDays(selected, v.translation.width < 0 ? 7 : -7))
        })
        .accessibilityAction(named: "Previous week") { select(Dates.addDays(selected, -7)) }
        .accessibilityAction(named: "Next week") { select(Dates.addDays(selected, 7)) }
    }

    private func select(_ value: String) {
        Haptics.selection()
        day = value
    }

    private func rest(_ ms: Int64) -> String {
        let seconds = ms / 1000, m = seconds / 60, s = seconds % 60
        if m > 0 { return s > 0 ? "\(m)m \(s)s" : "\(m)m" }
        return "\(s)s"
    }

    private func summary(_ day: String, stats: Today.Stats, metrics: [(String, String)]) -> String {
        (["\(Brand.name) · \(day)"] + metrics.map { "\($0.0): \($0.1)" } + stats.exerciseIds.map { id in
            "\(app.data.exercise(id)?.name ?? ""): \(stats.logs.filter { $0.exerciseId == id }.count) sets"
        }).joined(separator: "\n")
    }
}

/// The workout calendar of the original: one scrolling list of months, oldest at the top,
/// active days in green squares, earlier days in gray squares, later days without a square.
struct WorkoutCalendarSheet: View {
    @Environment(\.dismiss) private var dismiss
    let selected: String
    let today: String
    let activeDays: Set<String>
    let choose: (String) -> Void

    /// First days ("YYYY-MM-01") from the earliest active month (at most 5 years back) to the month after today.
    private var months: [String] {
        let current = String(today.prefix(7)) + "-01"
        let earliest = activeDays.filter { $0 <= today }.min().map { String($0.prefix(7)) + "-01" } ?? current
        let floor = Dates.addDays(current, -5 * 366)
        var first = max(min(earliest, String(selected.prefix(7)) + "-01"), String(floor.prefix(7)) + "-01")
        var out: [String] = []
        while first <= current {
            out.append(first)
            first = String(Dates.addDays(first, 32).prefix(7)) + "-01"
        }
        return out
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                        Section {
                            ForEach(months, id: \.self) { first in month(first).id(first) }
                        } header: {
                            HStack(spacing: 0) {
                                ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, l in
                                    Text(l).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                                }
                            }
                            .padding(.vertical, 6)
                            .background(Self.sheet)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                // Original opens on the current month (the last one), at the bottom.
                .defaultScrollAnchor(.bottom)
                .onAppear { if !selected.hasPrefix(today.prefix(7)) { proxy.scrollTo(String(selected.prefix(7)) + "-01", anchor: .center) } }
            }
            .background(Self.sheet)
            .navigationTitle(Dates.format(String(today.prefix(7)) + "-01", "MMMM yyyy"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.tint(.primary).accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Today") { choose(today); dismiss() }.tint(.primary) }
            }
        }
        .presentationDetents([.large])
        .presentationBackground(Self.sheet)
    }

    /// Measured on the original: sheet #1C1C1D, past-day squares #313135.
    private static let sheet = Color(dark: 0x1C1C1D, light: 0xF2F2F7)
    private static let square = Color(dark: 0x313135, light: 0xE5E5EA)

    private func month(_ first: String) -> some View {
        let offset = (Int(Dates.format(first, "e")) ?? 1) - 1
        let count = Int(Dates.format(Dates.addDays(String(Dates.addDays(first, 32).prefix(7)) + "-01", -1), "d")) ?? 30
        let cells: [String?] = Array(repeating: nil, count: offset) + (0..<count).map { Optional(Dates.addDays(first, $0)) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(Dates.format(first, "MMM")).font(.title3.weight(.bold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7), spacing: 8) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, d in
                    if let d { cell(d) } else { Color.clear.frame(height: 47) }
                }
            }
        }
        .padding(.top, 8)
    }

    private func cell(_ d: String) -> some View {
        let isSelected = d == selected, active = activeDays.contains(d)
        let fill: AnyShapeStyle = active || isSelected ? AnyShapeStyle(Theme.green)
            : d <= today ? AnyShapeStyle(Self.square) : AnyShapeStyle(Color.clear)
        return Button { choose(d); dismiss() } label: {
            Text(Dates.format(d, "d"))
                .font(.title3.weight(isSelected ? .bold : .regular))
                .foregroundStyle(active || isSelected ? Color.black : d <= today ? Color(dark: 0x69696E, light: 0x8A8A8E) : Color(dark: 0x59595D, light: 0xC4C4C7))
                .frame(maxWidth: .infinity).frame(height: 47)
                .background(fill, in: .rect(cornerRadius: 10))
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 10).stroke(Color(dark: 0x000000, light: 0xF2F2F7), lineWidth: 2)
                            .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.green, lineWidth: 2).padding(-3) }
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
