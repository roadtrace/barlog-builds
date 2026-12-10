import Foundation

// Port of src/domain/units.ts. Weights are stored as decimal strings, never as binary doubles,
// so a value such as "51.19" is kept exactly. 1 lb = 0.45359237 kg (exact definition).
enum Units {
    static let kilogramsPerPound = 0.45359237

    /// A weight typed by the user: up to 7 digits, up to 4 decimals, at most 1,000,000.
    static func isWeight(_ value: String) -> Bool {
        value.wholeMatch(of: /[0-9]{1,7}(\.[0-9]{1,4})?/) != nil && (Double(value) ?? .infinity) <= 1_000_000
    }

    /// A stored weight: imported CSV values may carry up to 20 decimals.
    static func isStoredWeight(_ value: String) -> Bool {
        value.wholeMatch(of: /[0-9]{1,7}(\.[0-9]{1,20})?/) != nil && (Double(value) ?? .infinity) <= 1_000_000
    }

    /// isBodyWeight() in body.ts: up to 4 digits and 4 decimals, above 0 and at most 2000.
    static func isBodyWeight(_ value: String) -> Bool {
        guard value.wholeMatch(of: /[0-9]{1,4}(\.[0-9]{1,4})?/) != nil, let number = Double(value) else { return false }
        return number > 0 && number <= 2000
    }

    /// convertWeight(): result rounded to 4 decimals, written like JavaScript's String(Number).
    static func convert(_ value: String, from: WeightUnit, to: WeightUnit) -> String {
        if from == to { return value }
        let kg = (Double(value) ?? 0) * (from == .lb ? kilogramsPerPound : 1)
        return numberString(rounded(kg / (to == .lb ? kilogramsPerPound : 1), places: 4))
    }

    /// displayWeight(): converted, then rounded to 2 decimals.
    static func display(_ value: String, from: WeightUnit, to: WeightUnit) -> String {
        numberString(rounded(Double(convert(value, from: from, to: to)) ?? 0, places: 2))
    }

    /// Adds `step` to a typed weight and keeps it within 0...1,000,000, with up to 4 decimals.
    static func step(_ value: String, by step: Double) -> String {
        let current = Double(value.replacingOccurrences(of: ",", with: ".")) ?? 0
        return numberString(rounded(min(1_000_000, max(0, current + step)), places: 4))
    }

    static func rounded(_ value: Double, places: Int) -> Double {
        let factor = pow(10, Double(places))
        return (value * factor).rounded(.toNearestOrAwayFromZero) / factor
    }

    /// Shortest decimal text for numbers in the app's range: 295 -> "295", 51.19 -> "51.19".
    static func numberString(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }
}
