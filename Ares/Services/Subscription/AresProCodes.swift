import Foundation
import SwiftUI
import FirebaseAuth
@preconcurrency import FirebaseFirestore

// Promo and discount codes for Ares Pro.
//
// Admins create codes in Moderation Center. A promo code gives Ares Pro for free
// for a number of days. A discount code shows the cheaper Ares Pro plans, because
// an app can't change the price of an App Store subscription itself.
//
// Firestore:
//   proCodes/{CODE}                      the code (admins create, pause, delete)
//   proCodes/{CODE}/redemptions/{uid}    one per member, so a code works once each
//   proAccess/{uid}/grants/{kind}        what the member received
// The rules check every step, so the app can't give itself access.

// MARK: - Models

struct AresProCode: Identifiable {
    enum Kind: String, CaseIterable {
        case free, discount
    }

    /// The code itself, in capitals.
    let id: String
    let kind: Kind
    /// Days of free access, or days the discount can be used after redeeming.
    let days: Int
    /// 25 or 50 for a discount, 0 for a promo code.
    let percent: Int
    let maxUses: Int
    let uses: Int
    let expiresAt: Date
    var isActive: Bool

    /// The discounts that have plans in App Store Connect and Ares.storekit.
    static let percents = [25, 50]

    /// "Lifetime" is stored as 100 years.
    static let lifetimeDays = 36_500
    var isLifetime: Bool { days == Self.lifetimeDays }
    static func isLifetime(until date: Date) -> Bool { date > Date().addingTimeInterval(50 * 365 * 86_400) }

    /// Codes that work without being created by an admin. The rules list them too
    /// (isBuiltInCode in firestore.rules). An admin can replace one by creating a
    /// code with the same name, for example to pause it.
    static let builtIn = [AresProCode(builtIn: "DEV8108", freeDays: lifetimeDays)]

    private init(builtIn id: String, freeDays: Int) {
        self.id = id
        kind = .free
        days = freeDays
        percent = 0
        maxUses = .max
        uses = 0
        expiresAt = .distantFuture
        isActive = true
    }

    static let discountDays = 30

    init?(_ document: DocumentSnapshot) {
        guard let data = document.data(),
              let kind = (data["kind"] as? String).flatMap({ Kind(rawValue: $0) }) else { return nil }
        id = document.documentID
        self.kind = kind
        days = (data["days"] as? NSNumber)?.intValue ?? 0
        percent = (data["percent"] as? NSNumber)?.intValue ?? 0
        maxUses = (data["maxUses"] as? NSNumber)?.intValue ?? 0
        uses = (data["uses"] as? NSNumber)?.intValue ?? 0
        expiresAt = (data["expiresAt"] as? Timestamp)?.dateValue() ?? .distantPast
        isActive = data["active"] as? Bool ?? false
    }

    var summary: String {
        switch kind {
        case .free where isLifetime: return AresL10n.tr("Lifetime")
        case .free: return String(format: AresL10n.tr("%@ days free"), days.formatted())
        case .discount: return String(format: AresL10n.tr("%@ off"), (Double(percent) / 100).formatted(.percent))
        }
    }

    var status: String {
        if !isActive { return AresL10n.tr("Paused") }
        if expiresAt <= Date() { return AresL10n.tr("Expired") }
        if uses >= maxUses { return AresL10n.tr("Used up") }
        return AresL10n.tr("Active")
    }
}

/// What a member received from a code.
struct AresProGrant {
    let kind: AresProCode.Kind
    let percent: Int
    let until: Date
    var isValid: Bool { until > Date() }
}

struct AresProCodeError: LocalizedError {
    let message: String
    var errorDescription: String? { AresL10n.tr(message) }
}

// MARK: - Service

enum AresProCodes {
    private static var db: Firestore { Firestore.firestore() }
    private static var codes: CollectionReference { db.collection("proCodes") }

    private static func grants(of uid: String) -> CollectionReference {
        db.collection("proAccess").document(uid).collection("grants")
    }

    /// Capital letters and numbers only, so "ares-25 " and "ARES25" are the same code.
    static func normalized(_ raw: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String(raw.uppercased().filter { allowed.contains($0) }.prefix(20))
    }

    // MARK: Members

    static func grants() async throws -> [AresProGrant] {
        guard let uid = Auth.auth().currentUser?.uid else { return [] }
        return try await grants(of: uid).getDocuments().documents.compactMap { document in
            let data = document.data()
            guard let kind = AresProCode.Kind(rawValue: document.documentID),
                  let start = (data["redeemedAt"] as? Timestamp)?.dateValue(),
                  let days = (data["days"] as? NSNumber)?.intValue else { return nil }
            return AresProGrant(kind: kind, percent: (data["percent"] as? NSNumber)?.intValue ?? 0,
                                until: start.addingTimeInterval(Double(days) * 86_400))
        }
    }

