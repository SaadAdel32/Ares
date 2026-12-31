import SwiftUI
import Combine
import FirebaseAuth
@preconcurrency import FirebaseFirestore

// Developer-only screen that runs create, read, update and delete checks against
// Firestore and shows each result. It is reached from More > Developer, which only
// exists in Debug builds (see AresMoreView).
//
// Every check cleans up after itself. The generic checks use the
// devDatabaseTests collection; the water and step checks call AresTrackingService,
// so they also test those service functions end to end. The Cloudinary checks upload
// a 1-pixel photo to ares/tests. The app can't delete Cloudinary files (that needs
// the API secret), so each run leaves one of these tiny photos in that folder.

struct AresDatabaseCheck: Identifiable {
    enum State: Equatable {
        case waiting
        case running
        case passed
        case failed(String)
    }

    let id: Int
    let title: String
    var state: State = .waiting
    var detail = ""
    var milliseconds: Int?
}

nonisolated struct AresDatabaseCheckFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor
final class AresDatabaseTestRunner: ObservableObject {

    @Published private(set) var checks: [AresDatabaseCheck] = []
    @Published private(set) var isRunning = false
    @Published private(set) var lastRun: Date?

    private typealias Step = (title: String, run: @MainActor () async throws -> String)

    private var db: Firestore { FirebaseService.shared.db }
    private let tracking = AresTrackingService.shared

    // Shared between steps of one run.
    private var runID = ""
    private var testDocument: DocumentReference?
    private var waterLogID: String?
    private var photoLink: URL?
    private var photoLinkDocument: DocumentReference?
    /// A fixed past day, so the step checks never touch a real day's record.
    private let stepTestDay = "2000-01-01"

    init() {
        AresFirebase.configureIfNeeded()
        checks = steps().enumerated().map { AresDatabaseCheck(id: $0.offset, title: $0.element.title) }
    }

    var passedCount: Int { checks.filter { $0.state == .passed }.count }
    var failedCount: Int {
        checks.filter { if case .failed = $0.state { return true } else { return false } }.count
    }

    func runAll() async {
        guard !isRunning else { return }
        isRunning = true
        runID = UUID().uuidString
        testDocument = nil
        waterLogID = nil
        photoLink = nil
        photoLinkDocument = nil

        let list = steps()
        checks = list.enumerated().map { AresDatabaseCheck(id: $0.offset, title: $0.element.title) }

        for (index, step) in list.enumerated() {
            checks[index].state = .running
            let start = Date()
            do {
                checks[index].detail = try await step.run()
                checks[index].state = .passed
            } catch {
                checks[index].state = .failed(error.localizedDescription)
            }
            checks[index].milliseconds = Int(Date().timeIntervalSince(start) * 1000)
        }

        await cleanUp()
        lastRun = Date()
        isRunning = false
    }

    // MARK: - Checks

    private func steps() -> [Step] {
        [
            ("Firebase sign-in", { [unowned self] in try self.checkSignIn() }),
            ("Create test document", { [unowned self] in try await self.createDocument() }),
            ("Read test document", { [unowned self] in try await self.readDocument(expecting: 1) }),
            ("Update test document", { [unowned self] in try await self.updateDocument() }),
            ("Delete test document", { [unowned self] in try await self.deleteDocument() }),
            ("Water: add log", { [unowned self] in try await self.waterAdd() }),
            ("Water: read today's logs", { [unowned self] in try await self.waterRead(expectingMl: 250) }),
            ("Water: update log", { [unowned self] in try await self.waterUpdate() }),
            ("Water: delete log", { [unowned self] in try await self.waterDelete() }),
            ("Steps: save day", { [unowned self] in try await self.stepsSave() }),
            ("Steps: add to day", { [unowned self] in try await self.stepsAdd() }),
            ("Steps: delete day", { [unowned self] in try await self.stepsDelete() }),
            ("Cloudinary: upload test photo", { [unowned self] in try await self.cloudinaryUpload() }),
            ("Cloudinary: save link in Firestore", { [unowned self] in try await self.cloudinarySaveLink() }),
            ("Cloudinary: open photo from saved link", { [unowned self] in try await self.cloudinaryOpen() }),
            ("Rules: other member's data is blocked", { [unowned self] in try await self.rulesBlockOthers() })
        ]
    }

