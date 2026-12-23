import SwiftUI

// Ports of SessionsPage, SessionToolbar, SessionEditor, ActivityPicker and WorkoutFlow.

enum ActivitySymbol {
    /// src/domain/activitySymbols.ts
    static let names: [String: String] = [
        "strength-training": "figure.strengthtraining.traditional", "cycling": "figure.indoor.cycle", "elliptical": "figure.elliptical",
        "rowing": "figure.rower", "running": "figure.run", "stair-climbing": "figure.stair.stepper", "walking": "figure.walk",
        "functional-strength-training": "figure.strengthtraining.functional", "gymnastics": "figure.gymnastics", "core-training": "figure.core.training",
        "high-intensity-interval-training": "figure.highintensity.intervaltraining", "jump-rope": "figure.jumprope", "step-training": "figure.step.training",
        "wheelchair-walk-pace": "figure.roll", "wheelchair-run-pace": "figure.roll.runningpace", "mixed-cardio": "figure.mixed.cardio",
        "hand-cycling": "figure.hand.cycling", "cardio-dance": "figure.dance", "mind-and-body": "figure.mind.and.body",
        "preparation-and-recovery": "figure.cooldown", "yoga": "figure.yoga", "barre": "figure.barre", "flexibility": "figure.flexibility",
        "pilates": "figure.pilates", "tai-chi": "figure.taichi", "social-dance": "figure.socialdance", "cooldown": "figure.cooldown",
        "american-football": "figure.american.football", "australian-football": "figure.australian.football", "baseball": "figure.baseball",
        "basketball": "figure.basketball", "cricket": "figure.cricket", "handball": "figure.handball", "hockey": "figure.hockey",
        "lacrosse": "figure.lacrosse", "rugby": "figure.rugby", "soccer": "figure.soccer", "softball": "figure.softball", "volleyball": "figure.volleyball",
        "paddle-sports": "oar.2.crossed", "sailing": "figure.sailing", "surfing-sports": "figure.surfing", "swimming": "figure.pool.swim",
        "water-fitness": "figure.water.fitness", "water-polo": "figure.waterpolo", "water-sports": "figure.water.fitness", "archery": "figure.archery",
        "boxing": "figure.boxing", "fencing": "figure.fencing", "martial-arts": "figure.martial.arts", "wrestling": "figure.wrestling",
        "kickboxing": "figure.kickboxing", "snow-sports": "figure.snowboarding", "cross-country-skiing": "figure.skiing.crosscountry",
        "downhill-skiing": "figure.skiing.downhill", "snowboarding": "figure.snowboarding", "climbing": "figure.climbing", "fishing": "figure.fishing",
        "hiking": "figure.hiking", "hunting": "figure.hunting", "skating-sports": "figure.skating", "badminton": "figure.badminton",
        "bowling": "figure.bowling", "cross-training": "figure.cross.training", "curling": "figure.curling", "equestrian-sports": "figure.equestrian.sports",
        "golf": "figure.golf", "play": "figure.play", "racquetball": "figure.racquetball", "squash": "figure.squash", "table-tennis": "figure.table.tennis",
        "tennis": "figure.tennis", "track-and-field": "figure.track.and.field", "stairs": "figure.stairs", "disc-sports": "figure.disc.sports",
        "fitness-gaming": "gamecontroller", "pickleball": "figure.pickleball", "other": "figure.mixed.cardio",
    ]
    static func name(_ id: String) -> String { names[id] ?? "figure.mixed.cardio" }
    static func color(_ id: String) -> Color { groupColor(Vocabulary.activity(id: id)?.group ?? "") }
    /// Group colors measured on the original's activity list (Display P3). Green groups use the app green.
    static func groupColor(_ group: String) -> Color {
        switch group {
        case "Set Tracking", "Gym": Theme.green
        case "Cardio Machines": Color(hex: 0xF09748)
        case "Mind and Body": Color(hex: 0xEB4B62)
        case "Team Sports": Color(hex: 0x0091FF)
        case "Water Sports": Color(hex: 0x3CD3FE)
        case "Combat Sports": Color(hex: 0xFF4245)
        case "Outdoor Activities": Color(hex: 0xB78A66)
        case "Other": Color(hex: 0xDB34F2)
        default: Color(hex: 0x8E8E93)
        }
    }
    /// Footers under each group, copied from the original.
    static let groupFooters: [String: String] = [
        "Set Tracking": "The default workout type for recording sets.",
        "Cardio Machines": "Cardiovascular exercises that typically involve the use of specific machines. If your machine provides workout data, such as distance, we encourage you to add this information to your session.",
        "Gym": "Activities that are typically done in a gym or fitness center.",
        "Mind and Body": "Activities that focus on the mind-body connection and often include elements of flexibility and balance.",
        "Team Sports": "Activities that are traditionally played in a team setting.",
        "Water Sports": "Activities that take place in or on the water.",
        "Combat Sports": "Activities that are generally competitive and involve one-on-one combat.",
        "Snow Sports": "Activities that are done on snow or ice.",
        "Outdoor Activities": "Activities that are typically done outdoors and may involve some form of exploration or travel.",
        "Other": "Activities that involve the use of a racquet.",
    ]
    static func title(_ id: String) -> String { Vocabulary.activity(id: id)?.name ?? "Activity" }
}