    /// Redeems a code for the signed-in member and returns it.
    static func redeem(_ raw: String) async throws -> AresProCode {
        guard let uid = Auth.auth().currentUser?.uid else {
            throw AresProCodeError(message: "Sign in to use a code.")
        }
        let id = normalized(raw)
        guard id.count >= 4 else { throw AresProCodeError(message: "That code isn't valid.") }

        let reference = codes.document(id)
        let created = AresProCode(try await reference.getDocument(source: .server))
        guard let code = created ?? AresProCode.builtIn.first(where: { $0.id == id }) else {
            throw AresProCodeError(message: "That code isn't valid.")
        }
        guard code.isActive, code.expiresAt > Date() else {
            throw AresProCodeError(message: "That code has expired.")
        }
        // Never swap longer free access for a shorter one.
        if code.kind == .free, let current = try await grants().first(where: { $0.kind == .free && $0.isValid }),
           current.until >= Date().addingTimeInterval(Double(code.days) * 86_400 - 3_600) {
            throw AresProCodeError(message: "You already have free access that lasts longer.")
        }

        let grant: [String: Any] = [
            "userId": uid,
            "code": id,
            "kind": code.kind.rawValue,
            "days": code.days,
            "percent": code.percent,
            "redeemedAt": FieldValue.serverTimestamp()
        ]
        let grantDocument = grants(of: uid).document(code.kind.rawValue)
        if created == nil {
            try await grantDocument.setData(grant)
            return code
        }

        let redemption = reference.collection("redemptions").document(uid)
        if try await redemption.getDocument(source: .server).exists {
            throw AresProCodeError(message: "You've already used that code.")
        }
        guard code.uses < code.maxUses else {
            throw AresProCodeError(message: "That code has been used up.")
        }

        // All three are saved together, or none of them.
        let batch = db.batch()
        batch.updateData(["uses": FieldValue.increment(Int64(1))], forDocument: reference)
        batch.setData(["userId": uid, "redeemedAt": FieldValue.serverTimestamp()], forDocument: redemption)
        batch.setData(grant, forDocument: grantDocument)
        try await batch.commit()
        return code
    }

    // MARK: Admins

    static func all() async throws -> [AresProCode] {
        try await codes.order(by: "createdAt", descending: true).limit(to: 200).getDocuments()
            .documents.compactMap { AresProCode($0) }
    }

    static func create(id: String, kind: AresProCode.Kind, days: Int, percent: Int, maxUses: Int, expiresAt: Date) async throws {
        guard let uid = Auth.auth().currentUser?.uid else {
            throw AresProCodeError(message: "Sign in to use a code.")
        }
        let reference = codes.document(id)
        if try await reference.getDocument(source: .server).exists {
            throw AresProCodeError(message: "That code already exists.")
        }
        try await reference.setData([
            "kind": kind.rawValue,
            "days": days,
            "percent": percent,
            "maxUses": maxUses,
            "uses": 0,
            "expiresAt": Timestamp(date: expiresAt),
            "active": true,
            "createdBy": uid,
            "createdAt": FieldValue.serverTimestamp()
        ])
    }

    static func setActive(_ active: Bool, code: AresProCode) async throws {
        try await codes.document(code.id).updateData(["active": active])
    }

    static func delete(_ code: AresProCode) async throws {
        try await codes.document(code.id).delete()
    }
}

// MARK: - Redeem a code (Ares Pro screen)

