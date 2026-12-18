import SwiftUI

/// The original's in-app banners after a set is saved: a record banner (trophy) and a streak banner
/// (flame), stacked at the top. The rules are in `Celebrations`; the model keeps what is shown.
struct RecordBanner: Identifiable, Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        var label: String
        var value: String
        var delta: String
        var id: String { label }
    }
    let id = UUID()
    var exercise: String
    var rows: [Row]
}

struct StreakBanner: Identifiable, Equatable, Sendable {
    let id = UUID()
    var days: Int
}

enum Celebrations {
    /// Preference "Record Celebrations" (Settings). Not part of the backup. On by default.
    static let recordKey = StoredNames.base + ".recordCelebrations"
    static let streakDayKey = StoredNames.base + ".streakCelebratedDay"

    static var recordsEnabled: Bool { UserDefaults.standard.object(forKey: recordKey) as? Bool ?? true }

    /// Records beaten by `set` against sets of the same exercise from EARLIER days only.
    /// Compares in the user's unit. Nothing is shown without a previous value above 0.
    static func record(for set: SetRecord, in data: BackupData, unit: WeightUnit) -> RecordBanner? {
        guard set.reps > 0, let exercise = data.exercise(set.exerciseId) else { return nil }
        func weight(_ s: SetRecord) -> Double { Double(Units.convert(s.weightValue, from: s.weightUnit, to: unit)) ?? 0 }
        let previous = data.sets.filter {
            $0.exerciseId == set.exerciseId && $0.id != set.id && $0.performedLocalDate < set.performedLocalDate
        }
        var rows: [RecordBanner.Row] = []

        let newWeight = weight(set)
        let bestWeight = previous.filter { $0.reps >= set.reps }.map(weight).max() ?? 0
        if bestWeight > 0, Units.rounded(newWeight, places: 4) > Units.rounded(bestWeight, places: 4) {
            rows.append(.init(label: "\(set.reps)-Rep Max", value: "\(number(newWeight)) \(unit.rawValue)",
                              delta: number(newWeight - bestWeight)))
        }

        let newVolume = Double(set.reps) * newWeight
        let bestVolume = previous.map { Double($0.reps) * weight($0) }.max() ?? 0
        if bestVolume > 0, Units.rounded(newVolume, places: 4) > Units.rounded(bestVolume, places: 4) {
            rows.append(.init(label: "Set Volume", value: "\(number(newVolume)) \(unit.rawValue)",
                              delta: number(newVolume - bestVolume)))
        }
        return rows.isEmpty ? nil : RecordBanner(exercise: exercise.name, rows: rows)
    }

    /// Same rules as the old streak notification: preference on, a set today, 2 or more workout days,
    /// once per day. Marks the day as celebrated when it returns a number.
    static func streakDays(in data: BackupData, now: Int64) -> Int? {
        guard data.preferences.streakCongratulations == true else { return nil }
        let today = Dates.localDate(ms: now)
        guard data.sets.contains(where: { $0.performedLocalDate == today }) else { return nil }
        let summary = Streaks.summary(days: data.sets.map(\.performedLocalDate), today: today,
                                      goal: data.preferences.streakGoal ?? Streaks.weeklyGoal)
        guard summary.workoutDays >= 2, UserDefaults.standard.string(forKey: streakDayKey) != today else { return nil }
        UserDefaults.standard.set(today, forKey: streakDayKey)
        return summary.workoutDays
    }

    private static func number(_ value: Double) -> String { Units.numberString(Units.rounded(value, places: 2)) }
}

/// The banners at the top of the whole app (RootView overlay).
struct CelebrationBanners: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 8) {
            if let record = app.recordBanner {
                BannerCard(symbol: "trophy.fill", color: Theme.yellow, onDismiss: { app.dismissRecordBanner() }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(record.exercise).font(.system(size: 17, weight: .semibold)).foregroundStyle(.primary)
                        ForEach(record.rows) { row in
                            HStack(spacing: 6) {
                                Text(row.label).foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                Text(row.value).foregroundStyle(.primary)
                                Image(systemName: "arrowtriangle.up.fill").font(.system(size: 11)).foregroundStyle(Theme.green)
                                Text(row.delta).foregroundStyle(Theme.green)
                            }
                            .font(.system(size: 15))
                            .monospacedDigit()
                        }
                    }
                }
                .id(record.id)
            }
            if let streak = app.streakBanner {
                BannerCard(symbol: "flame.fill", color: Theme.green, onDismiss: { app.dismissStreakBanner() }) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(streak.days)-Day Streak!").font(.system(size: 17, weight: .semibold)).foregroundStyle(.primary)
                        Text("You've reached a \(streak.days)-day milestone. Amazing consistency!")
                            .font(.system(size: 15)).foregroundStyle(.secondary)
                    }
                }
                .id(streak.id)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .animation(.snappy, value: app.recordBanner?.id)
        .animation(.snappy, value: app.streakBanner?.id)
    }
}

private struct BannerCard<Content: View>: View {
    let symbol: String
    let color: Color
    let onDismiss: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(color).frame(width: 32)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26))
        .contentShape(RoundedRectangle(cornerRadius: 26))
        .onTapGesture(perform: onDismiss)
        .gesture(DragGesture(minimumDistance: 8).onEnded { value in
            if value.translation.height < -12 { onDismiss() }
        })
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Dismiss")
    }
}
