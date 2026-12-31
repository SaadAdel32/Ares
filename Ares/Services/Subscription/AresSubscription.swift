import Foundation
import SwiftUI
import StoreKit
import Combine
import FirebaseAuth

// MARK: - Store

/// Ares Pro, the app's auto-renewing subscription (StoreKit 2).
///
/// Everyone can see every feature. The AI features only work for members with
/// an active Ares Pro subscription, because each AI request costs money on the
/// server. Products are defined in App Store Connect, and for testing in Xcode
/// in `Ares.storekit` (selected in the shared scheme).
@MainActor
final class AresSubscriptionStore: ObservableObject {
    static let shared = AresSubscriptionStore()

    static let monthlyID = "com.ares.pro.monthly"
    static let yearlyID = "com.ares.pro.yearly"
    static let productIDs = [monthlyID, yearlyID]

    /// False: the AI features are open to every member. Set it to true to ask
    /// for Ares Pro again (and REQUIRE_PRO in functions/index.js).
    static let requiresSubscription = true

    /// The cheaper plans a discount code unlocks.
    static func discountedIDs(percent: Int) -> [String] { productIDs.map { "\($0).off\(percent)" } }
    static let allProductIDs = productIDs + AresProCode.percents.flatMap { discountedIDs(percent: $0) }

    /// True while the member has an active Ares Pro subscription.
    /// Free access from a promo code, and the discount from a discount code.
    @Published private(set) var freeUntil: Date?
    @Published private(set) var discountPercent = 0
    private var grantsUserID: String?

    /// The plans on the Ares Pro screen.
    var offeredProductIDs: [String] {
        discountPercent > 0 ? Self.discountedIDs(percent: discountPercent) : Self.productIDs
    }

    /// Always true while no subscription is required.
    @Published private(set) var isPro = !AresSubscriptionStore.requiresSubscription
    @Published private(set) var activeProductID: String?
    @Published private(set) var renewalDate: Date?
    @Published private(set) var willRenew = true
    /// The active subscription's signed transaction (JWS), sent to the AI server.
    private(set) var signedTransaction: String?

    private var updatesTask: Task<Void, Never>?
    private var authHandle: AuthStateDidChangeListenerHandle?

    /// Accounts that get every Pro feature for free (lowercase emails).
    static let complimentaryEmails: Set<String> = ["sa9879824@gmail.com", "humoodalkaabi999@gmail.com", "humoodalkaabi4@gmail.com"]

    /// True when the signed-in account is on the free list.
    @Published private(set) var isComplimentary = false

    #if DEBUG
    private static let testUnlockKey = "ares.pro.testUnlock"
    /// Debug builds only: lets the team test Pro without a purchase.
    var testUnlock: Bool {
        get { UserDefaults.standard.bool(forKey: Self.testUnlockKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.testUnlockKey)
            Task { await refresh() }
        }
    }
    #endif

    private init() {
        // Purchases made on another device, renewals, refunds and Ask to Buy
        // approvals all arrive here while the app is running.
        updatesTask = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                if case .verified(let transaction) = update {
                    await transaction.finish()
                }
                await self?.refresh()
            }
        }
        // Re-check when someone signs in or out (for the free accounts above).
        authHandle = Auth.auth().addStateDidChangeListener { _, _ in
            Task { @MainActor in await AresSubscriptionStore.shared.refresh() }
        }
        Task { await refresh() }
    }

    /// Checks whether the signed-in account has Ares Pro: a subscription, a promo
    /// code or a free account. Turns the AI features on if it does, and off if it
    /// doesn't. Everything else in the app works either way.
    @discardableResult
    func checkProStatus() async -> Bool {
        await refresh()
        return isPro
    }

    /// Asked before every AI request. Checks again when the account isn't Pro, or
    /// when free access from a code has run out since the last check.
    func canUseAI() async -> Bool {
        if isPro, freeUntil.map({ $0 > Date() }) ?? true { return true }
        return await checkProStatus()
    }

    /// Reads the member's current entitlements from StoreKit.
    func refresh() async {
        var activeProduct: String?
        var latestExpiry: Date?
        var latestJWS: String?
        let now = Date()

        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard Self.allProductIDs.contains(transaction.productID) else { continue }
            guard transaction.revocationDate == nil else { continue }

            let expiry: Date = transaction.expirationDate ?? Date.distantFuture
            guard expiry > now else { continue }

            if let current = latestExpiry, current >= expiry { continue }
            latestExpiry = expiry
            activeProduct = transaction.productID
            latestJWS = result.jwsRepresentation
        }
        signedTransaction = latestJWS

        activeProductID = activeProduct
        renewalDate = latestExpiry == Date.distantFuture ? nil : latestExpiry
        willRenew = await autoRenews(productID: activeProduct)

        let email = Auth.auth().currentUser?.email?.lowercased() ?? ""
        isComplimentary = Self.complimentaryEmails.contains(email)

        var pro = !Self.requiresSubscription || activeProduct != nil || isComplimentary
        #if DEBUG
        pro = pro || testUnlock
        #endif
        // Another account signed in: its codes haven't been read yet.
        let userID = Auth.auth().currentUser?.uid
        if grantsUserID != userID {
            grantsUserID = userID
            freeUntil = nil
            discountPercent = 0
        }
        isPro = pro || (freeUntil ?? .distantPast) > Date()

        guard let grants = try? await AresProCodes.grants(), grantsUserID == Auth.auth().currentUser?.uid else { return }
        freeUntil = grants.first { $0.kind == .free && $0.isValid }?.until
        discountPercent = grants.first { $0.kind == .discount && $0.isValid }?.percent ?? 0
        isPro = pro || freeUntil != nil
    }

    /// Whether the active plan will renew (false after the member cancels).
    private func autoRenews(productID: String?) async -> Bool {
        guard let productID else { return true }
        guard let products = try? await Product.products(for: [productID]) else { return true }
        guard let product = products.first, let subscription = product.subscription else { return true }
        guard let statuses = try? await subscription.status else { return true }

        for status in statuses where status.state == .subscribed || status.state == .inGracePeriod {
            if case .verified(let info) = status.renewalInfo {
                return info.willAutoRenew
            }
        }
        return true
    }

    /// Restores purchases from the App Store account (Restore Purchases).
    func restore() async {
        try? await AppStore.sync()
        await refresh()
    }

    var planName: String {
        if let activeProductID {
            return activeProductID.hasPrefix(Self.yearlyID) ? "Yearly" : "Monthly"
        }
        if freeUntil != nil { return "Promo code" }
        return isComplimentary || !Self.requiresSubscription ? "Free access" : "Test access"
    }
}

