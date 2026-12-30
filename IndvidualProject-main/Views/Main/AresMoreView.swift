import SwiftUI

struct AresMoreView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.dismiss) private var dismiss
    @State private var showingProfile = false
    @ObservedObject private var staff = AresStaffSession.shared
    @ObservedObject private var health = AresHealthManager.shared

    private var healthState: AresHealthManager.ConnectionState { health.state }

    var body: some View {
        NavigationStack {
            List {
                Section("Account") {
                    AresProRow()

                    Button {
                        showingProfile = true
                    } label: {
                        Label("Profile & Settings", systemImage: "person.crop.circle")
                    }
                }

                Section("Fitness tools") {
                    NavigationLink {
                        PlannerView()
                    } label: {
                        Label("Meal Planner", systemImage: "calendar")
                    }

                    NavigationLink {
                        ActivityHistoryView()
                            .environmentObject(session)
                    } label: {
                        Label("Nutrition History", systemImage: "clock.arrow.circlepath")
                    }

                    NavigationLink {
                        WeightProgressView()
                            .environmentObject(session)
                    } label: {
                        Label("Weight Progress", systemImage: "scalemass")
                    }

                    NavigationLink {
                        AresStepsHistoryView()
                    } label: {
                        Label(AresTrackingL10n.tr("Steps History"), systemImage: "figure.walk")
                    }

                    NavigationLink {
                        CoachRecordsView()
                    } label: {
                        Label("Workout History & Records", systemImage: "chart.bar")
                    }

                    NavigationLink {
                        AresAppleHealthView()
                    } label: {
                        HStack {
                            Label("Apple Health", systemImage: "heart.fill")
                            Spacer()
                            if healthState == .connected {
                                Text("Connected")
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                    }
                }

                if staff.isStaff {
                    Section {
                        NavigationLink {
                            AresModerationCenterView()
                        } label: {
                            HStack {
                                Label("Moderation Center", systemImage: "shield.lefthalf.filled")
                                Spacer()
                                AresRoleBadge(role: staff.role)
                            }
                        }
                    } header: {
                        Text("Staff")
                    }
                }

                Section("Community") {
                    NavigationLink {
                        AresCommunityMoreView()
                    } label: {
                        Label("Community Profile & Groups", systemImage: "person.3")
                    }
                }

                #if DEBUG
                Section("Developer") {
                    NavigationLink {
                        AresDatabaseTestView()
                    } label: {
                        Label("Database Test", systemImage: "externaldrive.badge.checkmark")
                    }
                }
                #endif

                Section {
                    Button(role: .cancel) {
                        dismiss()
                    } label: {
                        Label("Close More", systemImage: "xmark")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AresPalette.background)
            .foregroundStyle(AresPalette.label)
            .tint(AresPalette.accent)
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showingProfile) {
            ProfileView()
                .environmentObject(session)
        }
    }
}
