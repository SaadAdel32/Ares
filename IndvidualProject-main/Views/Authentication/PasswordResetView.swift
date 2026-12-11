import SwiftUI
import FirebaseAuth

// Password reset for the Log In screen.
//
// Ares accounts are saved on the device, with a matching Firebase account (see
// FirebaseAccountBridge). Firebase emails the reset link and owns the new password.
// The device copy catches up the next time the member logs in: LoginView checks
// the typed password with Firebase when it doesn't match the saved one, and then
// saves the new password's hash on the device.

extension FirebaseAccountBridge {

    /// Asks Firebase to email a password reset link.
    static func sendPasswordReset(to email: String) async throws {
        AresFirebase.configureIfNeeded()
        try await Auth.auth().sendPasswordReset(withEmail: email)
    }

    /// Message for a failed reset request.
    static func resetMessage(for error: Error) -> String {
        switch (error as NSError).code {
        case 17008: return "Please enter a valid email address."
        case 17011: return "No Ares cloud account uses this email."
        case 17020: return "Could not reach the server. Check your internet connection."
        case 17010: return "Too many attempts. Try again in a few minutes."
        default: return "Could not send the reset email. Please try again."
        }
    }
}

struct PasswordResetView: View {

    @Environment(\.dismiss) private var dismiss

    @State private var email: String
    @State private var errorMessage = ""
    @State private var isSending = false
    @State private var sentTo: String?

    init(email: String = "") {
        _email = State(initialValue: email)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {

                if let sentTo {
                    Label("Check your email", systemImage: "envelope.badge")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AresPalette.success)

                    Text("If an Ares account uses \(sentTo), we sent it a link to choose a new password. Check your spam folder if it doesn't arrive in a few minutes.")
                        .foregroundStyle(AresPalette.secondaryLabel)

                    Text("Then log in with your new password.")
                        .foregroundStyle(AresPalette.secondaryLabel)

                    Button {
                        dismiss()
                    } label: {
                        Text("Back to Log In").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                } else {
                    Text("Enter your account email and we'll send you a link to reset your password.")
                        .foregroundStyle(AresPalette.secondaryLabel)

                    TextField("Email", text: $email)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textFieldStyle(.roundedBorder)

                    if !errorMessage.isEmpty {
                        Text(AresL10n.tr(errorMessage))
                            .foregroundStyle(AresPalette.destructive)
                            .font(.caption)
                    }

                    Button {
                        sendLink()
                    } label: {
                        Group {
                            if isSending {
                                ProgressView()
                            } else {
                                Text("Send Reset Link")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSending)
                }

                Spacer()
            }
            .padding()
            .navigationTitle("Reset Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func sendLink() {
        errorMessage = ""

        let cleanEmail = email
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard PasswordHasher.isValidEmail(cleanEmail) else {
            errorMessage = "Please enter a valid email address."
            return
        }

        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await FirebaseAccountBridge.sendPasswordReset(to: cleanEmail)
                sentTo = cleanEmail
            } catch {
                errorMessage = FirebaseAccountBridge.resetMessage(for: error)
            }
        }
    }
}
