import Foundation

// Numbers behind the Steps History screen (Sprint 4).
//
// Like AresTrackingModels.swift, this file only uses Foundation, so its logic can
// be tested outside Xcode. See Tests/AresTrackingInsightsTests.swift.

nonisolated extension AresDayKey {
    /// Midnight at the start of the day a key names, or nil for an invalid key.
    static func date(from key: String, calendar: Calendar = .current) -> Date? {
        guard isValid(key) else { return nil }
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let day = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let date = calendar.date(from: day), make(for: date, calendar: calendar) == key else { return nil }
        return calendar.startOfDay(for: date)
    }
}

/// Reads a whole number typed by the member. Accepts Arabic digits and separators
/// ("٢٥٠", "1,250") and returns nil for anything else.
nonisolated enum AresNumberInput {
    static func wholeNumber(_ text: String) -> Int? {
        var value = 0
        var hasDigit = false
        for character in text.trimmingCharacters(in: .whitespaces) {
            if character == "," || character == "٬" { continue }
            guard let digit = character.wholeNumberValue, digit < 10, value < 10_000_000 else { return nil }
            value = value * 10 + digit
            hasDigit = true
        }
        return hasDigit ? value : nil
    }
}

nonisolated extension AresStepHistory {
    init(days: [(dayKey: String, steps: Int)]) {
        self.days = days
    }

    /// Average steps a day, rounded the same way as the Activity screen.
    var roundedAverage: Int {
        days.isEmpty ? 0 : Int((Double(total) / Double(days.count)).rounded())
    }

    /// The day with the most steps, or nil when every day is zero.
    var bestDay: (dayKey: String, steps: Int)? {
        guard let top = days.max(by: { $0.steps < $1.steps }), top.steps > 0 else { return nil }
        return top
    }

    func daysAtGoal(_ goal: Int) -> Int {
        goal > 0 ? days.filter { $0.steps >= goal }.count : 0
    }

    func steps(on dayKey: String) -> Int? {
        days.first { $0.dayKey == dayKey }?.steps
    }

    /// The same days with one day's count changed.
    func replacing(_ dayKey: String, with steps: Int) -> AresStepHistory {
        AresStepHistory(days: days.map { $0.dayKey == dayKey ? ($0.dayKey, steps) : $0 })
    }
}
