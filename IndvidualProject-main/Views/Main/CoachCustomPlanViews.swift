import SwiftUI

// Sprint 4 (Abdulaziz): custom workout plans. Members build their own weekly
// plan from the Exercise Library. A custom plan is an ordinary CoachPlan, so
// videos, the Camera Coach, Progressive Overload, the Weekly Review, the
// progress charts and reminders all work with it unchanged.

struct CustomPlanBuilderView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = CoachStore.shared
    @State private var plan: CoachPlan
    @State private var activateOnSave = true
    @State private var problems: [String] = []
    @State private var addingToDay: DayTarget?
    @State private var confirmingDiscard = false
    @State private var confirmingDeleteDay: DayTarget?
    private let original: CoachPlan
    private let isNew: Bool

    /// Which day the library sheet adds to.
    struct DayTarget: Identifiable { let index: Int; var id: Int { index } }

    /// Creates a new plan, or edits `existing` (custom or AI-generated).
    init(editing existing: CoachPlan? = nil) {
        let start: CoachPlan
        if let existing {
            start = existing
        } else {
            var fresh = CoachPlan(title: "My plan",
                                  days: [CoachDay(name: "Day 1", focus: "Full body", exercises: [])],
                                  goal: "General fitness", experience: "Beginner", equipment: "Any")
            fresh.isCustom = true
            start = fresh
        }
        _plan = State(initialValue: start)
        original = start
        isNew = existing == nil
    }

    private var hasChanges: Bool {
        let encoder = JSONEncoder()
        return (try? encoder.encode(plan)) != (try? encoder.encode(original))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Plan name", text: $plan.title)
                    if isNew {
                        Toggle("Make this my active plan", isOn: $activateOnSave)
                    }
                } footer: {
                    Text("\(plan.days.count) of \(CoachPlanRules.maxDays) days")
                }

                ForEach(plan.days.indices, id: \.self) { dayIndex in
                    daySection(dayIndex)
                }

                Section {
                    Button {
                        plan.days.append(CoachDay(name: "Day \(plan.days.count + 1)", focus: "Workout", exercises: []))
                    } label: {
                        Label("Add day", systemImage: "calendar.badge.plus")
                    }
                    .disabled(plan.days.count >= CoachPlanRules.maxDays)
                }

                if !problems.isEmpty {
                    Section {
                        ForEach(problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.circle")
                                .font(.footnote)
                                .foregroundStyle(AresPalette.destructive)
                        }
                    } header: {
                        Text("Fix before saving")
                    }
                }
            }
            .navigationTitle(isNew ? "New plan" : "Edit plan")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(AresPalette.background.ignoresSafeArea())
            .foregroundStyle(AresPalette.label)
            .tint(AresPalette.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasChanges { confirmingDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.fontWeight(.semibold)
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .confirmationDialog("Remove this day?",
                                isPresented: Binding(get: { confirmingDeleteDay != nil },
                                                     set: { if !$0 { confirmingDeleteDay = nil } }),
                                titleVisibility: .visible,
                                presenting: confirmingDeleteDay) { target in
                Button("Remove day", role: .destructive) { removeDay(target.index) }
                Button("Cancel", role: .cancel) {}
            } message: { target in
                Text("\(dayTitle(target.index)) and its exercises will be removed from the plan.")
            }
            .sheet(item: $addingToDay) { target in
                CoachLibraryAddSheet(alreadyAdded: target.index < plan.days.count
                                     ? plan.days[target.index].exercises.map(\.name) : []) { added in
                    guard target.index < plan.days.count else { return }
                    plan.days[target.index].exercises.append(contentsOf: added)
                    if !problems.isEmpty { problems = currentProblems() }
                }
            }
        }
        .tint(AresPalette.accent)
    }

    @ViewBuilder
    private func daySection(_ dayIndex: Int) -> some View {
        Section {
            TextField("Day name", text: dayBinding(dayIndex, \.name, fallback: ""))
            TextField("Focus (e.g. Upper body)", text: dayBinding(dayIndex, \.focus, fallback: ""))
            ForEach(plan.days[dayIndex].exercises.indices, id: \.self) { exerciseIndex in
                NavigationLink {
                    CoachExerciseEditor(exercise: exerciseBinding(dayIndex, exerciseIndex),
                                        initialGoal: plan.goal, initialExperience: plan.experience,
                                        initialEquipment: plan.equipment)
                } label: {
                    exerciseRow(plan.days[dayIndex].exercises[exerciseIndex])
                }
                .contextMenu {
                    Button { moveExercise(day: dayIndex, from: exerciseIndex, by: -1) } label: {
                        Label("Move up", systemImage: "arrow.up")
                    }
                    .disabled(exerciseIndex == 0)
                    Button { moveExercise(day: dayIndex, from: exerciseIndex, by: 1) } label: {
                        Label("Move down", systemImage: "arrow.down")
                    }
                    .disabled(exerciseIndex >= plan.days[dayIndex].exercises.count - 1)
                }
            }
            .onDelete { offsets in plan.days[dayIndex].exercises.remove(atOffsets: offsets) }

            Button {
                addingToDay = DayTarget(index: dayIndex)
            } label: {
                Label("Add exercises", systemImage: "plus.circle.fill")
            }
            .disabled(plan.days[dayIndex].exercises.count >= CoachPlanRules.maxExercisesPerDay)

            if plan.days.count > 1 {
                Button(role: .destructive) {
                    confirmingDeleteDay = DayTarget(index: dayIndex)
                } label: {
                    Label("Remove day", systemImage: "trash")
                }
            }
        } header: {
            Text(dayTitle(dayIndex))
        } footer: {
            Text("Tap an exercise to change sets, reps and rest, or to swap it. Swipe to delete; touch and hold to reorder.")
        }
    }

    // Bindings that stay safe while a day or exercise is being removed: SwiftUI
    // can read a row's binding once more after the item is gone.
    private func dayBinding<Value>(_ day: Int, _ path: WritableKeyPath<CoachDay, Value>, fallback: Value) -> Binding<Value> {
        Binding(
            get: { plan.days.indices.contains(day) ? plan.days[day][keyPath: path] : fallback },
            set: { if plan.days.indices.contains(day) { plan.days[day][keyPath: path] = $0 } }
        )
    }

    private func exerciseBinding(_ day: Int, _ index: Int) -> Binding<CoachExercise> {
        let placeholder = CoachExercise(name: "", sets: 3, reps: "8-12", restSeconds: 60)
        return Binding(
            get: {
                guard plan.days.indices.contains(day), plan.days[day].exercises.indices.contains(index) else { return placeholder }
                return plan.days[day].exercises[index]
            },
            set: {
                guard plan.days.indices.contains(day), plan.days[day].exercises.indices.contains(index) else { return }
                plan.days[day].exercises[index] = $0
            }
        )
    }

    private func exerciseRow(_ exercise: CoachExercise) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.title3)
                .foregroundStyle(AresPalette.label)
                .frame(width: 36, height: 36)
                .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(exercise.name.isEmpty ? "Unnamed exercise" : exercise.name).font(.headline)
                Text("\(exercise.sets) sets · \(exercise.reps) reps · \(exercise.restSeconds)s rest")
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .padding(.vertical, 3)
    }

    private func dayTitle(_ index: Int) -> String {
        guard index < plan.days.count else { return "Day \(index + 1)" }
        let name = plan.days[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Day \(index + 1)" : "Day \(index + 1) · \(name)"
    }

    private func moveExercise(day: Int, from index: Int, by offset: Int) {
        let target = index + offset
        guard plan.days[day].exercises.indices.contains(index),
              plan.days[day].exercises.indices.contains(target) else { return }
        plan.days[day].exercises.swapAt(index, target)
    }

    private func removeDay(_ index: Int) {
        guard plan.days.indices.contains(index), plan.days.count > 1 else { return }
        plan.days.remove(at: index)
        confirmingDeleteDay = nil
    }

    private func currentProblems() -> [String] {
        CoachPlanRules.problems(
            title: plan.title,
            days: plan.days.map { day in
                CoachPlanDraftDay(name: day.name, exercises: day.exercises.map {
                    CoachPlanDraftExercise(name: $0.name, sets: $0.sets, reps: $0.reps)
                })
            })
    }

    private func save() {
        problems = currentProblems()
        guard problems.isEmpty else { return }
        var cleaned = plan
        cleaned.title = cleaned.title.trimmingCharacters(in: .whitespacesAndNewlines)
        for dayIndex in cleaned.days.indices {
            cleaned.days[dayIndex].name = cleaned.days[dayIndex].name.trimmingCharacters(in: .whitespacesAndNewlines)
            let focus = cleaned.days[dayIndex].focus.trimmingCharacters(in: .whitespacesAndNewlines)
            cleaned.days[dayIndex].focus = focus.isEmpty ? "Workout" : focus
            for exerciseIndex in cleaned.days[dayIndex].exercises.indices {
                cleaned.days[dayIndex].exercises[exerciseIndex].name =
                    cleaned.days[dayIndex].exercises[exerciseIndex].name.trimmingCharacters(in: .whitespacesAndNewlines)
                cleaned.days[dayIndex].exercises[exerciseIndex].reps =
                    cleaned.days[dayIndex].exercises[exerciseIndex].reps.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if isNew {
            store.saveCustom(cleaned, activate: activateOnSave)
        } else {
            store.update(cleaned)
        }
        dismiss()
    }
}

// MARK: - Add exercises from the library

/// Multi-select list of the Exercise Library, with search and filters, plus a
/// field for an exercise that isn't in the library.
struct CoachLibraryAddSheet: View {
    let alreadyAdded: [String]
    let onAdd: ([CoachExercise]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var muscle = "All"
    @State private var equipment = "Any"
    @State private var selected: [String] = []
    @State private var customName = ""

    private var muscles: [String] {
        var seen: [String] = []
        for item in CoachExerciseLibrary.all where !seen.contains(item.muscle) { seen.append(item.muscle) }
        return ["All"] + seen
    }
    private let equipmentOptions = ["Any", "Bodyweight", "Dumbbells", "Gym", "Resistance bands"]

    private var results: [CoachLibraryExercise] {
        CoachExerciseLibrary.all.filter { item in
            (muscle == "All" || item.muscle == muscle)
            && (equipment == "Any" || item.equipment == equipment)
            && (search.isEmpty
                || item.name.localizedCaseInsensitiveContains(search)
                || item.muscle.localizedCaseInsensitiveContains(search)
                || item.movement.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Muscle", selection: $muscle) {
                        ForEach(muscles, id: \.self) { Text(AresL10n.tr($0)).tag($0) }
                    }
                    Picker("Equipment", selection: $equipment) {
                        ForEach(equipmentOptions, id: \.self) { Text(AresL10n.tr($0)).tag($0) }
                    }
                }

                Section("Exercise library") {
                    if results.isEmpty {
                        ContentUnavailableView("No matching exercises", systemImage: "magnifyingglass",
                                               description: Text("Try another muscle or equipment filter."))
                    }
                    ForEach(results) { item in
                        let inDay = CoachPlanRules.dayContains(alreadyAdded, item.name)
                        Button {
                            toggle(item.name)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: inDay ? "checkmark.circle"
                                      : selected.contains(item.name) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(inDay ? AresPalette.secondaryLabel : AresPalette.accent)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).font(.headline).foregroundStyle(AresPalette.label)
                                    Text("\(AresL10n.tr(item.muscle)) · \(AresL10n.tr(item.equipment)) · \(AresL10n.tr(item.difficulty))")
                                        .font(.caption)
                                        .foregroundStyle(AresPalette.secondaryLabel)
                                }
                                Spacer()
                                if inDay {
                                    Text("Added").font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                                } else if ExerciseVideoLibrary.match(for: item.name) != nil {
                                    Image(systemName: "play.rectangle")
                                        .foregroundStyle(AresPalette.secondaryLabel)
                                        .accessibilityLabel("Has a demonstration video")
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .disabled(inDay)
                    }
                }

                Section {
                    HStack {
                        TextField("Exercise name", text: $customName)
                        Button("Add") { addCustom() }
                            .disabled(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text("Not in the library?")
                } footer: {
                    Text("Exercises from the library come with demonstration videos and work with the Camera Coach where supported.")
                }
            }
            .searchable(text: $search, prompt: "Search exercises or muscles")
            .navigationTitle("Add exercises")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(AresPalette.background.ignoresSafeArea())
            .tint(AresPalette.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selected.isEmpty ? "Add" : "Add (\(selected.count))") { addSelected() }
                        .fontWeight(.semibold)
                        .disabled(selected.isEmpty)
                }
            }
        }
    }

    private func toggle(_ name: String) {
        if let index = selected.firstIndex(of: name) { selected.remove(at: index) } else { selected.append(name) }
    }

    private func exercise(named name: String, movement: String, equipment: String) -> CoachExercise {
        let start = CoachPlanRules.defaultPrescription(movement: movement, equipment: equipment)
        return CoachExercise(name: name, sets: start.sets, reps: start.reps, restSeconds: start.restSeconds)
    }

    /// The ticked library exercises, in the order the member tapped them.
    private func selectedExercises() -> [CoachExercise] {
        selected.compactMap { name -> CoachExercise? in
            guard let item = CoachExerciseLibrary.all.first(where: { $0.name == name }) else { return nil }
            return exercise(named: item.name, movement: item.movement, equipment: item.equipment)
        }
    }

    private func addSelected() {
        onAdd(selectedExercises())
        dismiss()
    }

    private func addCustom() {
        let name = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !CoachPlanRules.dayContains(alreadyAdded + selected, name) else {
            customName = ""
            return
        }
        // Use the library's details when the typed name matches a library exercise.
        let typed: CoachExercise
        if let item = CoachExerciseLibrary.all.first(where: { CoachMath.key($0.name) == CoachMath.key(name) }) {
            typed = exercise(named: item.name, movement: item.movement, equipment: item.equipment)
        } else {
            typed = CoachExercise(name: name, sets: 3, reps: "8-12", restSeconds: 60)
        }
        // Anything already ticked in the list is added too, in the order tapped.
        onAdd(selectedExercises() + [typed])
        customName = ""
        dismiss()
    }
}
