import SwiftUI
import UIKit
import Combine
import CoreImage.CIFilterBuiltins
import FirebaseAuth

// MARK: - Email verification

/// Shown after sign-up (and to any signed-in member whose email isn't
/// confirmed). Nothing else in the app is reachable from here, and the
/// Firestore rules reject writes from unverified accounts as well.
struct VerifyEmailView: View {

    @EnvironmentObject var session: AppSession

    @State private var message = ""
    @State private var isError = false
    @State private var isChecking = false
    @State private var resendAvailableAt = Date().addingTimeInterval(30)
    @State private var now = Date()

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var email: String { Auth.auth().currentUser?.email ?? "" }
    private var resendSeconds: Int { max(0, Int(resendAvailableAt.timeIntervalSince(now).rounded(.up))) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    AresBrandHeader(title: AresL10n.tr("Check your email"), logoSize: 84)
                        .padding(.top, 20)

                    Image(systemName: "envelope.badge")
                        .font(.system(size: 44))
                        .foregroundStyle(AresPalette.accent)

                    VStack(spacing: 6) {
                        Text("We sent a verification link to")
                            .foregroundStyle(AresPalette.secondaryLabel)
                        Text(verbatim: email)
                            .font(.headline)
                        Text("Open the link to activate your account. Check your spam folder.")
                            .font(.subheadline)
                            .foregroundStyle(AresPalette.secondaryLabel)
                            .multilineTextAlignment(.center)
                            .padding(.top, 6)
                    }

                    if !message.isEmpty {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(isError ? AresPalette.destructive : AresPalette.success)
                            .multilineTextAlignment(.center)
                    }

                    Button(action: { check(userInitiated: true) }) {
                        HStack {
                            if isChecking { ProgressView().tint(AresPalette.onAccent) }
                            Text("I've verified my email").font(.headline)
                        }
                        .frame(maxWidth: 360, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isChecking)

                    Button(action: resend) {
                        Text(resendSeconds > 0
                             ? String(format: AresL10n.tr("Resend email in %ds"), resendSeconds)
                             : AresL10n.tr("Resend verification email"))
                            .frame(maxWidth: 360, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(resendSeconds > 0 || isChecking)

                    Button("Use a different email", role: .destructive) {
                        session.logout()
                    }
                    .font(.subheadline)
                    .padding(.top, 8)
                }
                .padding()
            }
            .background(AresPalette.systemBackground.ignoresSafeArea())
            .tint(AresPalette.accent)
            .onReceive(ticker) { now = $0 }
            // Picks up the verification automatically while this screen is open.
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled else { return }
                    check(userInitiated: false)
                }
            }
        }
    }

    private func check(userInitiated: Bool) {
        guard !isChecking else { return }
        isChecking = userInitiated
        Task {
            defer { isChecking = false }
            do {
                if try await AresAuth.checkEmailVerified() {
                    await session.refresh()
                } else if userInitiated {
                    isError = true
                    message = AresL10n.tr("Your email isn't verified yet. Open the link we sent, then try again.")
                }
            } catch {
                if AresAuth.isSessionInvalid(error) {
                    await session.refresh()
                } else if userInitiated {
                    isError = true
                    message = AresAuth.message(for: error)
                }
            }
        }
    }

    private func resend() {
        Task {
            do {
                try await AresAuth.resendVerificationEmail()
                isError = false
                message = AresL10n.tr("A new verification email is on its way.")
                resendAvailableAt = Date().addingTimeInterval(60)
            } catch {
                isError = true
                message = AresAuth.message(for: error)
                resendAvailableAt = Date().addingTimeInterval(30)
            }
        }
    }
}

// MARK: - Two-factor setup

/// Enrolls an authenticator app (TOTP) as the account's second factor.
/// Used as a required step for every account and from Account Settings.
struct TwoFactorSetupView: View {

    /// When true, shown as the required step after email verification.
    var isRequiredStep = true
    var onFinished: () -> Void = {}

    @EnvironmentObject var session: AppSession
    @Environment(\.dismiss) private var dismiss

