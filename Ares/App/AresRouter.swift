import SwiftUI
import SwiftData
import Combine
import UIKit

/// Opens the right screen when a notification or widget is tapped.
@MainActor
final class AresRouter: ObservableObject {
    static let shared = AresRouter()

    enum Destination: Equatable {
        /// The Activity screen behind the bell.
        case activity
        case post(String)
        case groupInvites
        case communityActivity
        case steps
        case weight
        case coach
    }

    /// Set to open a screen. MainTabView opens it and clears this.
    @Published var destination: Destination?

    private init() {}

    /// The screen a notification is about. Nil only opens Ares.
    ///
    /// Reminders that repeat were scheduled before a tap could carry any details,
    /// so those are recognised by their identifier.
    static func destination(identifier: String, kind: String?, postID: String?) -> Destination? {
        if identifier.hasPrefix("ares.follow.") { return .activity }
        if identifier.hasPrefix(CoachReminderPlanner.identifierPrefix) { return .coach }
        if identifier == "ares.weighInReminder" { return .weight }
        if identifier == "ares.goalReminder" { return .steps }
        guard identifier.hasPrefix("community_") else { return nil }
        switch kind {
        case "follow": return .activity
        case "invite": return .groupInvites
        case "like", "comment", "reply", "mention":
            if let postID, !postID.isEmpty { return .post(postID) }
            return .communityActivity
        default: return .communityActivity
        }
    }
}

/// The screen for a destination, with a Done button.
private struct AresRoutedScreen: View {
    let destination: AresRouter.Destination
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch destination {
        case .activity:
            // Has its own title and Done button.
            AresActivityView()
        case .coach:
            AICoachView()
        case .post, .groupInvites, .communityActivity, .steps, .weight:
            NavigationStack {
                screen.toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var screen: some View {
        switch destination {
        case .steps: AresAppleHealthView()
        case .weight: WeightProgressView()
        default: AresCommunityLinkView(destination: destination)
        }
    }
}

/// Opens destinations over whatever is on screen, including another sheet.
struct AresRouterModifier: ViewModifier {
    /// Shows the AI Coach tab.
    let openCoach: () -> Void

    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var bridge: FirebaseAccountBridge
    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var router = AresRouter.shared

    func body(content: Content) -> some View {
        content.onChange(of: router.destination, initial: true) { _, destination in
            guard let destination else { return }
            router.destination = nil
            Task { await open(destination) }
        }
    }

    private func open(_ destination: AresRouter.Destination) async {
        // Ares may still be starting, so wait until there is a screen to open from.
        for _ in 0..<50 {
            if let top = Self.topController(), top.viewIfLoaded?.window != nil,
               !top.isBeingPresented, !(top is UIAlertController) {
                if destination == .coach, top.presentingViewController == nil {
                    openCoach()
                    return
                }
                let screen = AresRoutedScreen(destination: destination)
                    .environmentObject(session)
                    .environmentObject(bridge)
                    .modelContainer(modelContext.container)
                    .tint(AresPalette.accent)
                    .aresLanguageEnvironment()
                top.present(UIHostingController(rootView: screen), animated: true)
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func topController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
