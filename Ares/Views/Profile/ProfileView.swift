import SwiftUI
import SwiftData

struct ProfileView: View {

    @EnvironmentObject var session: AppSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme

    @AppStorage("appearanceMode")
    private var appearanceMode = "system"

    @AppStorage(AresL10n.storageKey)
    private var languageCode = AppLanguage.system.rawValue

    @ObservedObject private var staff = AresStaffSession.shared

    @State private var showingEditProfile = false
    @State private var showingLogoutAlert = false

    var body: some View {

        NavigationStack {

            Form {

                profileHeader

                Section {
                    AresProRow()
                }

                personalInformation

                nutritionTargets

                appearanceSection

                languageSection

                accountSection
            }
            .scrollContentBackground(.hidden)
            .background(AresPalette.background)
            .foregroundStyle(AresPalette.label)
            .tint(AresPalette.accent)
            .navigationTitle("Profile")
            .toolbar {

                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }

                ToolbarItem(
                    placement: .topBarTrailing
                ) {

                    Button("Edit") {
                        showingEditProfile = true
                    }
                }
            }
            .sheet(
                isPresented: $showingEditProfile
            ) {

                NavigationStack {
                    AccountSettingsView(showsDoneButton: true)
                }
                .environmentObject(session)
            }
            .alert(
                "Log Out?",
                isPresented: $showingLogoutAlert
            ) {

                Button(
                    "Cancel",
                    role: .cancel
                ) {}

                Button(
                    "Log Out",
                    role: .destructive
                ) {

                    session.logout()
                }

            } message: {

                Text(
                    "Are you sure you want to log out?"
                )
            }
        }
    }

    private var profileHeader: some View {

        Section {

            VStack(spacing: 12) {

                Button {
                    showingEditProfile = true
                } label: {
                    AresAvatar(
                        imageData: session.currentUser?.profileImageData,
                        size: 80
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Edit Profile")

                Text(
                    session.currentUser?.name ?? "User"
                )
                .font(.title2)
                .fontWeight(.bold)

                if let username = session.currentUser?.username, !username.isEmpty {
                    Text(verbatim: "@\(username)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AresPalette.accent)
                }

                Text(
                    session.currentUser?.email ?? ""
                )
                .font(.subheadline)
                .foregroundStyle(AresPalette.secondaryLabel)
            }
            .frame(
                maxWidth: .infinity
            )
            .padding(.vertical, 10)
        }
    }

    private var personalInformation: some View {

        Section("Personal Information") {

            profileRow(
                title: "Age",
                value: "\(session.currentUser?.age ?? 0) years"
            )

            profileRow(
                title: "Height",
                value: "\(Int(session.currentUser?.height ?? 0)) cm"
            )

            profileRow(
                title: "Weight",
                value: "\(Int(session.currentUser?.weight ?? 0)) kg"
            )

            profileRow(
                title: "Goal",
                value: session.currentUser?.goal ?? "Not set"
            )

            profileRow(
                title: "BMI",
                value: String(
                    format: "%.1f",
                    session.currentUser?.bmi ?? 0
                )
            )
        }
    }

    private var nutritionTargets: some View {

        Section("Daily Targets") {

            profileRow(
                title: "Calories",
                value: "\(Int(session.currentUser?.dailyCalories ?? 0)) kcal"
            )

            profileRow(
                title: "Protein",
                value: "\(Int(session.currentUser?.proteinTarget ?? 0)) g"
            )

            profileRow(
                title: "Carbohydrates",
                value: "\(Int(session.currentUser?.carbsTarget ?? 0)) g"
            )

            profileRow(
                title: "Fat",
                value: "\(Int(session.currentUser?.fatTarget ?? 0)) g"
            )
        }
    }

    private var appearanceSection: some View {

        Section("Appearance") {

            Picker(
                "Theme",
                selection: $appearanceMode
            ) {

                Text("System")
                    .tag("system")

                Text("Light")
                    .tag("light")

                Text("Dark")
                    .tag("dark")
            }
        }
    }

    private var languageSection: some View {

        Section {

            Picker(
                "Language",
                selection: aresLanguageBinding($languageCode)
            ) {

                ForEach(AppLanguage.allCases) { language in
                    Text(verbatim: language.displayName)
                        .tag(language)
                }
            }
        } header: {
            Text("Language")
        } footer: {
            Text("System follows your iPhone's language. The app updates right away.")
        }
    }

    private var accountSection: some View {

        Section("Account") {

            NavigationLink {
                AccountSettingsView()
                    .environmentObject(session)
            } label: {
                Label("Edit Profile & Account", systemImage: "person.badge.shield.checkmark")
            }

            // Sprint 4 (Abdulla): change or reset the password while signed in.
            NavigationLink {
                AresPasswordSettingsView()
            } label: {
                Label(AresAccountL10n.tr("Reset Password"), systemImage: "key.fill")
            }

            if staff.isStaff {
                HStack {
                    Text("Role")
                    Spacer()
                    AresRoleBadge(role: staff.role)
                }
            }

            Button(
                "Log Out",
                role: .destructive
            ) {

                showingLogoutAlert = true
            }
        }
    }

    private func profileRow(
        title: String,
        value: String
    ) -> some View {

        HStack {

            Text(AresL10n.tr(title))

            Spacer()

            Text(value)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
    }
}
