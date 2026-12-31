
import SwiftUI
import SwiftData

struct EditProfileView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    @State private var age = ""
    @State private var height = ""
    @State private var weight = ""

    @State private var heightFeet = ""
    @State private var heightInches = ""
    @State private var weightPounds = ""

    @State private var useImperial = false

    @State private var goal = "Maintain Weight"
    @State private var errorMessage = ""

    private let kgToLb = 2.2046226218

    private let goals = [
        "Lose Fat",
        "Maintain Weight",
        "Gain Muscle",
        "Gain Weight"
    ]

    var body: some View {

        NavigationStack {

            Form {

                Section("Measurement Units") {

                    Picker(
                        "Units",
                        selection: $useImperial
                    ) {

                        Text("Metric")
                            .tag(false)

                        Text("Imperial")
                            .tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: useImperial) { _, imperial in

                        if imperial {
                            updateImperialFields()
                        } else {
                            updateMetricFields()
                        }
                    }
                }

                Section("Personal Information") {

                    ageInput

                    heightInput

                    weightInput
                }

                Section("Goal") {

                    Picker(
                        "Fitness Goal",
                        selection: $goal
                    ) {

                        ForEach(goals, id: \.self) { item in

                            Text(AresL10n.tr(item))
                                .tag(item)
                        }
                    }
                }

                if !errorMessage.isEmpty {

                    Section {

                        Text(AresL10n.tr(errorMessage))
                            .foregroundStyle(AresPalette.accent)
                    }
                }

                Section {

                    Button {

                        saveProfile()

                    } label: {

                        HStack {

                            Spacer()

                            Text("Save Changes")
                                .fontWeight(.semibold)

                            Spacer()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AresPalette.background)
            .foregroundStyle(AresPalette.label)
            .tint(AresPalette.accent)
            .navigationTitle("Height, Weight & Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {

                ToolbarItem(
                    placement: .topBarLeading
                ) {

                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                loadCurrentValues()
            }
        }
    }

    // MARK: - Age

    private var ageInput: some View {

        VStack(alignment: .leading, spacing: 10) {

            HStack {

                Text("Age")
                    .fontWeight(.medium)

                Spacer()

                TextField("Age", text: $age)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)

                Text("years")
                    .foregroundStyle(.secondary)
            }

            Slider(
                value: Binding(
                    get: {
                        min(
                            max(Double(age) ?? 16, 16),
                            60
                        )
                    },
                    set: {
                        age = String(Int($0))
                    }
                ),
                in: 16...60,
                step: 1
            )
            .tint(AresPalette.accent)

            rangeLabels("16 years", "60 years")
        }
        .padding(.vertical, 5)
    }

    // MARK: - Height

    private var heightInput: some View {

        VStack(alignment: .leading, spacing: 10) {

            Text("Height")
                .fontWeight(.medium)

            if useImperial {

                HStack(spacing: 12) {

                    TextField(
                        "Feet",
                        text: $heightFeet
                    )
                    .keyboardType(.numberPad)
                    .onChange(of: heightFeet) { _, _ in
                        updateHeightFromFeet()
                    }

                    Text("ft")
                        .foregroundStyle(.secondary)

                    TextField(
                        "Inches",
                        text: $heightInches
                    )
                    .keyboardType(.numberPad)
                    .onChange(of: heightInches) { _, _ in
                        updateHeightFromFeet()
                    }

                    Text("in")
                        .foregroundStyle(.secondary)
                }

            } else {

                HStack {

                    TextField(
                        "Height",
                        text: $height
                    )
                    .keyboardType(.decimalPad)

                    Text("cm")
                        .foregroundStyle(.secondary)
                }
            }

            Slider(
                value: Binding(
                    get: {
                        min(
                            max(Double(height) ?? 140, 140),
                            220
                        )
                    },
                    set: { newValue in

                        height = String(
                            format: "%.1f",
                            newValue
                        )

                        updateImperialHeight()
                    }
                ),
                in: 140...220,
                step: 1
            )
            .tint(AresPalette.accent)

            if useImperial {
                rangeLabels("4 ft 7 in", "7 ft 3 in")
            } else {
                rangeLabels("140 cm", "220 cm")
            }
        }
        .padding(.vertical, 5)
    }

    // MARK: - Weight

    private var weightInput: some View {

        VStack(alignment: .leading, spacing: 10) {

            Text("Weight")
                .fontWeight(.medium)

            HStack {

                if useImperial {

                    TextField(
                        "Weight",
                        text: $weightPounds
                    )
                    .keyboardType(.decimalPad)
                    .onChange(of: weightPounds) { _, _ in
                        updateWeightFromPounds()
                    }

                    Text("lb")
                        .foregroundStyle(.secondary)

                } else {

                    TextField(
                        "Weight",
                        text: $weight
                    )
                    .keyboardType(.decimalPad)

                    Text("kg")
                        .foregroundStyle(.secondary)
                }
            }

            Slider(
                value: Binding(
                    get: {
                        min(
                            max(Double(weight) ?? 40, 40),
                            200
                        )
                    },
                    set: { newValue in

                        weight = String(
                            format: "%.1f",
                            newValue
                        )

                        updateImperialWeight()
                    }
                ),
                in: 40...200,
                step: 0.5
            )
            .tint(AresPalette.accent)

            if useImperial {
                rangeLabels("88 lb", "441 lb")
            } else {
                rangeLabels("40 kg", "200 kg")
            }
        }
        .padding(.vertical, 5)
    }

    // MARK: - Range Labels

    private func rangeLabels(
        _ minimum: String,
        _ maximum: String
    ) -> some View {

        HStack {

            Text(AresL10n.tr(minimum))

            Spacer()

            Text(AresL10n.tr(maximum))
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    // MARK: - Unit Conversion

    private func updateImperialFields() {
        updateImperialHeight()
        updateImperialWeight()
    }

    private func updateMetricFields() {
        updateHeightFromFeet()
        updateWeightFromPounds()
    }

    private func updateImperialHeight() {

        guard let centimeters = Double(height),
              centimeters > 0 else {
            return
        }

        let totalInches = Int(
            (centimeters / 2.54).rounded()
        )

        heightFeet = String(totalInches / 12)
        heightInches = String(totalInches % 12)
    }

    private func updateHeightFromFeet() {

        guard let feet = Int(heightFeet),
              let inches = Int(heightInches),
              feet >= 0,
              (0...11).contains(inches) else {
            return
        }

        let centimeters =
            Double(feet * 12 + inches) * 2.54

        height = String(
            format: "%.2f",
            centimeters
        )
    }

    private func updateImperialWeight() {

        guard let kilograms = Double(weight),
              kilograms > 0 else {
            return
        }

        weightPounds = String(
            format: "%.1f",
            kilograms * kgToLb
        )
    }

    private func updateWeightFromPounds() {

        guard let pounds = Double(weightPounds),
              pounds > 0 else {
            return
        }

        weight = String(
            format: "%.2f",
            pounds / kgToLb
        )
    }

    // MARK: - Load Current Values

    private func loadCurrentValues() {

        guard let user = session.currentUser else {
            return
        }

        age = "\(user.age)"
        height = "\(user.height)"
        weight = "\(user.weight)"

        goal = user.goal.isEmpty
            ? "Maintain Weight"
            : user.goal

        updateImperialFields()
    }

    // MARK: - Save

    private func saveProfile() {

        guard let user = session.currentUser else {

            errorMessage = "No user is logged in."
            return
        }

        guard let ageValue = Int(age),
              (16...60).contains(ageValue) else {

            errorMessage =
                "Please enter an age between 16 and 60."
            return
        }

        guard let heightValue = Double(height),
              heightValue.isFinite,
              heightValue > 0 else {

            errorMessage = "Please enter a valid height."
            return
        }

        guard let weightValue = Double(weight),
              weightValue.isFinite,
              weightValue > 0 else {

            errorMessage = "Please enter a valid weight."
            return
        }

        let result = NutritionCalculator.calculate(
            age: ageValue,
            height: heightValue,
            weight: weightValue,
            goal: goal
        )

        user.age = ageValue
        user.height = heightValue
        user.weight = weightValue
        user.goal = goal

        user.bmi = result.bmi
        user.dailyCalories = result.calories
        user.proteinTarget = result.protein
        user.carbsTarget = result.carbs
        user.fatTarget = result.fat

        user.isProfileComplete = true
        errorMessage = ""

        Task {
            do {
                // Saves on this device and to the member's Firestore profile.
                try await session.saveProfile()
                dismiss()
            } catch {
                errorMessage = AresL10n.tr("Saved on this device, but your cloud profile couldn't be updated. Check your connection and save again.")
                    + "\n" + error.localizedDescription
            }
        }
    }
}
