import SwiftUI
import SwiftData

struct SignUpView: View {

    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    @Query private var users: [User]

    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var errorMessage = ""

    var body: some View {

        // No NavigationStack here: this screen is pushed from WelcomeView's stack.
        VStack(spacing: 16) {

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

            if !errorMessage.isEmpty {

                Text(AresL10n.tr(errorMessage))
                    .foregroundStyle(AresPalette.destructive)
                    .font(.caption)
            }

            Button("Create Account") {
                createAccount()
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)

            Spacer()
        }
        .padding()
        .navigationTitle("Create Account")
    }

    private func createAccount() {

        errorMessage = ""

        let cleanName = name
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let cleanEmail = email
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !cleanName.isEmpty else {
            errorMessage = "Please enter your name."
            return
        }

        guard !cleanEmail.isEmpty else {
            errorMessage = "Please enter your email."
            return
        }

        guard PasswordHasher.isValidEmail(cleanEmail) else {
            errorMessage = "Please enter a valid email address."
            return
        }

        guard !password.isEmpty else {
            errorMessage = "Please enter a password."
            return
        }

        // Firebase needs at least 6 characters, so enforce it here too.
        guard password.count >= PasswordHasher.minimumLength else {
            errorMessage = "Password must be at least 6 characters."
            return
        }

        guard password == confirmPassword else {
            errorMessage = "Passwords do not match."
            return
        }

        let emailAlreadyExists = users.contains {
            $0.email.lowercased() == cleanEmail
        }

        guard !emailAlreadyExists else {
            errorMessage = "An account with this email already exists."
            return
        }

        // Only a salted hash is saved, never the password itself.
        let newUser = User(
            name: cleanName,
            email: cleanEmail,
            password: PasswordHasher.hash(password)
        )

        modelContext.insert(newUser)

        do {

            try modelContext.save()

            // Store the exact user we just created.
            session.startProfileSetup(for: newUser, password: password)

        } catch {

            modelContext.delete(newUser)
            errorMessage = "Could not create the account."
        }
    }
}
