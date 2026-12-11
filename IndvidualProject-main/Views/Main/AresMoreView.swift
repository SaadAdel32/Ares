import SwiftUI

struct AresMoreView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.dismiss) private var dismiss
    @State private var showingProfile = false
    @ObservedObject private var staff = AresStaffSession.shared

    var body: some View {
        NavigationStack {
            List {
                Section("Account") {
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
                        CoachRecordsView()
                    } label: {
                        Label("Workout History & Records", systemImage: "chart.bar")
                    }

                    NavigationLink {
                        CoachSettingsView()
                    } label: {
                        Label("AI Settings", systemImage: "sparkles")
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

                #if DEBUG
                Section {
                    NavigationLink {
                        AresDatabaseTestView()
                    } label: {
                        Label("Database Test", systemImage: "externaldrive.badge.checkmark")
                    }
                } header: {
                    Text("Developer")
                } footer: {
                    Text("Only in Debug builds. \(AresBuildInfo.label)")
                }
                #endif

                Section("Community") {
                    NavigationLink {
                        AresCommunityMoreView()
                    } label: {
                        Label("Community Profile & Groups", systemImage: "person.3")
                    }
                }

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
