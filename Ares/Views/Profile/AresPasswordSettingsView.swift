import SwiftUI
import FirebaseAuth

/// Reset Password for a signed-in member (Profile > Account > Reset Password).
///
/// There are two ways: choose a new password after confirming the current one, or,
/// when the current one is forgotten, get the same Firebase reset email as on Log In.
struct AresPasswordSettingsView: View {

    @State private var isChangingPassword = false
    @State private var isConfirmingEmail = false
    @State private var isSending = false
    @State private var linkSent = false
    @State private var message: String?
    @State private var messageIsError = false

    /// False for a member who joined with Google and has no Ares password yet.
    private var hasPassword: Bool { AresGoogleAuth.hasPassword }
    private var email: String { Auth.auth().currentUser?.email ?? "" }

    var body: some View {
        Form {
            Section {
                Button {
                    isChangingPassword = true
                } label: {
                    Label(AresAccountL10n.tr(hasPassword ? "Change Password" : "Choose a Password"), systemImage: "key.fill")
                }
            } footer: {
                Text(AresAccountL10n.tr(hasPassword
                                        ? "Confirm your current password, then choose a new one."
                                        : "You log in with Google. Choose a password to log in with your email too."))
            }

            if hasPassword {
                Section {
                    Button {
                        isConfirmingEmail = true
                    } label: {
                        HStack {
                            Label(AresAccountL10n.tr(linkSent ? "Send Link Again" : "Email Me a Reset Link"),
                                  systemImage: "envelope.fill")
                            Spacer()
                            if isSending { ProgressView() }
                        }
                    }
                    .disabled(isSending || email.isEmpty)
                } header: {
                    Text(AresAccountL10n.tr("Forgot your current password?"))
                } footer: {
                    Text(AresAccountL10n.tr("Open the link in the email to choose a new password. You may need to log in again afterwards."))
                }
            }

            if let message {
                Section {
                    Text(message)
                        .foregroundStyle(messageIsError ? AresPalette.destructive : AresPalette.success)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AresPalette.background)
        .tint(AresPalette.accent)
        .navigationTitle(Text(AresAccountL10n.tr("Reset Password")))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isChangingPassword) {
            ReauthGate(title: SensitiveAction.changePassword.title, reason: SensitiveAction.changePassword.reason) {
                ChangePasswordForm { show($0, isError: false) }
            }
        }
        .alert(Text(AresAccountL10n.tr("Send a reset link?")), isPresented: $isConfirmingEmail) {
            Button("Cancel", role: .cancel) {}
            Button(action: sendLink) { Text(AresAccountL10n.tr("Send")) }
        } message: {
            Text(String(format: AresAccountL10n.tr("We'll email it to %@."), email))
        }
    }

    private func sendLink() {
        message = nil
        isSending = true
        let address = email
        Task {
            defer { isSending = false }
            do {
                try await AresAuth.sendPasswordReset(to: address)
                linkSent = true
                show(String(format: AresAccountL10n.tr("Reset link sent to %@. Check your spam folder too."), address), isError: false)
            } catch {
                show(AresAuth.message(for: error), isError: true)
            }
        }
    }

    private func show(_ text: String, isError: Bool) {
        message = text
        messageIsError = isError
    }
}