struct AresRedeemCodeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var redeemed: AresProCode?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Code", text: $text.aresClean)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(redeem)
                        .disabled(redeemed != nil)
                } footer: {
                    if let errorMessage {
                        Text(verbatim: errorMessage).foregroundStyle(AresPalette.destructive)
                    }
                }
                if let redeemed {
                    Section {
                        Label {
                            Text(verbatim: message(for: redeemed))
                        } icon: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(AresPalette.success)
                        }
                    }
                }
            }
            .navigationTitle("Redeem Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(redeemed == nil ? "Cancel" : "Done") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView()
                    } else if redeemed == nil {
                        Button("Redeem", action: redeem)
                            .disabled(AresProCodes.normalized(text).count < 4)
                    }
                }
            }
        }
        .tint(AresPalette.accent)
        .presentationDetents([.medium])
    }

    private func message(for code: AresProCode) -> String {
        switch code.kind {
        case .free where code.isLifetime:
            return AresL10n.tr("Ares Pro is yours for life.")
        case .free:
            return String(format: AresL10n.tr("Ares Pro is free for %@ days."), code.days.formatted())
        case .discount:
            return String(format: AresL10n.tr("Your %@ discount is ready. Choose a plan within %@ days."),
                          (Double(code.percent) / 100).formatted(.percent), code.days.formatted())
        }
    }

    private func redeem() {
        guard !isWorking, redeemed == nil else { return }
        isWorking = true
        errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                let code = try await AresProCodes.redeem(text)
                redeemed = code
                await AresSubscriptionStore.shared.refresh()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Manage codes (Moderation Center, admins only)

struct AresProCodesAdminView: View {
    @State private var codes: [AresProCode] = []
    @State private var isLoading = true
    @State private var showingNew = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if codes.isEmpty {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    ContentUnavailableView("No codes yet", systemImage: "ticket",
                                           description: Text("Tap + to create a promo or discount code."))
                }
            }
            ForEach(codes) { code in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(verbatim: code.id)
                            .font(.headline.monospaced())
                            .textSelection(.enabled)
                        Spacer()
                        Text(verbatim: code.summary)
                            .font(.subheadline.weight(.semibold))
                    }
                    Text(verbatim: String(format: AresL10n.tr("%@ · used %@ of %@ · until %@"), code.status,
                                          code.uses.formatted(), code.maxUses.formatted(),
                                          code.expiresAt.formatted(date: .abbreviated, time: .omitted)))
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                .padding(.vertical, 2)
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        run { try await AresProCodes.delete(code) }
                    }
                }
                .swipeActions(edge: .leading) {
                    Button(code.isActive ? "Pause" : "Resume", systemImage: code.isActive ? "pause" : "play") {
                        run { try await AresProCodes.setActive(!code.isActive, code: code) }
                    }
                    .tint(AresPalette.neutral)
                }
            }

            let builtIn = AresProCode.builtIn.filter { item in !codes.contains { $0.id == item.id } }
            if !builtIn.isEmpty && !isLoading {
                Section {
                    ForEach(builtIn) { code in
                        LabeledContent {
                            Text(verbatim: code.summary)
                        } label: {
                            Text(verbatim: code.id).font(.headline.monospaced())
                        }
                    }
                } header: {
                    Text("Built in")
                } footer: {
                    Text("Works without a limit. To limit or pause it, create a code with the same name.")
                }
            }
        }
        .navigationTitle("Promo Codes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New Code", systemImage: "plus") { showingNew = true }
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $showingNew) {
            AresNewProCodeView { Task { await load() } }
        }
        .alert("Promo Codes", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    private func load() async {
        isLoading = true
        do { codes = try await AresProCodes.all() } catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    private func run(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { errorMessage = error.localizedDescription }
            await load()
        }
    }
}

private struct AresNewProCodeView: View {
    let onCreate: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var kind = AresProCode.Kind.free
    @State private var days = 30
    @State private var percent = 25
    @State private var maxUses = 50
    @State private var expiresAt = Date().addingTimeInterval(30 * 86_400)
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var code: String { AresProCodes.normalized(text) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Code", text: $text.aresClean)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Button("Generate Code", systemImage: "dice") {
                        text = "ARES" + String((0..<6).compactMap { _ in "ABCDEFGHJKMNPQRSTUVWXYZ23456789".randomElement() })
                    }
                } footer: {
                    Text("4 to 20 letters and numbers.")
                }

                Section {
                    Picker("Type", selection: $kind) {
                        Text("Free access").tag(AresProCode.Kind.free)
                        Text("Discount").tag(AresProCode.Kind.discount)
                    }
                    .pickerStyle(.segmented)
                    switch kind {
                    case .free:
                        Picker("Length", selection: $days) {
                            ForEach([7, 14, 30, 90, 365], id: \.self) { value in
                                Text("\(value) days").tag(value)
                            }
                            Text("Lifetime").tag(AresProCode.lifetimeDays)
                        }
                    case .discount:
                        Picker("Discount", selection: $percent) {
                            ForEach(AresProCode.percents, id: \.self) { value in
                                Text(Double(value) / 100, format: .percent).tag(value)
                            }
                        }
                    }
                } footer: {
                    if kind == .discount {
                        Text("Members can buy the cheaper plan for 30 days after redeeming.")
                    }
                }

                Section {
                    Stepper(value: $maxUses, in: 1...1000) {
                        LabeledContent("Members who can use it", value: maxUses.formatted())
                    }
                    DatePicker("Expires", selection: $expiresAt, in: Date()..., displayedComponents: .date)
                }

                if let errorMessage {
                    Section { Text(verbatim: errorMessage).foregroundStyle(AresPalette.destructive) }
                }
            }
            .navigationTitle("New Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create)
                        .disabled(code.count < 4 || isSaving)
                }
            }
        }
        .tint(AresPalette.accent)
    }

    private func create() {
        isSaving = true
        errorMessage = nil
        // Valid through the end of the chosen day.
        let dayStart = Calendar.current.startOfDay(for: expiresAt)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? expiresAt
        Task {
            defer { isSaving = false }
            do {
                try await AresProCodes.create(
                    id: code,
                    kind: kind,
                    days: kind == .free ? days : AresProCode.discountDays,
                    percent: kind == .free ? 0 : percent,
                    maxUses: maxUses,
                    expiresAt: end
                )
                onCreate()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
