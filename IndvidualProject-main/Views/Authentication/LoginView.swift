import SwiftUI
import SwiftData

struct LoginView: View {

    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    @Query private var users: [User]

    @State private var email = ""
    @State private var password = ""
    @State private var errorMessage = ""
    @State private var isWorking = false
    @State private var showingPasswordReset = false
    // Set when the device login worked but the Firebase sign-in didn't.
    @State private var cloudError: String?
    @State private var pendingUser: User?
    @State private var pendingPassword = ""

    var body: some View {

        // No NavigationStack here: this screen is pushed from WelcomeView's stack.
        VStack(spacing: 20) {

            TextField("Email", text: $email)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .textContentType(.username)
                .textFieldStyle(.roundedBorder)

            SecureField("Password", text: $password)
                .textContentType(.password)
                .textFieldStyle(.roundedBorder)

            if !errorMessage.isEmpty {

                Text(AresL10n.tr(errorMessage))
                    .foregroundStyle(AresPalette.destructive)
                    .font(.caption)
            }

            Button {
                login()
            } label: {
                if isWorking {
                    ProgressView()
                } else {
                    Text("Login")
                }
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
            .disabled(isWorking)

            Button("Forgot password?") {
                showingPasswordReset = true
            }
            .font(.footnote)
            .disabled(isWorking)

            Spacer()
        }
        .padding()
        .navigationTitle("Login")
        .sheet(isPresented: $showingPasswordReset) {
            PasswordResetView(email: email.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        .alert(
            "Cloud account not connected",
            isPresented: Binding(
                get: { cloudError != nil },
                set: { if !$0 { cloudError = nil } }
            )
        ) {
            Button("Continue Without Cloud") { finishPendingLogin() }
            Button("Stay Here", role: .cancel) { pendingUser = nil; pendingPassword = "" }
        } message: {
            Text(AresL10n.tr(cloudError ?? ""))
        }
    }

    private func login() {

        errorMessage = ""

        let cleanEmail = email
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !cleanEmail.isEmpty, !password.isEmpty else {
            errorMessage = "Please enter your email and password."
            return
        }

        // 1. Account saved on this device.
        if let user = users.first(where: { $0.email.lowercased() == cleanEmail }) {

            guard PasswordHasher.verify(password, against: user.password) else {
                // The password may have been reset by email: check it with Firebase.
                loginWithResetPassword(user: user, email: cleanEmail)
                return
            }

            // Accounts made before hashing still hold the plain password: replace it now.
            if !PasswordHasher.isHashed(user.password) {
                user.password = PasswordHasher.hash(password)
                try? modelContext.save()
            }

            connectCloudThenLogin(user: user, email: cleanEmail)
            return
        }

        // 2. Not on this device (new phone or reinstalled app): try the cloud account.
        let typedPassword = password
        isWorking = true

        Task {
            defer { isWorking = false }
            do {
                let name = try await FirebaseAccountBridge.fetchCloudAccount(
                    email: cleanEmail,
                    password: typedPassword
                )
                let restored = User(
                    name: name,
                    email: cleanEmail,
                    password: PasswordHasher.hash(typedPassword)
                )
                modelContext.insert(restored)
                try modelContext.save()

                // Body details (age, weight, goals) live only on the device, so ask again.
                session.startProfileSetup(for: restored, password: typedPassword)
            } catch {
                errorMessage = FirebaseAccountBridge.loginMessage(for: error)
            }
        }
    }

    /// Signs in to Firebase before opening the app, so a cloud problem is shown here
    /// with Firebase's real reason instead of later on the cloud screens.
    private func connectCloudThenLogin(user: User, email cleanEmail: String) {
        let typedPassword = password
        isWorking = true

        Task {
            defer { isWorking = false }
            do {
                try await FirebaseAccountBridge.signInOrCreate(email: cleanEmail, password: typedPassword)
                session.login(user: user, password: typedPassword)
            } catch {
                pendingUser = user
                pendingPassword = typedPassword
                cloudError = FirebaseAccountBridge.cloudMessage(for: error)
            }
        }
    }

    private func finishPendingLogin() {
        guard let user = pendingUser else { return }
        session.login(user: user, password: pendingPassword)
        pendingUser = nil
        pendingPassword = ""
    }

    /// The typed password doesn't match the one saved on this device. If it is the
    /// cloud account's password (changed with "Forgot password?"), save it and log in.
    private func loginWithResetPassword(user: User, email cleanEmail: String) {
        let typedPassword = password
        isWorking = true

        Task {
            defer { isWorking = false }
            do {
                _ = try await FirebaseAccountBridge.fetchCloudAccount(
                    email: cleanEmail,
                    password: typedPassword
                )
                user.password = PasswordHasher.hash(typedPassword)
                try? modelContext.save()
                session.login(user: user, password: typedPassword)
            } catch {
                errorMessage = FirebaseAccountBridge.loginMessage(for: error)
            }
        }
    }
}