    @State private var secret: TOTPSecret?
    @State private var qrURL = ""
    @State private var code = ""
    @State private var errorMessage = ""
    @State private var isWorking = false
    @State private var needsPassword = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 44))
                            .foregroundStyle(AresPalette.accent)
                        Text("Protect your account")
                            .font(.title3.bold())
                        Text("Use a code from an authenticator app each time you sign in.")
                            .font(.subheadline)
                            .foregroundStyle(AresPalette.secondaryLabel)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }

                if let secret {
                    Section {
                        if let qr = Self.qrImage(for: qrURL) {
                            Image(uiImage: qr)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 200, height: 200)
                                .frame(maxWidth: .infinity)
                                .accessibilityLabel("QR code for your authenticator app")
                        }
                        Button {
                            secret.openInOTPApp(withQRCodeURL: qrURL)
                        } label: {
                            Label("Open in authenticator app", systemImage: "arrow.up.forward.app")
                        }
                        HStack {
                            Text(verbatim: Self.grouped(secret.sharedSecretKey()))
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = secret.sharedSecretKey()
                                copied = true
                            } label: {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            }
                            .accessibilityLabel("Copy setup key")
                        }
                    } header: {
                        Text("1. Add Ares to your authenticator app")
                    } footer: {
                        Text("Scan the code, or enter the setup key manually.")
                    }

                    Section("2. Enter the 6-digit code it shows") {
                        TextField("123456", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .font(.title2.monospacedDigit())
                            .multilineTextAlignment(.center)
                            .onChange(of: code) { _, value in
                                let digits = String(value.filter(\.isNumber).prefix(6))
                                if digits != value { code = digits }
                            }
                        Button(action: finish) {
                            HStack {
                                Spacer()
                                if isWorking { ProgressView() }
                                Text("Turn On Two-Factor Authentication")
                                Spacer()
                            }
                        }
                        .disabled(code.count != 6 || isWorking)
                    }
                } else {
                    Section {
                        Button(action: start) {
                            HStack {
                                Spacer()
                                if isWorking { ProgressView() }
                                Text("Set Up Authenticator App")
                                Spacer()
                            }
                        }
                        .disabled(isWorking)
                    }
                }

                if !errorMessage.isEmpty {
                    Section { Text(errorMessage).foregroundStyle(AresPalette.destructive) }
                }

                if isRequiredStep {
                    Section {
                        Button("Sign Out", role: .destructive) { session.logout() }
                    } footer: {
                        Text("Two-factor authentication is required for every Ares account.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AresPalette.background)
            .tint(AresPalette.accent)
            .navigationTitle("Two-Factor Authentication")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isRequiredStep {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .sheet(isPresented: $needsPassword) {
                ReauthenticateView(reason: AresL10n.tr("Confirm your password to set up two-factor authentication.")) {
                    start()
                }
            }
        }
    }

    private func start() {
        errorMessage = ""
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let newSecret = try await AresAuth.beginTOTPEnrollment()
                qrURL = AresAuth.qrCodeURL(for: newSecret)
                secret = newSecret
            } catch {
                if AuthErrorCode(rawValue: (error as NSError).code) == .requiresRecentLogin {
                    needsPassword = true
                } else if AuthErrorCode(rawValue: (error as NSError).code) == .operationNotAllowed {
                    errorMessage = AresL10n.tr("Two-factor authentication isn't enabled for this Ares server yet. Please contact support.")
                } else {
                    errorMessage = AresAuth.message(for: error)
                }
            }
        }
    }

    private func finish() {
        guard let secret else { return }
        errorMessage = ""
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await AresAuth.finishTOTPEnrollment(secret: secret, code: code)
                await session.refresh()
                onFinished()
                if !isRequiredStep { dismiss() }
            } catch {
                code = ""
                if AuthErrorCode(rawValue: (error as NSError).code) == .requiresRecentLogin {
                    // The enrollment session expired; start over after re-auth.
                    self.secret = nil
                    needsPassword = true
                } else {
                    errorMessage = AresAuth.message(for: error)
                }
            }
        }
    }

    private static func grouped(_ key: String) -> String {
        stride(from: 0, to: key.count, by: 4).map { offset -> String in
            let start = key.index(key.startIndex, offsetBy: offset)
            let end = key.index(start, offsetBy: 4, limitedBy: key.endIndex) ?? key.endIndex
            return String(key[start..<end])
        }
        .joined(separator: " ")
    }

    private static func qrImage(for text: String) -> UIImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - Re-authentication

/// Asks for the current password (and the authenticator code if the account
/// has 2FA) before a sensitive change, as Firebase requires a recent sign-in.
struct ReauthenticateView: View {
    let reason: String
    let onSuccess: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var errorMessage = ""
    @State private var isWorking = false
    @State private var challenge: AresSecondFactorChallenge?

    var body: some View {
        NavigationStack {
            Form {
                if AresGoogleAuth.hasPassword {
                    Section {
                        SecureField("Current password", text: $password)
                            .textContentType(.password)
                            .onSubmit(confirm)
                    } footer: {
                        Text(reason)
                    }
                    if !errorMessage.isEmpty {
                        Section { Text(errorMessage).foregroundStyle(AresPalette.destructive) }
                    }
                    Section {
                        Button(action: confirm) {
                            HStack {
                                Spacer()
                                if isWorking { ProgressView() }
                                Text("Continue")
                                Spacer()
                            }
                        }
                        .disabled(password.isEmpty || isWorking)
                    }
                }
                AresGoogleConfirmSection(onChallenge: { challenge = $0 }, onSuccess: succeed)
            }
            .navigationTitle("Confirm It's You")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(item: $challenge) { pending in
                TwoFactorChallengeView(challenge: pending) { _ in
                    challenge = nil
                    succeed()
                }
            }
        }
    }

    private func confirm() {
        errorMessage = ""
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                if let pending = try await AresAuth.reauthenticate(password: password) {
                    challenge = pending
                } else {
                    succeed()
                }
            } catch {
                errorMessage = AresAuth.message(for: error)
            }
        }
    }

    private func succeed() {
        password = ""
        dismiss()
        // Run after the sheet starts closing so a follow-up sheet can present.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onSuccess() }
    }
}
