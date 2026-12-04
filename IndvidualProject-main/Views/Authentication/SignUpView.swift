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

        NavigationStack {

            VStack(spacing: 16) {

                Text("Create Account")
                    .font(.largeTitle)
                    .bold()

                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)

                TextField("Email", text: $email)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    .textFieldStyle(.roundedBorder)

                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)

                SecureField("Confirm Password", text: $confirmPassword)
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
            .navigationTitle("Sign Up")
        }
    }

    private func createAccount() {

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

        guard !password.isEmpty else {
            errorMessage = "Please enter a password."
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

        let newUser = User(
            name: cleanName,
            email: cleanEmail,
            password: password
        )

        modelContext.insert(newUser)

        do {

            try modelContext.save()

            // Store the exact user we just created.
            session.startProfileSetup(for: newUser)

        } catch {

            errorMessage = "Could not create the account."
        }
    }
}
