import SwiftUI
import SwiftData

struct LoginView: View {

    @EnvironmentObject var session: AppSession

    @Query private var users: [User]

    @State private var email = ""
    @State private var password = ""
    @State private var errorMessage = ""

    var body: some View {

        NavigationStack {

            VStack(spacing: 20) {

                Text("Login")
                    .font(.largeTitle)
                    .bold()

                TextField("Email", text: $email)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    .textFieldStyle(.roundedBorder)

                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)

                if !errorMessage.isEmpty {

                    Text(AresL10n.tr(errorMessage))
                        .foregroundStyle(AresPalette.destructive)
                        .font(.caption)
                }

                Button("Login") {
                    login()
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)

                Spacer()
            }
            .padding()
            .navigationTitle("Login")
        }
    }

    private func login() {

        let cleanEmail = email
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !cleanEmail.isEmpty, !password.isEmpty else {
            errorMessage = "Please enter your email and password."
            return
        }

        guard let user = users.first(where: {
            $0.email.lowercased() == cleanEmail &&
            $0.password == password
        }) else {

            errorMessage = "Incorrect email or password."
            return
        }

        session.login(user: user)
    }
}
