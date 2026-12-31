import SwiftUI
import SwiftData
import FirebaseAuth

struct LoginView: View {

    @EnvironmentObject var session: AppSession
    @Environment(\.modelContext) private var modelContext

    @State private var email = ""
    @State private var password = ""
    @State private var errorMessage = ""
    @State private var infoMessage = ""
    @State private var isWorking = false
    @State private var challenge: AresSecondFactorChallenge?

    var body: some View {

        ScrollView {

            VStack(spacing: 18) {

                AresBrandHeader(title: AresL10n.tr("Welcome back"), subtitle: "Log in to your Ares account.", logoSize: 84)
                    .padding(.top, 12)

                TextField("Email", text: $email.aresClean)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textFieldStyle(.roundedBorder)

                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(login)

                if !errorMessage.isEmpty {
                    Text(errorMessage)
                        .foregroundStyle(AresPalette.destructive)
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !infoMessage.isEmpty {
                    Text(infoMessage)
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button(action: login) {
                    HStack {
                        if isWorking { ProgressView().tint(AresPalette.onAccent) }
                        Text("Log In").font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking)

                Button("Forgot password?", action: resetPassword)
                    .font(.subheadline)
                    .disabled(isWorking)

                AresGoogleSignInSection()
            }
            .padding()
        }
        .background(AresPalette.systemBackground.ignoresSafeArea())
        .navigationTitle("Log In")
        .navigationBarTitleDisplayMode(.inline)
        .tint(AresPalette.accent)
        .sheet(item: $challenge) { pending in
            TwoFactorChallengeView(challenge: pending) { user in
                challenge = nil
                session.didAuthenticate(user)
            }
        }
    }

    private func login() {
        let cleanEmail = AresEmailPolicy.normalize(email)
        errorMessage = ""
        infoMessage = ""

        guard !cleanEmail.isEmpty, !password.isEmpty else {
            errorMessage = AresL10n.tr("Please enter your email and password.")
            return
        }
        guard AresEmailPolicy.isWellFormed(cleanEmail) else {
            errorMessage = AresEmailPolicy.Problem.malformed.message
            return
        }

        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                switch try await AresAuth.signIn(email: cleanEmail, password: password) {
                case .signedIn(let user):
                    password = ""
                    session.didAuthenticate(user)
                case .needsSecondFactor(let pending):
                    challenge = pending
                }
            } catch {
                if await migrateLegacyAccountIfPossible(email: cleanEmail, after: error) { return }
                errorMessage = AresAuth.message(for: error)
            }
        }
    }

    /// Accounts created by older versions of Ares lived only on this device.
    /// If the member types that account's email and password and no Firebase
    /// account exists yet, create the Firebase account once (the local
    /// profile and meal history are then linked to it by email).
    private func migrateLegacyAccountIfPossible(email: String, after error: Error) async -> Bool {
        let code = AuthErrorCode(rawValue: (error as NSError).code)
        guard code == .invalidCredential || code == .userNotFound || code == .wrongPassword,
              let legacy = AresProfileSync.legacyAccount(email: email, password: password, in: modelContext)
        else { return false }

        if let policyProblem = AresPasswordPolicy.problem(with: password, email: email) {
            errorMessage = AresL10n.tr("Ares accounts now need a stronger password.") + " " + policyProblem
                + " " + AresL10n.tr("Create a new account with the same email to keep your history.")
            return true
        }

        do {
            let user = try await AresAuth.register(name: legacy.name, email: email, password: password)
            password = ""
            session.didAuthenticate(user)
        } catch {
            // emailAlreadyInUse: a cloud account exists with a different
            // password, so this really is a wrong password.
            errorMessage = AresAuth.message(for: error)
        }
        return true
    }

    private func resetPassword() {
        let cleanEmail = AresEmailPolicy.normalize(email)
        errorMessage = ""
        infoMessage = ""
        guard AresEmailPolicy.isWellFormed(cleanEmail) else {
            errorMessage = AresL10n.tr("Enter your account's email above, then tap Forgot password.")
            return
        }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await AresAuth.sendPasswordReset(to: cleanEmail)
            } catch {
                if AresAuth.isNetworkError(error) {
                    errorMessage = AresAuth.message(for: error)
                    return
                }
                // Don't reveal whether an account exists for this address.
            }
            infoMessage = AresL10n.tr("If an account exists for that email, we've sent a link to reset the password.")
        }
    }
}

/// Asks for the authenticator-app code that completes a sign-in or a
/// re-authentication on an account with two-factor authentication.
struct TwoFactorChallengeView: View {
    let challenge: AresSecondFactorChallenge
    let onSuccess: (FirebaseAuth.User) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var errorMessage = ""
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 44))
                            .foregroundStyle(AresPalette.accent)
                        Text("Enter the 6-digit code from your authenticator app.")
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }

                Section {
                    TextField("123456", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .font(.title2.monospacedDigit())
                        .multilineTextAlignment(.center)
                        .onChange(of: code) { _, value in
                            let digits = String(value.filter(\.isNumber).prefix(6))
                            if digits != value { code = digits }
                            if digits.count == 6, !isWorking { verify() }
                        }
                } footer: {
                    if challenge.totpHint == nil {
                        Text("This account's second factor isn't an authenticator app. Contact Ares support.")
                    }
                }

                if !errorMessage.isEmpty {
                    Section { Text(errorMessage).foregroundStyle(AresPalette.destructive) }
                }

                Section {
                    Button(action: verify) {
                        HStack {
                            Spacer()
                            if isWorking { ProgressView() }
                            Text("Verify")
                            Spacer()
                        }
                    }
                    .disabled(code.count != 6 || isWorking || challenge.totpHint == nil)
                }
            }
            .navigationTitle("Two-Factor Authentication")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .interactiveDismissDisabled(isWorking)
        }
    }

    private func verify() {
        errorMessage = ""
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let user = try await AresAuth.resolve(challenge, code: code)
                onSuccess(user)
                dismiss()
            } catch {
                code = ""
                errorMessage = AresAuth.message(for: error)
            }
        }
    }
}