// MARK: - What Pro includes

struct AresProFeature: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let detail: String

    static let all: [AresProFeature] = [
        AresProFeature(icon: "figure.strengthtraining.traditional", title: "AI workout plans",
                       detail: "Weekly plans built for your goal, level and equipment."),
        AresProFeature(icon: "arrow.triangle.2.circlepath", title: "AI exercise swaps",
                       detail: "Similar exercises when a machine is busy."),
        AresProFeature(icon: "camera.viewfinder", title: "AI food scan",
                       detail: "Calories and macros from a photo or a short description."),
        AresProFeature(icon: "chart.line.text.clipboard", title: "AI weekly review",
                       detail: "A written review of your training week."),
        AresProFeature(icon: "checkmark.seal", title: "AI proof check",
                       detail: "Your achievement screenshots checked in seconds."),
        AresProFeature(icon: "sparkles", title: "AI monthly recap",
                       detail: "Your month in Ares, told as a story.")
    ]
}

// MARK: - Ares Pro screen

/// Opened from Profile, from More, and whenever a locked feature is tapped.
struct AresProView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = AresSubscriptionStore.shared
    @State private var showingRedeem = false

    var body: some View {
        NavigationStack {
            Group {
                if store.isPro {
                    AresProStatusView()
                } else {
                    paywall
                }
            }
            .navigationTitle("Ares Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !store.isPro {
                        Button("Redeem Code") { showingRedeem = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(AresPalette.accent)
        .task { await store.refresh() }
        .sheet(isPresented: $showingRedeem) { AresRedeemCodeView() }
    }

    private var paywall: some View {
        SubscriptionStoreView(productIDs: store.offeredProductIDs) {
            AresProMarketing()
        }
        // Loads the cheaper plans when a discount code is redeemed.
        .id(store.discountPercent)
        .subscriptionStoreControlStyle(.picker)
        .subscriptionStoreButtonLabel(.multiline)
        .storeButton(.visible, for: .restorePurchases)
        .storeButton(.visible, for: .policies)
        .subscriptionStorePolicyDestination(
            url: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!,
            for: .termsOfService
        )
        .onInAppPurchaseCompletion { _, result in
            if case .success(.success(let verification)) = result,
               case .verified(let transaction) = verification {
                await transaction.finish()
            }
            await store.refresh()
        }
        .background(AresPalette.background)
    }
}

/// The top of the paywall: what Ares Pro unlocks.
private struct AresProMarketing: View {
    @ObservedObject private var store = AresSubscriptionStore.shared

    var body: some View {
        VStack(spacing: 18) {
            if store.discountPercent > 0 {
                Label {
                    Text(verbatim: String(format: AresL10n.tr("%@ off applied"), (Double(store.discountPercent) / 100).formatted(.percent)))
                } icon: {
                    Image(systemName: "ticket.fill")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AresPalette.success)
            }
            VStack(spacing: 8) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(AresPalette.accent)
                    .accessibilityHidden(true)
                Text("Ares Pro")
                    .font(.largeTitle.bold())
                Text("Unlock every AI feature in Ares.")
                    .font(.body)
                    .foregroundStyle(AresPalette.secondaryLabel)
                    .multilineTextAlignment(.center)
            }

            VStack(alignment: .leading, spacing: 14) {
                ForEach(AresProFeature.all) { feature in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: feature.icon)
                            .font(.title3)
                            .foregroundStyle(AresPalette.accent)
                            .frame(width: 30)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AresL10n.tr(feature.title))
                                .font(.subheadline.weight(.semibold))
                            Text(AresL10n.tr(feature.detail))
                                .font(.footnote)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
            .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            #if DEBUG
            // Debug builds from Xcode only, for testing without a purchase.
            Button("Unlock Pro for testing") {
                AresSubscriptionStore.shared.testUnlock = true
            }
            .font(.footnote)
            #endif
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .foregroundStyle(AresPalette.label)
    }
}

/// Shown instead of the paywall once the member is subscribed.
private struct AresProStatusView: View {
    @ObservedObject private var store = AresSubscriptionStore.shared
    @State private var showingManage = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "crown.fill")
                        .font(.title)
                        .foregroundStyle(AresPalette.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You're on Ares Pro")
                            .font(.headline)
                        Text(AresL10n.tr(store.planName))
                            .font(.subheadline)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                }
                .padding(.vertical, 4)

                if store.activeProductID == nil, let freeUntil = store.freeUntil {
                    LabeledContent("Ends") {
                        if AresProCode.isLifetime(until: freeUntil) {
                            Text("Never")
                        } else {
                            Text(freeUntil, format: .dateTime.day().month().year())
                        }
                    }
                }

                if let date = store.renewalDate {
                    LabeledContent(AresL10n.tr(store.willRenew ? "Renews" : "Ends")) {
                        Text(date, format: .dateTime.day().month().year())
                    }
                }
            }

            Section("Included") {
                ForEach(AresProFeature.all) { feature in
                    Label(AresL10n.tr(feature.title), systemImage: feature.icon)
                }
            }

            Section {
                if store.activeProductID != nil {
                    Button("Manage Subscription") { showingManage = true }
                }
                Button("Restore Purchases") {
                    Task { await store.restore() }
                }
            } footer: {
                Text("Cancel any time in Settings → Apple Account → Subscriptions.")
            }

            #if DEBUG
            AresProTestSection()
            #endif
        }
        .scrollContentBackground(.hidden)
        .background(AresPalette.background)
        .manageSubscriptionsSheet(isPresented: $showingManage)
    }
}

