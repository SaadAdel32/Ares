import SwiftUI
import UIKit

private enum AresMainTab: Hashable {
    case home
    case meals
    case coach
    case community
    case achievements
}

/// Uses the native iOS tab bar instead of a custom imitation. iOS automatically
/// applies the platform's sizing, safe-area behavior, selection treatment and
/// accessibility conventions. More and Profile remain in the shared top toolbar.
struct MainTabView: View {
    @EnvironmentObject private var session: AppSession
    @State private var selectedTab: AresMainTab = .home
    @ObservedObject private var router = AresRouter.shared

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView()
                .environmentObject(session)
                .tag(AresMainTab.home)
                .tabItem {
                    Label("Home", systemImage: "house")
                }

            MealsView()
                .environmentObject(session)
                .tag(AresMainTab.meals)
                .tabItem {
                    Label("Meals", systemImage: "fork.knife")
                }

            AICoachView()
                .tag(AresMainTab.coach)
                .tabItem {
                    Label("AI Coach", systemImage: "figure.strengthtraining.traditional")
                }

            AresCommunityHubView()
                .tag(AresMainTab.community)
                .tabItem {
                    Label("Community", systemImage: "person.3")
                }

            AchievementsView()
                .tag(AresMainTab.achievements)
                .tabItem {
                    Label("Achievements", systemImage: "trophy")
                }
        }
        .tint(AresPalette.accent)
        .background(AresPalette.background.ignoresSafeArea())
        .onAppear {
            AresStaffSession.shared.start()
            AresCommunityNotifier.shared.start()
        }
        .onDisappear { AresCommunityNotifier.shared.stop() }
        // Sprint 4 (Tariq): open the screen a tapped notification or widget is about.
        .onChange(of: router.showingCommunityActivity, initial: true) { _, isShowing in
            if isShowing { selectedTab = .community }
        }
        .sheet(isPresented: $router.showingSteps) {
            NavigationStack {
                AresAppleHealthView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { router.showingSteps = false }
                        }
                    }
            }
            .environmentObject(session)
        }
    }
}
