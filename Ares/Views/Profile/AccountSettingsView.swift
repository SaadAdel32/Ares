import SwiftUI
import SwiftData
import PhotosUI
import UIKit
import FirebaseAuth

/// The member's account editor (Profile → Edit, or Profile → Account & Security):
/// profile picture, name, username, email, password, body measurements and
/// goal, two-factor authentication, and deleting the account.
///
/// Sensitive changes (email, password, 2FA, deletion) first confirm the
/// current password, and the authenticator code when 2FA is on, because
/// Firebase requires a recent sign-in for them. That confirmation happens in
/// the same sheet as the change itself (`ReauthGate`).
struct AccountSettingsView: View {

    /// Shows a Done button (when presented as its own sheet).
    var showsDoneButton = false

    @EnvironmentObject var session: AppSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var username = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var status: String?
    @State private var statusIsError = false
    @State private var isWorking = false
    @State private var sheet: AccountSheet?

    private var firebaseUser: FirebaseAuth.User? { Auth.auth().currentUser }
    private var user: User? { session.currentUser }

    private var hasProfileChanges: Bool {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUsername = AresProfileSync.normalizedUsername(username)
        return cleanName != (user?.name ?? "") || cleanUsername != (user?.username ?? "")
    }

    var body: some View {
        Form {
            photoSection
            profileSection
            bodySection
            signInSection
            twoFactorSection

            if let status {
                Section {
                    Text(status)
                        .foregroundStyle(statusIsError ? AresPalette.destructive : AresPalette.success)
                }
            }

            Section {
                Button("Delete Account…", role: .destructive) { sheet = .secure(.deleteAccount) }
            } footer: {
                Text("Deletes your account and data permanently. This can't be undone.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(AresPalette.background)
        .tint(AresPalette.accent)
        .navigationTitle("Edit Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .disabled(isWorking)
        .overlay { if isWorking { ProgressView().controlSize(.large) } }
        .onAppear(perform: loadFields)
        .onChange(of: session.currentUser?.username) { _, _ in loadFields() }
        .task(id: photoItem) { await loadPhoto() }
        .sheet(item: $sheet) { destination in
            sheetContent(for: destination)
        }
    }

    // MARK: - Sections

    private var photoSection: some View {
        Section {
            HStack(spacing: 16) {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    ZStack(alignment: .bottomTrailing) {
                        AresAvatar(imageData: user?.profileImageData, size: 84)
                        Image(systemName: "camera.circle.fill")
                            .font(.system(size: 26))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(AresPalette.onAccent, AresPalette.accent)
                            .background(Circle().fill(AresPalette.card))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change profile picture")

                VStack(alignment: .leading, spacing: 10) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(user?.profileImageData == nil ? "Add Photo" : "Change Photo", systemImage: "photo")
                    }
                    if user?.profileImageData != nil {
                        Button("Remove Photo", role: .destructive) { updatePhoto(nil) }
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Profile Picture")
        }
    }

    private var profileSection: some View {
        Section {
            LabeledContent("Name") {
                TextField("Your name", text: $name.aresClean)
                    .textContentType(.name)
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("Username") {
                HStack(spacing: 2) {
                    Text(verbatim: "@").foregroundStyle(AresPalette.secondaryLabel)
                    TextField("username", text: $username.aresClean)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                }
                .frame(maxWidth: 220, alignment: .trailing)
            }
            Button("Save Changes", action: saveProfileFields)
                .disabled(!hasProfileChanges)
        } header: {
            Text("Profile")
        } footer: {
            Text("3–20 lowercase letters, numbers, dots or underscores.")
        }
    }

    private var bodySection: some View {
        Section("Body & Goal") {
            Button {
                sheet = .bodyAndGoal
            } label: {
                HStack {
                    Label("Height, Weight & Goal", systemImage: "figure.strengthtraining.traditional")
                    Spacer()
                    if let user, user.hasCompletedProfile {
                        Text("\(Int(user.height)) cm · \(Int(user.weight)) kg")
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AresPalette.tertiaryLabel)
                }
            }
            .foregroundStyle(AresPalette.label)
        }
    }

    private var signInSection: some View {
        Section {
            Button {
                sheet = .secure(.changeEmail)
            } label: {
                row(title: "Email", value: firebaseUser?.email ?? "", verified: firebaseUser?.isEmailVerified == true)
            }
            Button {
                sheet = .secure(.changePassword)
            } label: {
                row(title: "Password", value: AresGoogleAuth.hasPassword ? "••••••••" : AresL10n.tr("Not set"), verified: false)
            }
        } header: {
            Text("Sign-In")
        } footer: {
            if AresGoogleAuth.hasPassword {
                Text("Changes need your current password.")
            } else {
                Text(AresAccountL10n.tr("You log in with Google. Changes need you to confirm with Google."))
            }
        }
    }

    private var twoFactorSection: some View {
        Section {
            HStack {
                Label("Authenticator app", systemImage: "lock.shield")
                Spacer()
                Text(AresAuth.hasSecondFactor ? AresL10n.tr("On") : AresL10n.tr("Off"))
                    .foregroundStyle(AresAuth.hasSecondFactor ? AresPalette.success : AresPalette.secondaryLabel)
            }
            if AresAuth.hasSecondFactor {
                Button("Move to a New Authenticator App…") { sheet = .secure(.resetTwoFactor) }
                if !AresSecurityConfig.requireTwoFactor {
                    Button("Turn Off Two-Factor Authentication…", role: .destructive) { sheet = .secure(.disableTwoFactor) }
                }
            } else {
                Button("Set Up Two-Factor Authentication…") { sheet = .setUpTwoFactor }
            }
        } header: {
            Text("Two-Factor Authentication")
        } footer: {
            Text(AresAuth.hasSecondFactor
                 ? AresL10n.tr("A code from your authenticator app is required every time you sign in.")
                 : AresL10n.tr("Optional. Adds a code from an authenticator app to every sign-in, so a stolen password isn't enough to get into your account."))
        }
    }

    private func row(title: String, value: String, verified: Bool) -> some View {
        HStack {
            Text(AresL10n.tr(title)).foregroundStyle(AresPalette.label)
            Spacer()
            Text(verbatim: value)
                .foregroundStyle(AresPalette.secondaryLabel)
                .lineLimit(1)
                .truncationMode(.middle)
            if verified {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(AresPalette.success)
                    .accessibilityLabel("Verified")
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AresPalette.tertiaryLabel)
        }
    }

    @ViewBuilder
    private func sheetContent(for destination: AccountSheet) -> some View {
        switch destination {
        case .bodyAndGoal:
            EditProfileView()
                .environmentObject(session)
        case .setUpTwoFactor:
            TwoFactorSetupView(isRequiredStep: false) {
                report(AresL10n.tr("Two-factor authentication is on."), isError: false)
            }
            .environmentObject(session)
        case .secure(let action):
            ReauthGate(title: action.title, reason: action.reason) {
                switch action {
                case .changeEmail:
                    ChangeEmailForm { report($0, isError: false) }
                case .changePassword:
                    ChangePasswordForm { report($0, isError: false) }
                case .resetTwoFactor, .disableTwoFactor, .deleteAccount:
                    ConfirmedActionView(action: action) { await perform(action) }
                }
            }
        }
    }

    // MARK: - Actions

    private func loadFields() {
        name = user?.name ?? ""
        username = user?.username ?? ""
    }

    private func report(_ message: String, isError: Bool) {
        status = message
        statusIsError = isError
    }

    private func saveProfileFields() {
        guard let user else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUsername = AresProfileSync.normalizedUsername(username)
        guard (1...50).contains(cleanName.count) else {
            report(AresL10n.tr("Names need 1–50 characters."), isError: true)
            return
        }
        if cleanUsername != user.username, !AresProfileSync.isValidUsername(cleanUsername) {
            report(AresProfileSync.UsernameError.invalid.errorDescription ?? "", isError: true)
            return
        }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                if cleanUsername != user.username {
                    try await AresProfileSync.claimUsername(cleanUsername, for: user)
                }
                if cleanName != user.name {
                    try await AresAuth.updateDisplayName(cleanName)
                    user.name = cleanName
                }
                try await session.saveProfile()
                username = user.username
                report(AresL10n.tr("Profile updated."), isError: false)
            } catch {
                report((error as? LocalizedError)?.errorDescription ?? AresAuth.message(for: error), isError: true)
            }
        }
    }

    private func loadPhoto() async {
        guard let photoItem else { return }
        defer { self.photoItem = nil }
        do {
            guard let data = try await photoItem.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let avatar = Self.avatarJPEG(from: image) else {
                report(AresL10n.tr("That photo couldn't be used. Choose another one."), isError: true)
                return
            }
            updatePhoto(avatar)
        } catch {
            report(AresL10n.tr("That photo couldn't be loaded."), isError: true)
        }
    }

    private func updatePhoto(_ data: Data?) {
        guard let user else { return }
        let previous = user.profileImageData
        let previousLink = user.profilePhotoURL
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                // Sprint 3: the photo goes to Cloudinary and the profile keeps the link.
                // Without Cloudinary set up, it is stored in the profile as before.
                if let data, AresCloudinary.isConfigured {
                    user.profilePhotoURL = try await AresCloudinary.upload(
                        data: data,
                        fileName: "avatar.jpg",
                        mimeType: "image/jpeg",
                        type: .image,
                        folder: "ares/profiles"
                    ).absoluteString
                } else {
                    user.profilePhotoURL = nil
                }
                user.profileImageData = data
                try await session.saveProfile()
                report(data == nil ? AresL10n.tr("Photo removed.") : AresL10n.tr("Photo updated."), isError: false)
            } catch {
                user.profileImageData = previous
                user.profilePhotoURL = previousLink
                try? modelContext.save()
                report(AresAuth.message(for: error), isError: true)
            }
        }
    }

    /// Runs after the password (and code) were confirmed. Returns an error message, or nil.
    private func perform(_ action: SensitiveAction) async -> String? {
        do {
            switch action {
            case .resetTwoFactor, .disableTwoFactor:
                for factor in AresAuth.enrolledFactors {
                    try await AresAuth.removeSecondFactor(factor)
                }
                await session.refresh()
                if action == .resetTwoFactor {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { sheet = .setUpTwoFactor }
                } else {
                    report(AresL10n.tr("Two-factor authentication is off."), isError: false)
                }
            case .deleteAccount:
                guard let user, let uid = firebaseUser?.uid else { return AresAuthError.notSignedIn.errorDescription }
                // Sprint 2: the member's food log is in Firestore too.
                try? await AresMealSync.deleteAllCloudMeals(uid: uid)
                // Sprint 3: and the weigh-ins.
                try? await AresWeightSync.deleteAllCloudEntries(uid: uid)
                try await AresProfileSync.deleteCloudProfile(uid: uid)
                try await AresAuth.deleteAccount()
                let localID = user.id
                try? modelContext.delete(model: MealEntry.self, where: #Predicate { $0.userID == localID })
                try? modelContext.delete(model: WeightEntry.self, where: #Predicate { $0.userID == localID })
                modelContext.delete(user)
                try? modelContext.save()
                session.logout()
            case .changeEmail, .changePassword:
                break
            }
            return nil
        } catch {
            return AresAuth.message(for: error)
        }
    }

    /// Square-cropped 400 px JPEG under `AresProfileSync.maxAvatarBytes`.
    static func avatarJPEG(from image: UIImage) -> Data? {
        let side: CGFloat = 400
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scale = max(side / max(image.size.width, 1), side / max(image.size.height, 1))
        let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2)
        let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
        var quality: CGFloat = 0.8
        while quality >= 0.3 {
            if let data = square.jpegData(compressionQuality: quality), data.count <= AresProfileSync.maxAvatarBytes {
                return data
            }
            quality -= 0.1
        }
        return nil
    }
}

// MARK: - Models

enum SensitiveAction: Hashable {
    case changeEmail, changePassword, resetTwoFactor, disableTwoFactor, deleteAccount

    var title: String {
        switch self {
        case .changeEmail: return AresL10n.tr("Change Email")
        case .changePassword: return AresL10n.tr("Change Password")
        case .resetTwoFactor: return AresL10n.tr("New Authenticator App")
        case .disableTwoFactor: return AresL10n.tr("Turn Off Two-Factor")
        case .deleteAccount: return AresL10n.tr("Delete Account")
        }
    }

    var reason: String {
        switch self {
        case .changeEmail: return AresL10n.tr("Confirm your password to change your email address.")
        case .changePassword: return AresL10n.tr("Confirm your current password to choose a new one.")
        case .resetTwoFactor: return AresL10n.tr("Confirm your password to change your authenticator app.")
        case .disableTwoFactor: return AresL10n.tr("Confirm your password to turn off two-factor authentication.")
        case .deleteAccount: return AresL10n.tr("Confirm your password to delete your account.")
        }
    }
}

private enum AccountSheet: Identifiable {
    case bodyAndGoal
    case setUpTwoFactor
    case secure(SensitiveAction)

    var id: String {
        switch self {
        case .bodyAndGoal: return "body"
        case .setUpTwoFactor: return "2fa"
        case .secure(let action): return "secure-\(action)"
        }
    }
}

// MARK: - Re-authentication gate

/// Confirms the current password (and the authenticator code when 2FA is
/// on) and then shows `content`, all inside one sheet.
struct ReauthGate<Content: View>: View {
    let title: String
    let reason: String
    let content: () -> Content

    init(title: String, reason: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.reason = reason
        self.content = content
    }

    @Environment(\.dismiss) private var dismiss
    @State private var confirmed = false
    @State private var password = ""
    @State private var code = ""
    @State private var challenge: AresSecondFactorChallenge?
    @State private var errorMessage = ""
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            Group {
                if confirmed {
                    content()
                } else {
                    Form {
                        if challenge == nil {
                            if AresGoogleAuth.hasPassword {
                                Section {
                                    SecureField("Current password", text: $password)
                                        .textContentType(.password)
                                        .onSubmit(confirmPassword)
                                } footer: {
                                    Text(reason)
                                }
                            }
                        } else {
                            Section {
                                TextField("123456", text: $code)
                                    .keyboardType(.numberPad)
                                    .textContentType(.oneTimeCode)
                                    .font(.title2.monospacedDigit())
                                    .multilineTextAlignment(.center)
                                    .onChange(of: code) { _, value in
                                        let digits = String(value.filter(\.isNumber).prefix(6))
                                        if digits != value { code = digits }
                                    }
                            } footer: {
                                Text("Enter the 6-digit code from your authenticator app.")
                            }
                        }
                        if !errorMessage.isEmpty {
                            Section { Text(errorMessage).foregroundStyle(AresPalette.destructive) }
                        }
                        if AresGoogleAuth.hasPassword || challenge != nil {
                            Section {
                                Button(action: challenge == nil ? confirmPassword : confirmCode) {
                                    HStack {
                                        Spacer()
                                        if isWorking { ProgressView() }
                                        Text("Continue")
                                        Spacer()
                                    }
                                }
                                .disabled(isWorking || (challenge == nil ? password.isEmpty : code.count != 6))
                            }
                        }
                        if challenge == nil {
                            AresGoogleConfirmSection(onChallenge: { challenge = $0 }, onSuccess: succeed)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func confirmPassword() {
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

    private func confirmCode() {
        guard let challenge else { return }
        errorMessage = ""
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await AresAuth.resolve(challenge, code: code)
                succeed()
            } catch {
                code = ""
                errorMessage = AresAuth.message(for: error)
            }
        }
    }

    private func succeed() {
        password = ""
        code = ""
        withAnimation { confirmed = true }
    }
}

/// Final confirmation for 2FA changes and account deletion (after re-auth).
private struct ConfirmedActionView: View {
    let action: SensitiveAction
    let run: () async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage = ""
    @State private var isWorking = false

    private var explanation: String {
        switch action {
        case .resetTwoFactor:
            return AresL10n.tr("Your current authenticator app will stop working for Ares, and you'll set up the new one right away. You may be asked to sign in again.")
        case .disableTwoFactor:
            return AresL10n.tr("Signing in will only need your password. You may be asked to sign in again afterwards.")
        case .deleteAccount:
            return AresL10n.tr("Your login, cloud profile, username, saved posts and the meals stored on this iPhone are permanently deleted. Posts and achievements you shared stay visible unless you delete them first.")
        default:
            return ""
        }
    }

    var body: some View {
        Form {
            Section { Text(explanation) }
            if !errorMessage.isEmpty {
                Section { Text(errorMessage).foregroundStyle(AresPalette.destructive) }
            }
            Section {
                Button(role: action == .resetTwoFactor ? nil : .destructive) {
                    isWorking = true
                    Task {
                        let error = await run()
                        isWorking = false
                        if let error { errorMessage = error } else { dismiss() }
                    }
                } label: {
                    HStack {
                        Spacer()
                        if isWorking { ProgressView() }
                        Text(action.title)
                        Spacer()
                    }
                }
                .disabled(isWorking)
            }
        }
    }
}

// MARK: - Change email

private struct ChangeEmailForm: View {
    let onDone: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newEmail = ""
    @State private var errorMessage = ""
    @State private var isWorking = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Current", value: Auth.auth().currentUser?.email ?? "")
                TextField("New email", text: $newEmail.aresClean)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
            } footer: {
                Text("We'll email a link to the new address. The change applies after you open it.")
            }
            if !errorMessage.isEmpty {
                Section { Text(errorMessage).foregroundStyle(AresPalette.destructive) }
            }
            Section {
                Button(action: send) {
                    HStack {
                        Spacer()
                        if isWorking { ProgressView() }
                        Text("Send Confirmation Link")
                        Spacer()
                    }
                }
                .disabled(isWorking || newEmail.isEmpty)
            }
        }
    }

    private func send() {
        let clean = AresEmailPolicy.normalize(newEmail)
        if let problem = AresEmailPolicy.problem(with: clean) {
            errorMessage = problem.message
            return
        }
        guard clean != AresEmailPolicy.normalize(Auth.auth().currentUser?.email ?? "") else {
            errorMessage = AresL10n.tr("That's already your email address.")
            return
        }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await AresAuth.requestEmailChange(to: clean)
                onDone(String(format: AresL10n.tr("Confirmation link sent to %@. Open it to finish changing your email."), clean))
                dismiss()
            } catch {
                errorMessage = AresAuth.message(for: error)
            }
        }
    }
}

// MARK: - Change password

struct ChangePasswordForm: View {
    let onDone: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var errorMessage = ""
    @State private var isWorking = false

    var body: some View {
        Form {
            Section {
                SecureField("New password", text: $newPassword.aresClean)
                    .textContentType(.newPassword)
                SecureField("Confirm new password", text: $confirmPassword.aresClean)
                    .textContentType(.newPassword)
            } footer: {
                Text("At least 8 characters, with letters and numbers.")
            }
            if !errorMessage.isEmpty {
                Section { Text(errorMessage).foregroundStyle(AresPalette.destructive) }
            }
            Section {
                Button(action: save) {
                    HStack {
                        Spacer()
                        if isWorking { ProgressView() }
                        Text("Change Password")
                        Spacer()
                    }
                }
                .disabled(isWorking || newPassword.isEmpty)
            }
        }
    }

    private func save() {
        if let problem = AresPasswordPolicy.problem(with: newPassword, email: Auth.auth().currentUser?.email ?? "") {
            errorMessage = problem
            return
        }
        guard newPassword == confirmPassword else {
            errorMessage = AresL10n.tr("Passwords do not match.")
            return
        }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await AresAuth.updatePassword(to: newPassword)
                onDone(AresL10n.tr("Password changed."))
                dismiss()
            } catch {
                errorMessage = AresAuth.message(for: error)
            }
        }
    }
}