enum SessionsRoute: Hashable { case edit(String), new }

struct SessionsTab: View {
    @Environment(AppModel.self) private var app
    @State private var path: [SessionsRoute] = []
    @State private var filter = "all"
    // Which detail the rows show. Kept on this device only (UserDefaults); these three are not part of backups.
    @AppStorage("sessions.metric") private var metricRaw = "duration"
    @AppStorage("sessions.customDetail") private var customName = ""
    @AppStorage("sessions.distanceUnit") private var distanceUnit = "km"
    @State private var askCustom = false
    @State private var customDraft = ""
    @Binding var openNew: Bool

    private static let metrics: [(id: String, title: String)] = [
        ("duration", "Duration"), ("calories", "Calories"), ("distance", "Distance"), ("strokes", "Swimming Strokes"),
        ("flights", "Flights Climbed"), ("location", "Location Setting"), ("notes", "Notes"), ("custom", "Custom Detail"),
    ]
    private static let distanceUnits: [(id: String, title: String)] = [("mi", "Miles"), ("km", "Kilometers"), ("m", "Meters")]

    private var metricTitle: String {
        if metricRaw == "custom" { return customName.isEmpty ? "Custom Detail" : customName }
        return Self.metrics.first { $0.id == metricRaw }?.title ?? "Duration"
    }

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                list(now: Dates.milliseconds(context.date))
            }
            .navigationTitle("Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Section("Viewing") {
                            Picker("Viewing", selection: Binding(get: { metricRaw }, set: { choose($0) })) {
                                ForEach(Self.metrics, id: \.id) { Text($0.title).tag($0.id) }
                            }
                            .pickerStyle(.inline)
                        }
                    } label: { Text(metricTitle) }
                    .tint(.primary)
                }
                if metricRaw == "duration" {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("Style", selection: Binding(get: { app.preferences.sessionDurationFormat ?? "hm" }, set: { value in setFormat(value) })) {
                                Text("HOUR:MIN").tag("hm")
                                Text("HOUR:MIN:SEC").tag("hms")
                            }
                            .pickerStyle(.inline)
                        } label: { Text("Style") }
                        .tint(.primary)
                    }
                }
                if metricRaw == "distance" {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("Distance Unit", selection: $distanceUnit) {
                                ForEach(Self.distanceUnits, id: \.id) { Text($0.title).tag($0.id) }
                            }
                            .pickerStyle(.inline)
                        } label: { Text(Self.distanceUnits.first { $0.id == distanceUnit }?.title ?? "Kilometers") }
                        .tint(.primary)
                        .accessibilityLabel("Distance Unit")
                    }
                }
            }
            .navigationDestination(for: SessionsRoute.self) { route in
                switch route {
                case .edit(let id): SessionEditor(sessionId: id)
                case .new: SessionEditor(sessionId: nil)
                }
            }
        }
        .onChange(of: openNew, initial: true) { _, open in
            if open { path = [.new]; openNew = false }
        }
        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
        .alert("Custom Detail", isPresented: $askCustom) {
            TextField("Enter Name", text: $customDraft)
            Button("Cancel", role: .cancel) {}
            Button("Confirm") {
                let name = customDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { customName = name; metricRaw = "custom" }
            }
        }
        .tint(.primary)
    }

    /// "Custom Detail" asks for a name first; Cancel keeps the previous choice.
    private func choose(_ id: String) {
        if id == "custom" { customDraft = customName; askCustom = true } else { metricRaw = id }
    }

    /// The big line of a row. nil means the duration (yellow). Sessions have no calories, distance, strokes,
    /// flights or location, so those show "-"; notes show the session's notes.
    private func detail(_ session: SessionRecord) -> String? {
        if metricRaw == "duration" { return nil }
        if metricRaw == "notes" {
            let text = session.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "-" : text
        }
        return "-"
    }

    @ViewBuilder private func list(now: Int64) -> some View {
        let completed = app.data.sessions.filter { $0.status == "completed" }
            .sorted { $0.startedAtMs != $1.startedAtMs ? $0.startedAtMs > $1.startedAtMs : $0.id < $1.id }
        let ids = completed.map(\.activityTypeId).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let effective = ids.contains(filter) ? filter : "all"
        let shown = completed.filter { effective == "all" || $0.activityTypeId == effective }
        let months = shown.map { String($0.startedLocalDate.prefix(7)) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let withSeconds = app.preferences.sessionDurationFormat == "hms"
        if completed.isEmpty {
            ContentUnavailableView {
                Label("No Sessions", systemImage: "figure.strengthtraining.traditional")
            } description: {
                Text("Add sessions to track the duration of your activities.")
            }
        } else {
            List {
                ForEach(months, id: \.self) { month in
                    Section {
                        ForEach(shown.filter { $0.startedLocalDate.hasPrefix(month) }, id: \.id) { session in
                            NavigationLink(value: SessionsRoute.edit(session.id)) {
                                SessionRow(session: session, withSeconds: withSeconds, date: dateLabel(session.startedLocalDate, now: now), detail: detail(session))
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Delete", role: .destructive) { delete(session) }
                            }
                            .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 16))
                        }
                    } header: {
                        Text(Dates.format(month + "-01", "MMMM yyyy")).font(.title2.weight(.bold)).foregroundStyle(Color.primary).textCase(nil)
                    }
                }
            }
            .contentMargins(.top, 4, for: .scrollContent)
            .safeAreaInset(edge: .top, spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        chip("All", selected: effective == "all") { filter = "all" }
                        ForEach(ids, id: \.self) { id in chip(ActivitySymbol.title(id), selected: effective == id) { filter = id } }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.top, 18)
                .padding(.bottom, 4)
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Text(title).font(.body)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(selected ? Color.black : .primary)
                .background(selected ? AnyShapeStyle(Theme.green) : AnyShapeStyle(.fill.tertiary), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func dateLabel(_ day: String, now: Int64) -> String {
        let today = Dates.localDate(ms: now)
        let days = Dates.dayNumber(today) - Dates.dayNumber(day)
        if days == 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        return days > 1 && days < 7 ? Dates.format(day, "EEEE") : Dates.format(day, "dd-MM-yyyy")
    }

    private func setFormat(_ value: String) {
        Task {
            do { try await app.run { d, clock in d.updatePreferences(clock) { $0.sessionDurationFormat = value } } }
            catch { app.show(error.localizedDescription) }
        }
    }

    private func delete(_ session: SessionRecord) {
        Task {
            do { try await app.remove("Session deleted") { d, _ in try d.deleteSession(session.id, expected: session) } }
            catch { app.show(error.localizedDescription) }
        }
    }
}

struct SessionRow: View {
    let session: SessionRecord
    let withSeconds: Bool
    var date: String?
    /// Text shown instead of the duration (white). nil shows the duration in yellow, as Today does.
    var detail: String?

    var body: some View {
        let color = ActivitySymbol.color(session.activityTypeId)
        // Measured from the original on the iPhone (points): circle 50 at x 40, text at x 99,
        // name 15 pt, duration 22 pt, date 12 pt about 20 pt above the row bottom.
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: ActivitySymbol.name(session.activityTypeId)).font(.title3)
                .foregroundStyle(color)
                .frame(width: 50, height: 50)
                .background { Circle().fill(Color(dark: 0x000000, light: 0xFFFFFF)).overlay(Circle().fill(color.opacity(0.15))) }
            VStack(alignment: .leading, spacing: 0) {
                Text(ActivitySymbol.title(session.activityTypeId)).font(.system(size: 15)).lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 22, design: .rounded)).foregroundStyle(Color.inkText).lineLimit(1).truncationMode(.tail)
                } else {
                    Text(shownDuration)
                        .font(.system(size: 22, design: .rounded)).monospacedDigit().foregroundStyle(Theme.yellow)
                }
            }
            Spacer(minLength: 0)
        }
        // The date sits at the bottom right, under the name's line, as in the original,
        // so the activity name keeps the full row width.
        .overlay(alignment: .bottomTrailing) {
            if let date {
                Text(date).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1).fixedSize()
                    .padding(.bottom, 7)
            }
        }
        .frame(minHeight: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ActivitySymbol.title(session.activityTypeId)), \(detail ?? shownDuration)\(date.map { ", \($0)" } ?? "")")
    }

    private var shownDuration: String {
        SessionMath.duration(SessionMath.elapsed(session, at: Dates.now()), seconds: withSeconds)
    }
}

