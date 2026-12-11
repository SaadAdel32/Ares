import SwiftUI

struct SignUpView: View {

    @EnvironmentObject var session: AppSession

    @State private var name = ""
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

                TextField("Name", text: $name)
                    .textContentType(.name)
                    .textFieldStyle(.roundedBorder)

                TextField("Email", text: $email)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textFieldStyle(.roundedBorder)

                SecureField("Password", text: $password)
                    .textContentType(.newPassword)
                    .textFieldStyle(.roundedBorder)

                SecureField("Confirm Password", text: $confirmPassword)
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
            }
            .padding()
        }
        .background(AresPalette.systemBackground.ignoresSafeArea())
        .navigationTitle("Sign Up")
        .navigationBarTitleDisplayMode(.inline)
        .tint(AresPalette.accent)
    }

    private func createAccount() {
        errorMessage = ""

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
                let user = try await AresAuth.register(name: cleanName, email: cleanEmail, password: password)
                password = ""
                confirmPassword = ""
                session.didAuthenticate(user)
            } catch {
                errorMessage = AresAuth.message(for: error)
            }
        }
    }
}
