
import SwiftUI
import SwiftData

struct ProfileSetupView: View {

    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    @State private var age = ""
    @State private var height = ""
    @State private var weight = ""

    @State private var heightFeet = ""
    @State private var heightInches = ""
    @State private var weightPounds = ""

    @State private var useImperial = false

    @State private var goal = "Lose Fat"
    @State private var errorMessage = ""

    private let kgToLb = 2.2046226218

    var body: some View {

        NavigationStack {

            ScrollView {

                VStack(alignment: .leading, spacing: 24) {

                    header

                    unitSelector

                    ageCard

                    heightCard

                    weightCard

                    goalSection

                    if !errorMessage.isEmpty {

                        Text(AresL10n.tr(errorMessage))
                            .font(.subheadline)
                            .foregroundStyle(AresPalette.accent)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(AresPalette.destructive.opacity(0.08))
                            )
                    }

                    Button {
                        saveProfile()
                    } label: {

                        HStack {

                            Text("Calculate My Nutrition")
                                .fontWeight(.semibold)

                            Spacer()

                            Image(systemName: "arrow.right")
                        }
                        .foregroundStyle(AresPalette.onAccent)
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(AresPalette.accent)
                        )
                    }
                    .padding(.top, 5)
                }
                .padding(20)
                .padding(.bottom, 30)
            }
            .background(
                AresPalette.background
                    .ignoresSafeArea()
            )
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    // MARK: - Header