// MARK: Bottom accessory (SessionToolbar)

/// Above the tab bar: the activity picker and "New Session" when no session runs,
/// else the running session's time with Pause/Resume, More and Finish.
struct SessionAccessory: View {
    @Environment(AppModel.self) private var app
    let openSessions: () -> Void
    @State private var picker = false
    @State private var discard = false
    @State private var busy = false
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    /// Collapsed next to the shrunk tab bar (after scrolling down), as in the original.
    private var inline: Bool { placement == .inline }

    var body: some View {
        // The "Next Set" countdown takes the bar while it runs, so it never covers the tabs.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = Dates.milliseconds(context.date)
            let rest = app.preferences.restTimer.flatMap { $0.endsAtMs > now ? $0 : nil }
            Group {
                if let rest { RestTimerBar(timer: rest, now: now, compact: inline) }
                else if let session = app.data.runningSession { running(session) }
                else { idle }
            }
            .onChange(of: rest != nil) { was, isNow in
                // A countdown that ran out (not cancelled) vibrates once.
                if was, !isNow, app.preferences.restTimer != nil {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    Sounds.play(.restDone)
                }
            }
        }
        .sheet(isPresented: $picker) {
            ActivityPicker(selected: app.preferences.sessionActivityId ?? Vocabulary.defaultActivityId, whiteNames: true) { id in
                act { d, clock in d.updatePreferences(clock) { $0.sessionActivityId = id } }
            }
        }
        .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
        .confirmationDialog("Discard session?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard session permanently", role: .destructive) {
                guard let s = app.data.runningSession else { return }
                act { d, _ in try d.deleteSession(s.id, expected: s) }
            }
        } message: {
            Text("Discard this timer without saving a completed session? Your sets and exercise history will be kept.")
        }
        .tint(.primary)
    }

    private var idle: some View {
        let selected = app.preferences.sessionActivityId ?? Vocabulary.defaultActivityId
        return HStack {
            Button { picker = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: ActivitySymbol.name(selected))
                    if !inline { Text(ActivitySymbol.title(selected)).lineLimit(1) }
                    Image(systemName: "chevron.up.chevron.down").font(.footnote)
                }
                .font(.subheadline)
                .foregroundStyle(.primary)
            }
            .tint(.primary)
            .disabled(busy)
            Spacer(minLength: 8)
            Menu {
                Button { act { d, clock in _ = try d.startSession(id: IDs.make(), activityTypeId: selected, clock) } } label: {
                    Label("Start Now", systemImage: "play.circle")
                }
                Button { openSessions() } label: { Label("Manual Entry", systemImage: "plus") }
            } label: {
                Text(inline ? "Start" : "New Session")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.black)
                    .padding(.horizontal, inline ? 22 : 28)
                    .padding(.vertical, 6)
                    .background(Theme.pillGreen, in: .capsule)
            }
            .disabled(busy)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
    }

    private func running(_ session: SessionRecord) -> some View {
        // Original: activity icon in its color, the running time, pause and end (X).
        HStack(spacing: 14) {
            Image(systemName: ActivitySymbol.name(session.activityTypeId))
                .foregroundStyle(ActivitySymbol.color(session.activityTypeId))
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(SessionMath.running(SessionMath.elapsed(session, at: Dates.milliseconds(context.date))))
                    .monospacedDigit().font(.system(size: 22, weight: .medium))
            }
            .accessibilityLabel("Elapsed session time")
            .foregroundStyle(session.pausedAtMs == nil ? Color.primary : Theme.orange)
            Spacer()
            Button {
                act { d, clock in try d.setSessionPaused(session.id, paused: session.pausedAtMs == nil, clock) }
            } label: {
                Image(systemName: session.pausedAtMs == nil ? "pause.fill" : "arrow.clockwise")
            }
            .accessibilityLabel(session.pausedAtMs == nil ? "Pause session" : "Resume session")
            if !inline {
                Button { finish(session) } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Finish session")
                    .contextMenu {
                        Button(role: .destructive) { discard = true } label: { Label("Discard Session", systemImage: "trash") }.tint(.red)
                    }
                    .accessibilityAction(named: "Discard session") { discard = true }
            }
        }
        .font(.title3)
        .disabled(busy)
        .padding(.horizontal, 18)
    }

    /// X opens the Finish Workout / Keep Going popup (InactivityCheck), as the Live Activity's X does.
    private func finish(_ session: SessionRecord) {
        app.finishRequestId = session.id
    }

    private func act(_ change: @escaping @Sendable (inout BackupData, Clock) throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            do { try await app.run(change); Haptics.impact() }
            catch { app.show(error.localizedDescription) }
            busy = false
        }
    }
}

