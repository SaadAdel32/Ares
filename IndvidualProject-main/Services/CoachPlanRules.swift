import Foundation

// Sprint 4 (Abdulaziz): rules for custom workout plans. Pure functions over
// plain values, so they can be tested without the UI
// (see Tests/CoachSprint4SmokeTests.swift).

/// A plain copy of one day of a plan, used only for checking it.
nonisolated struct CoachPlanDraftDay: Equatable {
    var name: String
    var exercises: [CoachPlanDraftExercise]
}

nonisolated struct CoachPlanDraftExercise: Equatable {
    var name: String
    var sets: Int
    var reps: String
}

nonisolated enum CoachPlanRules {
    static let maxDays = 7
    static let maxExercisesPerDay = 15
    static let maxTitleLength = 60

    /// Everything that stops a plan from being saved, in reading order.
    /// An empty list means the plan can be saved.
    static func problems(title: String, days: [CoachPlanDraftDay]) -> [String] {
        var result: [String] = []
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTitle.isEmpty {
            result.append("Give your plan a name.")
        } else if cleanTitle.count > maxTitleLength {
            result.append("Keep the plan name under \(maxTitleLength) characters.")
        }
        if days.isEmpty {
            result.append("Add at least one day.")
        } else if days.count > maxDays {
            result.append("A weekly plan can have at most \(maxDays) days.")
        }
        for (index, day) in days.enumerated() {
            let label = "Day \(index + 1)"
            if day.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append("\(label) needs a name.")
            }
            if day.exercises.isEmpty {
                result.append("\(label) has no exercises.")
            } else if day.exercises.count > maxExercisesPerDay {
                result.append("\(label) has more than \(maxExercisesPerDay) exercises.")
            }
            for (position, exercise) in day.exercises.enumerated() {
                let name = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let where_ = "\(label), exercise \(position + 1)"
                if name.isEmpty {
                    result.append("\(where_) needs a name.")
                }
                if !(1...12).contains(exercise.sets) {
                    result.append("\(where_): sets must be between 1 and 12.")
                }
                if exercise.reps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result.append("\(name.isEmpty ? where_ : name): add target reps (for example 8-12).")
                }
            }
        }
        return result
    }

    /// Starting sets, reps and rest for an exercise added from the library,
    /// based on its movement and equipment. The member can change all three.
    static func defaultPrescription(movement: String, equipment: String) -> (sets: Int, reps: String, restSeconds: Int) {
        switch movement {
        case "Core stability":
            return (3, "30-45 sec", 45)
        case "Elbow flexion", "Elbow extension":
            return (3, "10-12", 60)
        case "Squat", "Hip hinge", "Horizontal push", "Vertical push", "Horizontal pull", "Vertical pull":
            return equipment == "Gym" ? (4, "6-10", 120) : (3, "8-12", 90)
        default:
            return (3, "8-12", 60)
        }
    }

    /// True when `name` is already in the day (case and spacing ignored), so
    /// adding it again from the library is skipped.
    static func dayContains(_ names: [String], _ name: String) -> Bool {
        let key = CoachMath.key(name)
        return names.contains { CoachMath.key($0) == key }
    }
}