#if DEBUG
/// Debug builds only. Lets the team show Pro features without buying.
private struct AresProTestSection: View {
    @ObservedObject private var store = AresSubscriptionStore.shared
    @State private var unlocked = AresSubscriptionStore.shared.testUnlock

    var body: some View {
        Section {
            Toggle("Unlock Pro for testing", isOn: $unlocked)
                .onChange(of: unlocked) { _, value in store.testUnlock = value }
        } header: {
            Text("Testing")
        } footer: {
            Text("Only in debug builds from Xcode. Never in the App Store version.")
        }
    }
}
#endif

// MARK: - Row for Profile and More

/// "Ares Pro" row with the member's status. Opens the Ares Pro screen.
struct AresProRow: View {
    @ObservedObject private var store = AresSubscriptionStore.shared
    @State private var showingPro = false

    var body: some View {
        Button {
            showingPro = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "crown.fill")
                    .font(.title3)
                    .foregroundStyle(AresPalette.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ares Pro")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AresPalette.label)
                    Text(AresL10n.tr(store.isPro ? "Active" : "Unlock all AI features"))
                        .font(.footnote)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                Spacer()
                if store.isPro {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(AresPalette.success)
                } else {
                    Text("Subscribe")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AresPalette.accent, in: Capsule())
                        .foregroundStyle(AresPalette.onAccent)
                }
            }
            .padding(.vertical, 2)
        }
        .sheet(isPresented: $showingPro) { AresProView() }
    }
}

// MARK: - Locking a feature

/// Small "PRO" tag shown on locked controls.
struct AresProBadge: View {
    var body: some View {
        Label("PRO", systemImage: "lock.fill")
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(AresPalette.accent, in: Capsule())
            .foregroundStyle(AresPalette.onAccent)
            .accessibilityHidden(true)
    }
}

/// Keeps a control visible for everyone, but only working for Ares Pro members.
/// Tapping it without Pro opens the Ares Pro screen instead.
struct AresProLockModifier: ViewModifier {
    @ObservedObject private var store = AresSubscriptionStore.shared
    @State private var showingPro = false
    let feature: String

    func body(content: Content) -> some View {
        content
            .opacity(store.isPro ? 1 : 0.55)
            .overlay(alignment: .topTrailing) {
                if !store.isPro {
                    AresProBadge().padding(4)
                }
            }
            .overlay {
                if !store.isPro {
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { showingPro = true }
                        .accessibilityElement()
                        .accessibilityLabel(Text(verbatim: "\(AresL10n.tr(feature)), \(AresL10n.tr("Ares Pro feature"))"))
                        .accessibilityHint(Text("Opens Ares Pro"))
                        .accessibilityAddTraits(.isButton)
                }
            }
            .sheet(isPresented: $showingPro) { AresProView() }
    }
}

extension View {
    /// Shows the control to everyone, but only Ares Pro members can use it.
    func aresProLocked(_ feature: String) -> some View {
        modifier(AresProLockModifier(feature: feature))
    }
}