/// The original's activity list: a plain sheet (no title bar) with large white group titles,
/// coloured icons per group, a green check on the selected row and a grey footer per group.
struct ActivityPicker: View {
    @Environment(\.dismiss) private var dismiss
    let selected: String
    /// From the New Session bar the activity names are white (the user's correction, 2026-12-10).
    var whiteNames = false
    let choose: @MainActor (String) -> Void

    var body: some View {
        let groups = Vocabulary.activities.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        List {
            ForEach(groups, id: \.self) { group in
                Section {
                    ForEach(Vocabulary.activities.filter { $0.group == group }, id: \.id) { activity in
                        Button {
                            Haptics.selection(); choose(activity.id); dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: ActivitySymbol.name(activity.id)).font(.system(size: 19))
                                    .foregroundStyle(ActivitySymbol.groupColor(group)).frame(width: 26)
                                Text(activity.name).font(.system(size: 17)).foregroundStyle(whiteNames ? Color.inkText : Color.primary)
                                Spacer()
                                if activity.id == selected {
                                    Image(systemName: "checkmark").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.green)
                                }
                            }
                        }
                        .listRowBackground(Color(dark: 0x2C2C2D, light: 0xFFFFFF))
                        .accessibilityAddTraits(activity.id == selected ? .isSelected : [])
                    }
                } header: {
                    Text(group).font(.system(size: 22, weight: .bold)).foregroundStyle(Color.inkText).textCase(nil)
                        .padding(.leading, -4)
                } footer: {
                    if let footer = ActivitySymbol.groupFooters[group] {
                        Text(footer).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(dark: 0x1C1C1D, light: 0xF2F2F7))
        .presentationBackground(Color(dark: 0x1C1C1D, light: 0xF2F2F7))
        .presentationDetents([.large])
        .accessibilityLabel("Activity type")
    }
}

