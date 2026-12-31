import SwiftUI

/// Entry point for staff tools (More → Moderation Center).
struct AresModerationCenterView: View {
    @ObservedObject private var staff = AresStaffSession.shared

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: staff.role.systemImage)
                        .font(.title2)
                        .foregroundStyle(AresPalette.accent)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Signed in as")
                            .font(.caption)
                            .foregroundStyle(AresPalette.secondaryLabel)
                        Text(verbatim: staff.role.title)
                            .font(.headline)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                NavigationLink {
                    ModerationReportsView()
                } label: {
                    Label("Reports", systemImage: "flag")
                }
                NavigationLink {
                    SuspendedMembersView()
                } label: {
                    Label("Suspended members", systemImage: "person.crop.circle.badge.xmark")
                }
            } header: {
                Text("Community")
            }

            Section {
                NavigationLink {
                    AchievementReviewQueueView()
                } label: {
                    Label("Achievement proof review", systemImage: "checkmark.seal")
                }
            } header: {
                Text("Monthly achievements")
            } footer: {
                Text("Members see the result and your reason.")
            }

            if staff.isAdmin {
                Section {
                    NavigationLink {
                        StaffTeamView()
                    } label: {
                        Label("Admins & moderators", systemImage: "person.badge.key")
                    }
                    NavigationLink {
                        ManageGroupsView()
                    } label: {
                        Label("Fitness groups", systemImage: "person.3")
                    }
                    NavigationLink {
                        AresProCodesAdminView()
                    } label: {
                        Label("Promo & discount codes", systemImage: "ticket")
                    }
                } header: {
                    Text("Admin")
                }
            }
        }
        .navigationTitle("Moderation Center")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Reports

private struct ModerationReportsView: View {
    @State private var groups: [ModerationReportGroup] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var busyPostID: String?
    @State private var pendingDelete: ModerationReportGroup?
    @State private var suspendTarget: SuspendTarget?