    private func uid() throws -> String {
        guard let uid = Auth.auth().currentUser?.uid else {
            throw AresDatabaseCheckFailure(message: Self.notSignedInReason())
        }
        return uid
    }

    /// Explains why there is no Firebase user, using the cloud account bridge's status.
    static func notSignedInReason() -> String {
        switch FirebaseAccountBridge.current?.status {
        case .failed(let message)?:
            return "Not signed in to Firebase: \(AresL10n.tr(message))"
        case .connecting?:
            return "Still connecting to Firebase. Wait a moment and run the checks again."
        default:
            return "Not signed in to Firebase. Use Connect Cloud Account above, or log out and log in again."
        }
    }

    private func checkSignIn() throws -> String {
        let id = try uid()
        let email = Auth.auth().currentUser?.email ?? "no email"
        return "\(email) · uid \(id.prefix(8))…"
    }

    private func createDocument() async throws -> String {
        let ref = db.collection("devDatabaseTests").document()
        try await ref.setData([
            "userId": try uid(),
            "runId": runID,
            "counter": 1,
            "note": "Ares database test",
            "createdAt": Date()
        ])
        testDocument = ref
        return "devDatabaseTests/\(ref.documentID)"
    }

    private func readDocument(expecting counter: Int) async throws -> String {
        let ref = try requireTestDocument()
        let snapshot = try await ref.getDocument(source: .server)
        guard snapshot.exists, let data = snapshot.data() else {
            throw AresDatabaseCheckFailure(message: "Document was not found on the server.")
        }
        guard data["runId"] as? String == runID else {
            throw AresDatabaseCheckFailure(message: "runId does not match.")
        }
        guard AresTrackingNumbers.int(data["counter"]) == counter else {
            throw AresDatabaseCheckFailure(message: "counter is \(data["counter"] ?? "missing"), expected \(counter).")
        }
        return "Read back runId and counter = \(counter) from the server"
    }

    private func updateDocument() async throws -> String {
        let ref = try requireTestDocument()
        try await ref.updateData(["counter": 2, "updatedAt": Date()])
        _ = try await readDocument(expecting: 2)
        return "counter changed 1 → 2 and confirmed on the server"
    }

    private func deleteDocument() async throws -> String {
        let ref = try requireTestDocument()
        try await ref.delete()
        let snapshot = try await ref.getDocument(source: .server)
        guard !snapshot.exists else {
            throw AresDatabaseCheckFailure(message: "Document still exists after delete.")
        }
        testDocument = nil
        return "Deleted and confirmed gone"
    }

    private func requireTestDocument() throws -> DocumentReference {
        guard let testDocument else {
            throw AresDatabaseCheckFailure(message: "Skipped: the create check did not succeed.")
        }
        return testDocument
    }

    private func waterAdd() async throws -> String {
        let log = try await tracking.addWater(amountMl: 250)
        waterLogID = log.id
        return "Added 250 ml (waterLogs/\(log.id))"
    }

    private func waterRead(expectingMl amount: Int) async throws -> String {
        let id = try requireWaterLog()
        let logs = try await tracking.waterLogs()
        guard let log = logs.first(where: { $0.id == id }) else {
            throw AresDatabaseCheckFailure(message: "The new log is missing from today's logs.")
        }
        guard log.amountMl == amount else {
            throw AresDatabaseCheckFailure(message: "Amount is \(log.amountMl) ml, expected \(amount) ml.")
        }
        let summary = AresWaterSummary(dayKey: log.dayKey, logs: logs)
        return "Found it. Today: \(summary.totalMl) ml in \(summary.entries) logs"
    }

    private func waterUpdate() async throws -> String {
        let id = try requireWaterLog()
        try await tracking.updateWater(id: id, amountMl: 300)
        _ = try await waterRead(expectingMl: 300)
        return "Amount changed 250 → 300 ml and confirmed"
    }

    private func waterDelete() async throws -> String {
        let id = try requireWaterLog()
        try await tracking.deleteWater(id: id)
        let logs = try await tracking.waterLogs()
        guard !logs.contains(where: { $0.id == id }) else {
            throw AresDatabaseCheckFailure(message: "Log still listed after delete.")
        }
        waterLogID = nil
        return "Deleted and confirmed gone"
    }