// MARK: Session editor (SessionEditor.tsx)

struct SessionEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let sessionId: String?

    @State private var id = IDs.make()
    @State private var original: SessionRecord?
    @State private var prepared = false
    @State private var activity = Vocabulary.defaultActivityId
    @State private var start = Date()
    @State private var end = Date()
    @State private var startOffset = ""
    @State private var endOffset = ""
    @State private var notes = ""
    @State private var picker = false
    @State private var confirming = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            if let sessionId, let s = app.data.session(sessionId), s.status != "completed" {
                Text("Session is still running").foregroundStyle(.secondary)
            } else if sessionId != nil, original == nil, prepared {
                Text("Session not found").foregroundStyle(.secondary)
            } else {
                Section {
                    Button { picker = true } label: {
                        HStack {
                            Text("Activity Type").foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: ActivitySymbol.name(activity)).foregroundStyle(ActivitySymbol.color(activity))
                            Text(ActivitySymbol.title(activity)).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                    }
                    .disabled(busy)
                }
                Section {
                    DatePicker("Starts", selection: $start, in: SetDateSheet.range)
                        .environment(\.timeZone, zone(startOffset))
                    DatePicker("Ends", selection: $end, in: SetDateSheet.range)
                        .environment(\.timeZone, zone(endOffset))
                }
                Section { TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...8).accessibilityLabel("Session notes") }
                DisclosureGroup("Recorded UTC offsets") {
                    Text("Hours east of UTC expressed in minutes. Keep these unchanged to preserve recorded wall times.")
                        .font(.footnote).foregroundStyle(.secondary)
                    LabeledContent("Start offset (minutes)") {
                        TextField("0", text: $startOffset).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("End offset (minutes)") {
                        TextField("0", text: $endOffset).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                    }
                }
                if original != nil {
                    Section {
                        Button(role: .destructive) { confirming = true } label: { Label("Delete", systemImage: "trash") }.tint(.red).disabled(busy)
                            // Anchored to the button: on iOS 26 the dialog opens beside it, as in the original.
                            .tint(Theme.green)  // The page stays green; the popup's own buttons are white.
                            .confirmationDialog("Delete this session?", isPresented: $confirming, titleVisibility: .visible) {
                                Button("Delete session permanently", role: .destructive) { remove() }
                                Button("Keep session", role: .cancel) {}
                            } message: { Text("Exercise history and set logs will be kept.") }
                            .tint(.primary)
                    }
                }
                if let error { ErrorText(text: error) }
            }
        }
        .navigationTitle(sessionId == nil ? "New Session" : "Edit Session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(sessionId == nil ? "Save" : "Update") { save() }.disabled(busy || (sessionId != nil && original == nil)).tint(.primary)
            }
        }
        .sheet(isPresented: $picker) { ActivityPicker(selected: activity) { activity = $0 } }
        .onAppear(perform: prepare)
    }

    /// East-positive minutes as typed; an invalid entry shows in the device zone and fails on save.
    private func zone(_ text: String) -> TimeZone {
        guard let minutes = Int(text.trimmingCharacters(in: .whitespaces)), abs(minutes) <= 840 else { return .current }
        return TimeZone(secondsFromGMT: minutes * 60) ?? .current
    }

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        let deviceOffset = String(-Dates.offsetMinutes(at: Dates.now()))
        guard let sessionId else {
            activity = app.preferences.sessionActivityId ?? Vocabulary.defaultActivityId
            startOffset = deviceOffset; endOffset = deviceOffset
            return
        }
        guard let s = app.data.session(sessionId), s.status == "completed" else { return }
        original = s
        id = s.id
        activity = s.activityTypeId
        start = Dates.date(s.startedAtMs)
        end = Dates.date(s.endedAtMs ?? s.startedAtMs)
        startOffset = String(-s.timeZoneOffsetMinutes)
        endOffset = String(-(s.endedOffsetMinutes ?? s.timeZoneOffsetMinutes))
        notes = s.notes
    }

    private func save() {
        guard let so = Int(startOffset.trimmingCharacters(in: .whitespaces)), let eo = Int(endOffset.trimmingCharacters(in: .whitespaces)) else {
            error = "Enter both UTC offsets in minutes."; return
        }
        let draft = BackupData.SessionDraft(
            activityTypeId: activity,
            start: HistoricalTime.recorded(ms: Dates.milliseconds(start), offsetMinutes: -so),
            end: HistoricalTime.recorded(ms: Dates.milliseconds(end), offsetMinutes: -eo),
            startOffset: so, endOffset: eo, notes: notes)
        let id = id, original = original
        submit($busy, $error) {
            if let original {
                try await app.run { d, clock in try d.editSession(id, draft, expected: original, clock) }
            } else {
                _ = try await app.run { d, clock in try d.saveManualSession(id: id, draft, clock) }
            }
            app.show("Session saved")
            dismiss()
        }
    }

    private func remove() {
        guard let original else { return }
        submit($busy, $error) {
            try await app.run { d, _ in try d.deleteSession(original.id, expected: original) }
            app.show("Session deleted")
            dismiss()
        }
    }
}