    var body: some View {
        List {
            if isLoading && groups.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if groups.isEmpty {
                ContentUnavailableView("No open reports", systemImage: "checkmark.shield",
                                       description: Text("Reported posts, comments and members appear here."))
            }

            ForEach(groups) { group in
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("\(group.count) reports", systemImage: "flag.fill")
                                .font(.caption.bold())
                                .foregroundStyle(AresPalette.destructive)
                            Spacer()
                            Text(group.latestReportAt, style: .relative)
                                .font(.caption)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                        if group.commentID != nil {
                            Label("Comment", systemImage: "bubble.right").font(.caption)
                            Text(verbatim: group.name).font(.subheadline.bold())
                            Text(verbatim: group.commentText).lineLimit(8)
                            if !group.commentExists {
                                Text("This comment has already been deleted.")
                                    .font(.subheadline)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        } else if group.memberID != nil {
                            Label("Member", systemImage: "person").font(.caption)
                            Text(verbatim: group.name).font(.subheadline.bold())
                        } else if let post = group.post {
                            Text(post.username).font(.subheadline.bold())
                            Text(post.content)
                                .font(.body)
                                .lineLimit(8)
                            if post.imageURL != nil {
                                Label("Includes a photo", systemImage: "photo")
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        } else {
                            Text("This post has already been deleted.")
                                .font(.subheadline)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                    .padding(.vertical, 4)

                    if busyPostID == group.id {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        if group.post != nil {
                            Button("Remove post", systemImage: "trash", role: .destructive) {
                                pendingDelete = group
                            }
                        }
                        if group.commentID != nil && group.commentExists {
                            Button("Delete comment", systemImage: "trash", role: .destructive) {
                                run(group.id) { try await AresModeration.deleteReportedComment(group) }
                            }
                        }
                        Button("Dismiss reports", systemImage: "checkmark") {
                            run(group.id) { try await AresModeration.dismissReports(group) }
                        }
                        if let memberID = group.memberID {
                            Button("Suspend member", systemImage: "person.crop.circle.badge.xmark") {
                                suspendTarget = SuspendTarget(userID: memberID, name: group.name)
                            }
                        }
                        if let post = group.post {
                            Button("Suspend author", systemImage: "person.crop.circle.badge.xmark") {
                                suspendTarget = SuspendTarget(userID: post.userId, name: post.username)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Reports")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Remove this post?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { group in
            Button("Remove post", role: .destructive) {
                run(group.id) { try await AresModeration.deletePost(postID: group.postID) }
            }
            Button("Cancel", role: .cancel) { }
        } message: { _ in
            Text("It will be deleted for everyone. This can't be undone.")
        }
        .sheet(item: $suspendTarget) { target in
            SuspendMemberSheet(target: target) { Task { await load() } }
        }
        .alert("Moderation", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func load() async {
        isLoading = true
        do { groups = try await AresModeration.loadOpenReports() }
        catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    private func run(_ postID: String, _ action: @escaping () async throws -> Void) {
        busyPostID = postID
        Task {
            do {
                try await action()
                groups.removeAll { $0.id == postID }
            } catch {
                errorMessage = error.localizedDescription
            }
            busyPostID = nil
        }
    }
}

// MARK: - Suspensions

struct SuspendTarget: Identifiable {
    let userID: String
    let name: String
    var id: String { userID }
}

/// Asks for a reason, then suspends the member from posting and commenting.
struct SuspendMemberSheet: View {
    let target: SuspendTarget
    var onDone: () -> Void

    init(target: SuspendTarget, onDone: @escaping () -> Void = {}) {
        self.target = target
        self.onDone = onDone
    }

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(target.name).font(.headline)
                    Text("They can't post or comment until the suspension is lifted.")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                Section("Reason") {
                    TextField("For example: repeated spam", text: $reason, axis: .vertical)
                        .lineLimit(2...4)
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(AresPalette.destructive)
                }
            }
            .navigationTitle("Suspend member")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Suspend", role: .destructive) { save() }
                        .disabled(isSaving || reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        isSaving = true
        Task {
            do {
                if await AresModeration.role(of: target.userID).isStaff {
                    throw AresModerationError.invalidInput("Admins and moderators can't be suspended. Remove their role first.")
                }
                try await AresModeration.suspend(userID: target.userID, name: target.name, reason: reason)
                onDone()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}

private struct SuspendedMembersView: View {
    @State private var members: [SuspendedMember] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading && members.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if members.isEmpty {
                ContentUnavailableView("No suspended members", systemImage: "person.crop.circle.badge.checkmark")
            }
            ForEach(members) { member in
                VStack(alignment: .leading, spacing: 4) {
                    Text(member.name).font(.headline)
                    Text(member.reason)
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    Text(member.suspendedAt, style: .date)
                        .font(.caption)
                        .foregroundStyle(AresPalette.tertiaryLabel)
                }
                .swipeActions {
                    Button("Lift suspension") { lift(member) }
                        .tint(AresPalette.success)
                }
                .contextMenu {
                    Button("Lift suspension", systemImage: "person.crop.circle.badge.checkmark") { lift(member) }
                }
            }
        }
        .navigationTitle("Suspended members")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .alert("Moderation", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func load() async {
        isLoading = true
        do { members = try await AresModeration.loadSuspendedMembers() }
        catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    private func lift(_ member: SuspendedMember) {
        Task {
            do {
                try await AresModeration.unsuspend(userID: member.id)
                members.removeAll { $0.id == member.id }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Team (admin)

private struct StaffTeamView: View {
    @ObservedObject private var staff = AresStaffSession.shared
    @State private var team: [StaffMember] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showingAdd = false

    var body: some View {
        List {
            Section {
                if isLoading && team.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                }
                ForEach(team) { member in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(member.name).font(.headline)
                                if member.id == staff.userID {
                                    Text("(you)")
                                        .font(.caption)
                                        .foregroundStyle(AresPalette.secondaryLabel)
                                }
                            }
                            if !member.email.isEmpty {
                                Text(verbatim: member.email)
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                        Spacer()
                        AresRoleBadge(role: member.role)
                    }
                    .contextMenu {
                        if member.id != staff.userID {
                            roleButtons(for: member)
                        }
                    }
                    .swipeActions {
                        if member.id != staff.userID {
                            Button("Remove role", role: .destructive) {
                                change(.member, MemberLookupResult(id: member.id, name: member.name, email: member.email))
                            }
                        }
                    }
                }
            } footer: {
                Text("Touch and hold to change a role. Swipe to remove.")
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Moderator", systemImage: AresRole.moderator.systemImage).font(.subheadline.bold())
                    Text("Reviews reports and proofs, removes content, suspends members.")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    Label("Admin", systemImage: AresRole.admin.systemImage).font(.subheadline.bold())
                        .padding(.top, 4)
                    Text("Moderator tools, plus team and group management.")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                .padding(.vertical, 4)
            } header: {
                Text("Roles")
            }
        }
        .navigationTitle("Admins & moderators")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingAdd = true } label: { Image(systemName: "person.badge.plus") }
                    .accessibilityLabel("Add team member")
            }
        }
        .sheet(isPresented: $showingAdd) {
            AddStaffSheet { Task { await load() } }
        }
        .task { await load() }
        .refreshable { await load() }
        .alert("Team", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func roleButtons(for member: StaffMember) -> some View {
        let lookup = MemberLookupResult(id: member.id, name: member.name, email: member.email)
        if member.role != .admin {
            Button("Make admin", systemImage: AresRole.admin.systemImage) { change(.admin, lookup) }
        }
        if member.role != .moderator {
            Button("Make moderator", systemImage: AresRole.moderator.systemImage) { change(.moderator, lookup) }
        }
        Button("Remove role", systemImage: "person.badge.minus", role: .destructive) { change(.member, lookup) }
    }

    private func load() async {
        isLoading = true
        do { team = try await AresModeration.loadTeam() }
        catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    private func change(_ role: AresRole, _ member: MemberLookupResult) {
        Task {
            do {
                try await AresModeration.setRole(role, for: member)
                await load()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct AddStaffSheet: View {
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var found: MemberLookupResult?
    @State private var role: AresRole = .moderator
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email or user ID", text: $query.aresClean)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .onSubmit(search)
                    Button("Find member", systemImage: "magnifyingglass", action: search)
                        .disabled(isWorking || query.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text("They must have signed in to Ares at least once.")
                }

                if let found {
                    Section("Member") {
                        Text(found.name).font(.headline)
                        if !found.email.isEmpty { Text(verbatim: found.email).foregroundStyle(AresPalette.secondaryLabel) }
                        Picker("Role", selection: $role) {
                            Text(verbatim: AresRole.moderator.title).tag(AresRole.moderator)
                            Text(verbatim: AresRole.admin.title).tag(AresRole.admin)
                        }
                        .pickerStyle(.segmented)
                    }
                }

                if let errorMessage {
                    Text(errorMessage).foregroundStyle(AresPalette.destructive)
                }
            }
            .navigationTitle("Add team member")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save() }
                        .disabled(found == nil || isWorking)
                }
            }
        }
    }

    private func search() {
        isWorking = true
        errorMessage = nil
        found = nil
        Task {
            do { found = try await AresModeration.findMember(query) }
            catch { errorMessage = error.localizedDescription }
            isWorking = false
        }
    }

    private func save() {
        guard let found else { return }
        isWorking = true
        Task {
            do {
                try await AresModeration.setRole(role, for: found)
                onDone()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}

// MARK: - Groups (admin)

private struct ManageGroupsView: View {
    @State private var groups: [GroupModel] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var editing: GroupDraft?
    @State private var pendingDelete: GroupModel?

    var body: some View {
        List {
            if isLoading && groups.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if groups.isEmpty {
                ContentUnavailableView("No groups yet", systemImage: "person.3",
                                       description: Text("Create the first fitness group for members to join."))
            }
            ForEach(groups, id: \.id) { group in
                Button {
                    editing = GroupDraft(group: group)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(group.name).font(.headline).foregroundStyle(AresPalette.label)
                            if !group.isPublic {
                                Image(systemName: "eye.slash")
                                    .foregroundStyle(AresPalette.secondaryLabel)
                                    .accessibilityLabel("Hidden")
                            }
                        }
                        Text(group.description)
                            .font(.subheadline)
                            .foregroundStyle(AresPalette.secondaryLabel)
                            .lineLimit(2)
                        Text("\(group.memberCount) members")
                            .font(.caption)
                            .foregroundStyle(AresPalette.tertiaryLabel)
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { pendingDelete = group }
                }
            }
        }
        .navigationTitle("Fitness groups")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = GroupDraft() } label: { Image(systemName: "plus") }
                    .accessibilityLabel("New group")
            }
        }
        .sheet(item: $editing) { draft in
            GroupEditorSheet(draft: draft) { Task { await load() } }
        }
        .confirmationDialog("Delete this group?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { group in
            Button("Delete group", role: .destructive) { delete(group) }
            Button("Cancel", role: .cancel) { }
        } message: { _ in
            Text("Members are removed and its posts are hidden. This can't be undone.")
        }
        .task { await load() }
        .refreshable { await load() }
        .alert("Groups", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func load() async {
        isLoading = true
        do { groups = try await AresModeration.loadGroups() }
        catch { errorMessage = error.localizedDescription }
        isLoading = false
    }

    private func delete(_ group: GroupModel) {
        guard let id = group.id else { return }
        Task {
            do {
                try await AresModeration.deleteGroup(groupID: id)
                groups.removeAll { $0.id == id }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct GroupDraft: Identifiable {
    var groupID: String?
    var name = ""
    var description = ""
    var isPublic = true
    let id = UUID()

    init() {}
    init(group: GroupModel) {
        groupID = group.id
        name = group.name
        description = group.description
        isPublic = group.isPublic
    }
}

private struct GroupEditorSheet: View {
    @State var draft: GroupDraft
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Group name", text: $draft.name)
                    TextField("Description", text: $draft.description, axis: .vertical)
                        .lineLimit(3...6)
                }
                Section {
                    Toggle("Visible in Community", isOn: $draft.isPublic)
                } footer: {
                    Text("Hidden groups can't be joined.")
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(AresPalette.destructive)
                }
            }
            .navigationTitle(draft.groupID == nil ? "New group" : "Edit group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(isSaving || draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        isSaving = true
        Task {
            do {
                if let id = draft.groupID {
                    try await AresModeration.updateGroup(groupID: id, name: draft.name, description: draft.description, isPublic: draft.isPublic)
                } else {
                    try await AresModeration.createGroup(name: draft.name, description: draft.description, isPublic: draft.isPublic)
                }
                onDone()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