    private func requireWaterLog() throws -> String {
        guard let waterLogID else {
            throw AresDatabaseCheckFailure(message: "Skipped: the add check did not succeed.")
        }
        return waterLogID
    }

    private func stepsSave() async throws -> String {
        try await tracking.saveSteps(1_234, for: stepTestDay)
        guard let entry = try await tracking.stepEntry(for: stepTestDay), entry.steps == 1_234 else {
            throw AresDatabaseCheckFailure(message: "Saved steps were not read back.")
        }
        return "Saved 1,234 steps for test day \(stepTestDay) and read them back"
    }

    private func stepsAdd() async throws -> String {
        try await tracking.addSteps(766, for: stepTestDay)
        guard let entry = try await tracking.stepEntry(for: stepTestDay) else {
            throw AresDatabaseCheckFailure(message: "Step record is missing.")
        }
        guard entry.steps == 2_000 else {
            throw AresDatabaseCheckFailure(message: "Steps are \(entry.steps), expected 2,000.")
        }
        return "1,234 + 766 = 2,000 confirmed"
    }

    private func stepsDelete() async throws -> String {
        try await tracking.deleteSteps(for: stepTestDay)
        let entry = try await tracking.stepEntry(for: stepTestDay)
        guard entry == nil else {
            throw AresDatabaseCheckFailure(message: "Step record still exists after delete.")
        }
        return "Deleted and confirmed gone"
    }

    // MARK: Cloudinary (Sprint 4)

    /// A 1 x 1 pixel PNG.
    private static let testPhoto = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")

    private func cloudinaryUpload() async throws -> String {
        guard let photo = Self.testPhoto else {
            throw AresDatabaseCheckFailure(message: "The test photo could not be read.")
        }
        let link = try await AresCloudinary.upload(
            data: photo, fileName: "database-test.png", mimeType: "image/png",
            type: .image, folder: "ares/tests"
        )
        guard AresCloudinary.isCloudinaryLink(link.absoluteString) else {
            throw AresDatabaseCheckFailure(message: "Unexpected link: \(link.absoluteString)")
        }
        photoLink = link
        return "Uploaded to ares/tests (\(link.lastPathComponent))"
    }

    private func cloudinarySaveLink() async throws -> String {
        guard let photoLink else {
            throw AresDatabaseCheckFailure(message: "Skipped: the upload check did not succeed.")
        }
        let ref = db.collection("devDatabaseTests").document()
        photoLinkDocument = ref
        try await ref.setData([
            "userId": try uid(),
            "runId": runID,
            "photoURL": photoLink.absoluteString,
            "createdAt": Date()
        ])
        _ = try await savedPhotoLink()
        return "Link saved and read back from the server"
    }

    private func cloudinaryOpen() async throws -> String {
        let link = try await savedPhotoLink()
        let (data, response) = try await URLSession.shared.data(from: link)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, response.mimeType?.hasPrefix("image/") == true else {
            throw AresDatabaseCheckFailure(message: "The link did not return a photo (HTTP \(status)).")
        }
        return "Downloaded the photo (\(data.count) bytes)"
    }

    /// The link stored in Firestore, which must match the uploaded photo.
    private func savedPhotoLink() async throws -> URL {
        guard let photoLinkDocument, let photoLink else {
            throw AresDatabaseCheckFailure(message: "Skipped: no link was saved.")
        }
        let snapshot = try await photoLinkDocument.getDocument(source: .server)
        guard let saved = snapshot.data()?["photoURL"] as? String, saved == photoLink.absoluteString else {
            throw AresDatabaseCheckFailure(message: "The saved link does not match the uploaded photo.")
        }
        return photoLink
    }

    /// Writing a record for a different member must be refused by the security rules.
    private func rulesBlockOthers() async throws -> String {
        let ref = db.collection("devDatabaseTests").document()
        do {
            try await ref.setData(["userId": "someone-else", "runId": runID, "counter": 1])
        } catch {
            // 7 = Firestore "permission denied".
            if (error as NSError).code == 7 {
                return "Refused with permission denied, as expected"
            }
            throw error
        }
        try? await ref.delete()
        throw AresDatabaseCheckFailure(message: "The write was allowed. Publish Firebase/firestore.rules.")
    }