// MARK: Rest timer and inactivity reminder (WorkoutFlow.tsx)

/// "Next Set" rest countdown. It lives inside the session bar above the tabs (the bar swaps
/// to it while the countdown runs), so it never covers the tab bar.
struct RestTimerBar: View {
    @Environment(AppModel.self) private var app
    let timer: RestTimer
    let now: Int64
    var compact = false
    @State private var cancelling = false

    var body: some View {
        let remaining = max(0, Int((timer.endsAtMs - now + 999) / 1000))
        HStack(spacing: 12) {
            ProgressView(value: Double(now - timer.startedAtMs), total: Double(max(1, timer.endsAtMs - timer.startedAtMs)))
                .progressViewStyle(.circular).tint(Theme.green).frame(width: 24)
            Text(String(format: "%d:%02d", remaining / 60, remaining % 60))
                .font(.system(size: 22, weight: .medium)).monospacedDigit().contentTransition(.numericText(countsDown: true))
            if !compact {
                Text(cancelling ? "Cancelling…" : "Next Set").foregroundStyle(.secondary)
                Spacer()
                Button { cancel() } label: { Image(systemName: "xmark").font(.title3) }
                    .disabled(cancelling)
                    .accessibilityLabel("Cancel rest timer")
            }
        }
        .padding(.horizontal, 18)
        // Tapping the bar (not the X) opens the latest exercise above its workout plan,
        // as the Live Activity tap does.
        .contentShape(Rectangle())
        .onTapGesture { app.openLatestExercise() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Next Set rest timer")
        .accessibilityAction(named: "Open latest exercise") { app.openLatestExercise() }
    }

    private func cancel() {
        cancelling = true
        let timer = timer
        Task {
            do { try await app.run { d, _ in d.cancelRestTimer(endsAtMs: timer.endsAtMs, setId: timer.setId) } }
            catch { app.show("Could not cancel the timer. Please try again.") }
            cancelling = false
        }
    }
}

/// "Are you done with your workout?" after 10 minutes without a set in a running session.
struct InactivityCheck: ViewModifier {
    @Environment(AppModel.self) private var app
    @State private var busy = false
    @State private var error: String?