    private var header: some View {

        VStack(alignment: .leading, spacing: 8) {

            ZStack {

                Circle()
                    .fill(AresPalette.accent.opacity(0.12))
                    .frame(width: 65, height: 65)

                Image(systemName: "figure.run")
                    .font(.system(size: 28))
                    .foregroundStyle(AresPalette.accent)
            }

            Text("Build Your Profile")
                .font(.system(size: 30, weight: .bold))

            Text(
                "Tell us a little about yourself so NutriPlan can calculate your nutrition goals."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Units

    private var unitSelector: some View {

        VStack(alignment: .leading, spacing: 12) {

            Text("Measurement Units")
                .font(.headline)

            Picker(
                "Measurement Units",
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
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(AresPalette.card)
        )
    }

    // MARK: - Age

    private var ageCard: some View {

        VStack(alignment: .leading, spacing: 12) {

            cardHeader(
                title: "Age",
                subtitle: "How old are you?",
                icon: "person.fill"
            )

            HStack {

                TextField("19", text: $age)
                    .keyboardType(.numberPad)
                    .font(.system(size: 24, weight: .bold))

                Text("years")
                    .foregroundStyle(.secondary)
            }
            .padding()
            .background(inputBackground)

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
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Height

    private var heightCard: some View {

        VStack(alignment: .leading, spacing: 12) {

            cardHeader(
                title: "Height",
                subtitle: "Your current height",
                icon: "ruler.fill"
            )

            if useImperial {

                HStack(spacing: 12) {

                    HStack {

                        TextField(
                            "5",
                            text: $heightFeet
                        )
                        .keyboardType(.numberPad)
                        .onChange(of: heightFeet) { _, _ in
                            updateHeightFromFeet()
                        }

                        Text("ft")
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(inputBackground)

                    HStack {

                        TextField(
                            "10",
                            text: $heightInches
                        )
                        .keyboardType(.numberPad)
                        .onChange(of: heightInches) { _, _ in
                            updateHeightFromFeet()
                        }

                        Text("in")
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(inputBackground)
                }

            } else {

                HStack {

                    TextField(
                        "177",
                        text: $height
                    )
                    .keyboardType(.decimalPad)
                    .font(.system(size: 24, weight: .bold))

                    Text("cm")
                        .foregroundStyle(.secondary)
                }
                .padding()
                .background(inputBackground)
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
                rangeLabels(
                    "4 ft 7 in",
                    "7 ft 3 in"
                )
            } else {
                rangeLabels(
                    "140 cm",
                    "220 cm"
                )
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Weight

    private var weightCard: some View {

        VStack(alignment: .leading, spacing: 12) {

            cardHeader(
                title: "Current Weight",
                subtitle: "Your current weight",
                icon: "scalemass.fill"
            )

            HStack {

                if useImperial {

                    TextField(
                        "185",
                        text: $weightPounds
                    )
                    .keyboardType(.decimalPad)
                    .font(.system(size: 24, weight: .bold))
                    .onChange(of: weightPounds) { _, _ in
                        updateWeightFromPounds()
                    }

                    Text("lb")
                        .foregroundStyle(.secondary)

                } else {

                    TextField(
                        "84",
                        text: $weight
                    )
                    .keyboardType(.decimalPad)
                    .font(.system(size: 24, weight: .bold))

                    Text("kg")
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .background(inputBackground)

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
                rangeLabels(
                    "88 lb",
                    "441 lb"
                )
            } else {
                rangeLabels(
                    "40 kg",
                    "200 kg"
                )
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Shared UI

    private func cardHeader(
        title: String,
        subtitle: String,
        icon: String
    ) -> some View {

        HStack(spacing: 12) {

            ZStack {

                RoundedRectangle(cornerRadius: 12)
                    .fill(AresPalette.accent.opacity(0.1))
                    .frame(width: 42, height: 42)

                Image(systemName: icon)
                    .foregroundStyle(AresPalette.accent)
            }

            VStack(alignment: .leading, spacing: 3) {

                Text(AresL10n.tr(title))
                    .font(.system(size: 16, weight: .semibold))

                Text(AresL10n.tr(subtitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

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

    private var inputBackground: some View {

        RoundedRectangle(cornerRadius: 14)
            .fill(AresPalette.cardInset)
    }

    private var cardBackground: some View {

        RoundedRectangle(cornerRadius: 20)
            .fill(AresPalette.card)
    }

    // MARK: - Goal

    private var goalSection: some View {

        VStack(alignment: .leading, spacing: 12) {

            Text("What's your goal?")
                .font(.system(size: 19, weight: .bold))

            Text("Choose what you want to achieve.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 10) {

                goalCard(
                    title: "Lose Fat",
                    subtitle: "Reduce body weight",
                    icon: "flame.fill"
                )

                goalCard(
                    title: "Maintain Weight",
                    subtitle: "Keep your current weight",
                    icon: "equal.circle.fill"
                )

                goalCard(
                    title: "Gain Muscle",
                    subtitle: "Build strength and muscle",
                    icon: "figure.strengthtraining.traditional"
                )

                goalCard(
                    title: "Gain Weight",
                    subtitle: "Increase body weight",
                    icon: "arrow.up.circle.fill"
                )
            }
        }
    }

    private func goalCard(
        title: String,
        subtitle: String,
        icon: String
    ) -> some View {

        Button {

            goal = title

        } label: {

            HStack(spacing: 14) {

                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(
                        goal == title ? AresPalette.onAccent : AresPalette.accent
                    )
                    .frame(width: 42, height: 42)
                    .background(
                        Circle()
                            .fill(
                                goal == title
                                ? AresPalette.accent
                                : AresPalette.accent.opacity(0.1)
                            )
                    )

                VStack(alignment: .leading, spacing: 3) {

                    Text(AresL10n.tr(title))
                        .font(
                            .system(
                                size: 15,
                                weight: .semibold
                            )
                        )

                    Text(AresL10n.tr(subtitle))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(
                    systemName: goal == title
                    ? "checkmark.circle.fill"
                    : "circle"
                )
                .font(.title3)
                .foregroundStyle(
                    goal == title ? AresPalette.accent : AresPalette.secondaryLabel
                )
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 17)
                    .fill(
                        goal == title
                        ? AresPalette.accent.opacity(0.08)
                        : AresPalette.card
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 17)
                    .stroke(
                        goal == title
                        ? AresPalette.accent
                        : Color.clear,
                        lineWidth: 1.5
                    )
            )
        }
        .buttonStyle(.plain)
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

        do {
            try modelContext.save()
            session.finishProfileSetup()
        } catch {
            errorMessage = "Could not save your profile."
        }
    }
}