    /// Removes anything a failed run left behind.
    private func cleanUp() async {
        if let testDocument { try? await testDocument.delete() }
        if let waterLogID { try? await tracking.deleteWater(id: waterLogID) }
        if let photoLinkDocument { try? await photoLinkDocument.delete() }
        try? await tracking.deleteSteps(for: stepTestDay)
        testDocument = nil
        waterLogID = nil
        photoLink = nil
        photoLinkDocument = nil
    }
}

struct AresDatabaseTestView: View {

    @StateObject private var runner = AresDatabaseTestRunner()

    var body: some View {
        List {
            if let bridge = FirebaseAccountBridge.current {
                AresCloudConnectSection(bridge: bridge)
            } else {
                Section("Cloud account") {
                    Text("The cloud connection hasn't started. Close and reopen the app.")
                        .font(.caption)
                        .foregroundStyle(AresPalette.destructive)
                }
            }

            Section {
                Button {
                    Task { await runner.runAll() }
                } label: {
                    HStack {
                        Label("Run All Checks", systemImage: "play.circle.fill")
                        Spacer()
                        if runner.isRunning { ProgressView() }
                    }
                }
                .disabled(runner.isRunning)

                if let lastRun = runner.lastRun {
                    HStack {
                        Text("\(runner.passedCount) passed, \(runner.failedCount) failed")
                            .font(.headline)
                            .foregroundStyle(runner.failedCount == 0 ? AresPalette.success : AresPalette.destructive)
                        Spacer()
                        Text(lastRun, style: .time)
                            .font(.caption)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                }
            } footer: {
                Text("Runs create, read, update and delete checks against Firestore with your signed-in account, and uploads a 1-pixel photo to Cloudinary. Test records are deleted afterwards. \(AresBuildInfo.label)")
            }

            Section("Checks") {
                ForEach(runner.checks) { check in
                    AresDatabaseCheckRow(check: check)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AresPalette.background)
        .navigationTitle("Database Test")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Shows the cloud account status and lets the member connect it by typing their
/// password again, without logging out. All checks need this connection.
private struct AresCloudConnectSection: View {
    @ObservedObject var bridge: FirebaseAccountBridge
    @State private var password = ""

    var body: some View {
        Section {
            switch bridge.status {
            case .connected:
                Label("Connected as \(Auth.auth().currentUser?.email ?? bridge.memberEmail)", systemImage: "checkmark.icloud")
                    .foregroundStyle(AresPalette.success)
            case .connecting:
                HStack {
                    ProgressView()
                    Text("Connecting…")
                }
            case .failed, .signedOut:
                if case .failed(let message) = bridge.status {
                    Text(AresL10n.tr(message))
                        .font(.caption)
                        .foregroundStyle(AresPalette.destructive)
                } else {
                    Text("Not connected.")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                SecureField("Password for \(bridge.memberEmail)", text: $password)
                    .textContentType(.password)
                Button("Connect Cloud Account") {
                    bridge.reconnect(password: password)
                    password = ""
                }
                .disabled(password.isEmpty || bridge.memberEmail.isEmpty)
            }
        } header: {
            Text("Cloud account")
        }
    }
}

private struct AresDatabaseCheckRow: View {
    let check: AresDatabaseCheck

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(check.title)
                    .font(.subheadline.weight(.semibold))
                if case .failed(let message) = check.state {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(AresPalette.destructive)
                } else if !check.detail.isEmpty {
                    Text(check.detail)
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            }
            Spacer()
            if let ms = check.milliseconds {
                Text("\(ms) ms")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AresPalette.tertiaryLabel)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var icon: some View {
        switch check.state {
        case .waiting:
            Image(systemName: "circle").foregroundStyle(AresPalette.tertiaryLabel)
        case .running:
            ProgressView()
        case .passed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(AresPalette.success)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(AresPalette.destructive)
        }
    }
}

/// Shown in Debug screens so it's easy to confirm which version of the code is running.
nonisolated enum AresBuildInfo {
    static let label = "Build: Sprint 4, update 3 (25 Dec)"
}
