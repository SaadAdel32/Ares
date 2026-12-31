import SwiftUI
import FirebaseAuth

struct SignUpView: View {

    @EnvironmentObject var session: AppSession

    @State private var name = ""
    @State private var username = ""
    @State private var usernameStatus: UsernameStatus = .empty
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var errorMessage = ""
    @State private var isWorking = false

    var body: some View {

        ScrollView {

            VStack(spacing: 16) {

                AresBrandHeader(title: AresL10n.tr("Create Account"), subtitle: "Join Ares with an email address you can access.", logoSize: 84)
                    .padding(.top, 12)

                TextField("Name", text: $name.aresClean)
                    .textContentType(.name)
                    .textFieldStyle(.roundedBorder)

                // Sprint 3 (Tariq): choose a unique @username when creating the account.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text(verbatim: "@")
                            .foregroundStyle(AresPalette.secondaryLabel)
                        TextField("Username", text: $username.aresClean)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.nickname)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(AresPalette.systemBackground, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(AresPalette.separator, lineWidth: 0.5))

                    usernameStatusRow
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .task(id: username) { await checkUsername() }

                TextField("Email", text: $email.aresClean)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textFieldStyle(.roundedBorder)

                SecureField("Password", text: $password.aresClean)
                    .textContentType(.newPassword)
                    .textFieldStyle(.roundedBorder)

                SecureField("Confirm Password", text: $confirmPassword.aresClean)
                    .textContentType(.newPassword)
                    .textFieldStyle(.roundedBorder)

                Text("At least 8 characters, with letters and numbers.")
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !errorMessage.isEmpty {
                    Text(errorMessage)
                        .foregroundStyle(AresPalette.destructive)
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button(action: createAccount) {
                    HStack {
                        if isWorking { ProgressView().tint(AresPalette.onAccent) }
                        Text("Create Account").font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking)

                AresGoogleSignInSection()
            }
            .padding()
        }
        .background(AresPalette.systemBackground.ignoresSafeArea())
        .navigationTitle("Sign Up")
        .navigationBarTitleDisplayMode(.inline)
        .tint(AresPalette.accent)
    }

    // MARK: Username

    enum UsernameStatus: Equatable {
        case empty, invalid, checking, available, taken, unknown
    }

    @ViewBuilder
    private var usernameStatusRow: some View {
        switch usernameStatus {
        case .empty, .invalid:
            Text("3–20 characters: letters, numbers, dots or underscores.")
                .foregroundStyle(usernameStatus == .invalid ? AresPalette.destructive : AresPalette.secondaryLabel)
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Checking…").foregroundStyle(AresPalette.secondaryLabel)
            }
        case .available:
            Label("Available", systemImage: "checkmark.circle.fill")
                .foregroundStyle(AresPalette.success)
        case .taken:
            Label("Already taken", systemImage: "xmark.circle.fill")
                .foregroundStyle(AresPalette.destructive)
        case .unknown:
            Text("Couldn't check right now. It's checked again after sign-up.")
                .foregroundStyle(AresPalette.secondaryLabel)
        }
    }

    /// Checks the username shortly after the member stops typing.
    private func checkUsername() async {
        let clean = AresProfileSync.normalizedUsername(username)
        guard !clean.isEmpty else { usernameStatus = .empty; return }
        guard AresProfileSync.isValidUsername(clean) else { usernameStatus = .invalid; return }
        usernameStatus = .checking
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        do {
            let available = try await AresProfileSync.isUsernameAvailable(clean)
            guard !Task.isCancelled else { return }
            usernameStatus = available ? .available : .taken
        } catch {
            guard !Task.isCancelled else { return }
            usernameStatus = .unknown
        }
    }

    private func createAccount() {
        errorMessage = ""
        let cleanUsername = AresProfileSync.normalizedUsername(username)

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmail = AresEmailPolicy.normalize(email)

        guard !cleanName.isEmpty else {
            errorMessage = AresL10n.tr("Please enter your name.")
            return
        }
        guard cleanName.count <= 50 else {
            errorMessage = AresL10n.tr("Names can be up to 50 characters.")
            return
        }
        guard AresProfileSync.isValidUsername(cleanUsername) else {
            usernameStatus = cleanUsername.isEmpty ? .empty : .invalid
            errorMessage = AresL10n.tr("Choose a username: 3–20 characters, letters, numbers, dots or underscores.")
            return
        }
        guard usernameStatus != .taken else {
            errorMessage = AresL10n.tr("That username is already taken.")
            return
        }
        if let problem = AresEmailPolicy.problem(with: cleanEmail) {
            errorMessage = problem.message
            return
        }
        if let problem = AresPasswordPolicy.problem(with: password, email: cleanEmail) {
            errorMessage = problem
            return
        }
        guard password == confirmPassword else {
            errorMessage = AresL10n.tr("Passwords do not match.")
            return
        }

        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                // Check the name once more right before creating the account.
                if (try? await AresProfileSync.isUsernameAvailable(cleanUsername)) == false {
                    usernameStatus = .taken
                    errorMessage = AresL10n.tr("That username is already taken.")
                    return
                }
                let user = try await AresAuth.register(name: cleanName, email: cleanEmail, password: password)
                // Claimed right after the email is verified (see AppSession).
                AresProfileSync.setPendingUsername(cleanUsername, uid: user.uid)
                password = ""
                confirmPassword = ""
                session.didAuthenticate(user)
            } catch {
                errorMessage = AresAuth.message(for: error)
            }
        }
    }
}