    func body(content: Content) -> some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let now = Dates.milliseconds(context.date)
            let active = app.data.runningSession
            let due = active.map { WorkoutFlow.inactivityDue($0, app.data.sets, now: now) } ?? false
            let requested = active != nil && app.finishRequestId == active?.id
            content.sheet(isPresented: Binding(get: { due || requested }, set: { if !$0 { app.finishRequestId = nil } })) {
                if let active { sheet(active, requested: requested && !due) }
            }
        }
    }

    /// `requested`: opened from the Live Activity's X, not by the 10-minute check. Finish Workout then
    /// ends the session now and Keep Going only closes the popup.
    private func sheet(_ session: SessionRecord, requested: Bool) -> some View {
        let period = WorkoutFlow.inactivityPeriod(session, app.data.sets)
        let hasSet = WorkoutFlow.lastSessionSet(session, app.data.sets) != nil
        // Copy of the wrapped PWA's "Are you done with your workout?" sheet (WorkoutFlow.tsx + globals.css).
        return VStack(spacing: 0) {
            Image(systemName: "flag.checkered").font(.system(size: 34, weight: .semibold)).foregroundStyle(Color.inkText)
                .frame(width: 80, height: 80)
                .background(LinearGradient(colors: [Theme.green.opacity(0.55), Theme.green.opacity(0.15)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), in: .circle)
                .overlay { Circle().strokeBorder(Theme.green.opacity(0.55), lineWidth: 1) }
                .padding(.bottom, 14)
            Text("Are you done with\nyour workout?").font(.system(size: 25, weight: .bold)).kerning(-0.4)
                .multilineTextAlignment(.center)
            Text(requested ? "Finish Workout saves this session now.\nKeep Going leaves the timer running."
                 : hasSet ? "No new set for 10 minutes.\nFinish Workout ends at your last logged set."
                        : "No sets logged.\nFinish Workout saves a zero-duration session at its start.")
                .font(.system(size: 15)).lineSpacing(4).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                .padding(.top, 16).padding(.bottom, 24)
            if let error { ErrorText(text: error).padding(.bottom, 12) }
            Button {
                submit($busy, $error) {
                    if requested { _ = try await app.run { d, clock in try d.finishSession(session.id, clock) } }
                    else { _ = try await app.run { d, clock in try d.finishForgottenSession(session.id, expectedPeriod: period, clock) } }
                    app.finishRequestId = nil
                }
            } label: {
                Label("Finish Workout", systemImage: "checkmark.circle")
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(Color(web: 0x00190B))
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Theme.green, in: .capsule)
            }
            .buttonStyle(.plain)
            .disabled(busy)
            Button {
                submit($busy, $error) {
                    if requested { app.finishRequestId = nil }
                    else { try await app.run { d, _ in d.acknowledgeInactivity(session.id, period: period) } }
                }
            } label: {
                Label("Keep Going", systemImage: "xmark")
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Color(webDark: 0x2C2C2E, light: 0xE5E5EA), in: .capsule)
                    .overlay { Capsule().strokeBorder(Color(webDark: 0x3D3D40, light: 0xD1D1D6), lineWidth: 1) }
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .padding(.top, 12)
        }
        .padding(.horizontal, 20)
        .padding(.top, 30)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        // No custom background: iOS 26 draws a half-height sheet in Liquid Glass.
        .interactiveDismissDisabled()
    }
}
