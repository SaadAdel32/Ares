
import SwiftUI
import AVKit
import AVFoundation
import Combine

// MARK: - Models
struct CoachExercise: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var sets: Int
    var reps: String
    var restSeconds: Int

    enum CodingKeys: String, CodingKey { case name, sets, reps, restSeconds }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        sets = max(1, min(12, (try? c.decode(Int.self, forKey: .sets)) ?? 3))
        reps = (try? c.decode(String.self, forKey: .reps)) ?? "8-12"
        restSeconds = max(0, min(600, (try? c.decode(Int.self, forKey: .restSeconds)) ?? 60))
    }
    init(name: String, sets: Int, reps: String, restSeconds: Int) {
        self.name=name; self.sets=sets; self.reps=reps; self.restSeconds=restSeconds
    }
}
struct CoachDay: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var focus: String
    var exercises: [CoachExercise]
    enum CodingKeys: String, CodingKey { case name, focus, exercises }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        focus = (try? c.decode(String.self, forKey: .focus)) ?? "Workout"
        exercises = try c.decode([CoachExercise].self, forKey: .exercises)
    }
    init(name: String, focus: String, exercises: [CoachExercise]) {
        self.name=name; self.focus=focus; self.exercises=exercises
    }
}
struct CoachPlan: Codable, Identifiable {
    var id: UUID = UUID()
    var title: String
    var days: [CoachDay]
    var goal: String = "General fitness"
    var experience: String = "Beginner"
    var equipment: String = "Any"
    /// Sprint 4: true for plans the member built themselves (false for AI plans
    /// and for plans saved before Sprint 4).
    var isCustom: Bool = false
    enum CodingKeys: String, CodingKey { case id, title, days, goal, experience, equipment, isCustom }
    init(from decoder: Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        id=(try? c.decode(UUID.self,forKey:.id)) ?? UUID()
        title=(try? c.decode(String.self,forKey:.title)) ?? "AI Workout"
        days=try c.decode([CoachDay].self,forKey:.days)
        goal=(try? c.decode(String.self,forKey:.goal)) ?? "General fitness"
        experience=(try? c.decode(String.self,forKey:.experience)) ?? "Beginner"
        equipment=(try? c.decode(String.self,forKey:.equipment)) ?? "Any"
        isCustom=(try? c.decodeIfPresent(Bool.self,forKey:.isCustom)) ?? false
    }
    init(title: String, days: [CoachDay], goal: String = "General fitness",
         experience: String = "Beginner", equipment: String = "Any") {
        self.title=title;self.days=days;self.goal=goal
        self.experience=experience;self.equipment=equipment
    }
}
struct CoachSetLog: Codable, Identifiable {
    var id = UUID()
    var exerciseName: String
    var setNumber: Int
    var weight: Double
    var reps: Int
    /// Sprint 3: true when the reps were counted by the Camera Coach (nil for
    /// typed sets and for sessions saved before Sprint 3).
    var cameraVerified: Bool? = nil
    /// Set for timed exercises (plank, walk): `reps` then holds the time in
    /// this unit and `weight` is 0. Nil for rep sets and older sessions.
    var durationUnit: CoachTimeUnit? = nil
}
struct CoachSession: Codable, Identifiable {
    var id=UUID()
    var dayName: String
    var date=Date()
    var completedSets: Int
    var durationSeconds: Int
    var sets: [CoachSetLog] = []
    enum CodingKeys: String, CodingKey { case id, dayName, date, completedSets, durationSeconds, sets }
    init(dayName: String, completedSets: Int, durationSeconds: Int, sets: [CoachSetLog]) {
        self.dayName=dayName; self.completedSets=completedSets; self.durationSeconds=durationSeconds; self.sets=sets
    }
    init(from decoder: Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        id=(try? c.decode(UUID.self,forKey:.id)) ?? UUID()
        dayName=(try? c.decode(String.self,forKey:.dayName)) ?? "Workout"
        date=(try? c.decode(Date.self,forKey:.date)) ?? Date()
        completedSets=(try? c.decode(Int.self,forKey:.completedSets)) ?? 0
        durationSeconds=(try? c.decode(Int.self,forKey:.durationSeconds)) ?? 0
        sets=(try? c.decode([CoachSetLog].self,forKey:.sets)) ?? []
    }
}
enum AresAI {
    static func chatCompletion(
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int,
        temperature: Double,
        timeout: TimeInterval = 80
    ) async throws -> String {
        let messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt],
            ["role": "user", "content": userPrompt]
        ]
        let body: [String: Any] = [
            "messages": messages,
            "max_tokens": maxTokens,
            "temperature": temperature
        ]
        let data = try await send(body: body, timeout: timeout)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw CoachError.message(CoachText.t("The AI sent an empty answer. Try again."))
        }
        // Usually one string; some models send text parts.
        var content = message["content"] as? String ?? ""
        if content.isEmpty, let parts = message["content"] as? [[String: Any]] {
            content = parts.compactMap { $0["text"] as? String }.joined()
        }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CoachError.message(CoachText.t("The AI sent an empty answer. Try again."))
        }
        return content
    }
}

@MainActor final class CoachStore: ObservableObject {
    static let shared = CoachStore()
    @Published var plans: [CoachPlan] = []
    @Published var activeID: UUID?
    @Published var sessions: [CoachSession] = []
    private let defaults=UserDefaults.standard
    private init() {
        if let data=defaults.data(forKey:"coach.plans"),let value=try? JSONDecoder().decode([CoachPlan].self,from:data) { plans=value }
        if let data=defaults.data(forKey:"coach.sessions"),let value=try? JSONDecoder().decode([CoachSession].self,from:data) { sessions=value }
        if let id=defaults.string(forKey:"coach.active") { activeID=UUID(uuidString:id) }
        // Cloud sync follows the signed-in account (started after this init
        // finishes, because it reads CoachStore.shared).
        DispatchQueue.main.async { CoachCloudSync.shared.start() }
    }
    /// Copies data that came from Firestore onto the phone. Nil keeps the
    /// current plans or sessions.
    func replaceFromCloud(plans newPlans: [CoachPlan]?, activeID newActive: UUID?, sessions newSessions: [CoachSession]?) {
        if let newPlans { plans = newPlans }
        if let newSessions { sessions = newSessions }
        activeID = newActive
        persist()
    }
    var active: CoachPlan? { plans.first(where:{$0.id==activeID}) }
    func save(_ plan: CoachPlan) { plans.insert(plan,at:0);activeID=plan.id;persist() }
    func activate(_ plan: CoachPlan) {activeID=plan.id;persist()}
    /// Sprint 4: saves a plan the member built. It becomes the active plan when
    /// asked, or when there is no active plan yet.
    func saveCustom(_ plan: CoachPlan, activate: Bool) {
        plans.insert(plan,at:0)
        if activate || active == nil { activeID=plan.id }
        persist()
    }
    /// Sprint 4: replaces a saved plan after it was edited.
    func update(_ plan: CoachPlan) {
        guard let index=plans.firstIndex(where:{$0.id==plan.id}) else { saveCustom(plan,activate:false); return }
        plans[index]=plan
        persist()
    }
    func remove(_ plan: CoachPlan) {plans.removeAll{$0.id==plan.id};if activeID==plan.id {activeID=plans.first?.id};persist()}
    func complete(day: CoachDay, logs: [CoachSetLog], duration: Int) {
        sessions.insert(CoachSession(dayName:day.name,completedSets:logs.count,durationSeconds:duration,sets:logs),at:0)
        persist()
    }
    func bestWeight(for name: String) -> Double? {
        sessions.flatMap(\.sets).filter { $0.exerciseName.lowercased() == name.lowercased() }
            .map(\.weight).max()
    }
    /// Longest time logged for a timed exercise, with its unit.
    func bestDuration(for name: String) -> (value: Int, unit: CoachTimeUnit)? {
        let timed = sessions.flatMap(\.sets).filter {
            $0.exerciseName.lowercased() == name.lowercased() && $0.reps > 0 && $0.timeUnit != nil
        }
        guard let best = timed.max(by: { $0.reps < $1.reps }), let unit = best.timeUnit else { return nil }
        return (best.reps, unit)
    }
    func bestEstimatedOneRepMax(for name: String) -> Double? {
        sessions.flatMap(\.sets).filter { $0.exerciseName.lowercased() == name.lowercased() && $0.reps > 0 }
            .map { $0.weight * (1 + Double($0.reps) / 30) }.max()
    }
    private func persist() {
        defaults.set(try? JSONEncoder().encode(plans),forKey:"coach.plans")
        defaults.set(try? JSONEncoder().encode(sessions),forKey:"coach.sessions")
        defaults.set(activeID?.uuidString,forKey:"coach.active")
        CoachCloudSync.shared.coachStoreChanged()
    }
}
enum CoachError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text)=self {return text};return nil }
}
/// The language the AI should answer in, following the app's language setting.
enum CoachAILanguage {
    static var isArabic: Bool { AppLanguage.stored.resolvedCode == "ar" }

    /// Added to every AI Coach prompt.
    static var instruction: String {
        isArabic
        ? "Write every text value in Modern Standard Arabic, short and simple. Keep exercise names in English exactly as given. Use Western digits (0-9) and write weights as \"<number> kg\"."
        : "Write in plain, short English."
    }
}

enum CoachAPI {
    static func generate(goal: String, experience: String, equipment: String, days: Int, activeRecovery: Bool) async throws -> CoachPlan {
        let library = CoachExerciseLibrary.all.map(\.name).joined(separator: ", ")
        let prompt = """
        Create a realistic \(days)-day weekly workout plan. \(activeRecovery ? "Reserve the final day for active recovery (light walking, mobility, gentle stretching, easy cycling), not strength training." : "Include sensible training variety.") Goal: \(goal). Experience: \(experience). Equipment: \(equipment).
        Output ONLY one JSON object with title (string) and days (array of exactly \(days) items).
        Each day must have name, focus, exercises (4-6 items). Each exercise needs name, sets (integer), reps (string), restSeconds (integer).
        Exercise names must be in English. Prefer names from this list, spelled exactly: \(library).
        Title, day names and focus: short (max 4 words). \(CoachAILanguage.instruction)
        No markdown, no explanations. Keep exercises safe and achievable.
        """
        let content = try await AresAI.chatCompletion(
            systemPrompt: "You are a fitness coach. Reply in strict JSON only.",
            userPrompt: prompt,
            maxTokens: 3000,
            temperature: 0.5,
            timeout: 60
        )
        guard let start = content.firstIndex(of: "{"), let end = content.lastIndex(of: "}") else {
            throw CoachError.message("The AI answer couldn't be read. Try again.")
        }
        let json = String(content[start...end])
        guard let jsonData = json.data(using: .utf8),
              let plan = try? JSONDecoder().decode(CoachPlan.self, from: jsonData),
              !plan.days.isEmpty,
              plan.days.allSatisfy({ !$0.exercises.isEmpty }) else {
            throw CoachError.message("The AI answer couldn't be read. Try again.")
        }

        if activeRecovery, !plan.days.isEmpty {
            var updated = plan
            updated.days[updated.days.count - 1] = CoachDay(
                name: "Active Recovery",
                focus: "Light movement",
                exercises: [
                    CoachExercise(name: "Easy walk or cycle", sets: 1, reps: "20–30 min", restSeconds: 0),
                    CoachExercise(name: "Gentle mobility flow", sets: 1, reps: "10 min", restSeconds: 0),
                    CoachExercise(name: "Light stretching", sets: 1, reps: "5–10 min", restSeconds: 0)
                ]
            )
            return updated
        }
        return plan
    }

    /// AI swap ideas already fetched in this session, so asking again for the
    /// same exercise is instant.
    private static var alternativesCache: [String: [CoachAIAlternative]] = [:]

    static func alternatives(for exercise: String, equipment: String, experience: String, goal: String, refresh: Bool = false) async throws -> [CoachAIAlternative] {
        let cacheKey = [exercise.lowercased(), equipment, experience, goal, CoachAILanguage.isArabic ? "ar" : "en"].joined(separator: "|")
        if !refresh, let cached = alternativesCache[cacheKey] { return cached }
        let fresh = try await fetchAlternatives(for: exercise, equipment: equipment, experience: experience, goal: goal)
        if !fresh.isEmpty { alternativesCache[cacheKey] = fresh }
        return fresh
    }

    private static func fetchAlternatives(for exercise: String, equipment: String, experience: String, goal: String) async throws -> [CoachAIAlternative] {
        let reference = CoachExerciseLibrary.match(exercise)
        let muscle = reference?.muscle ?? "the same primary muscles"
        let movement = reference?.movement ?? "a comparable movement pattern"
        let prompt = """
        You are selecting biomechanically close exercise substitutions, not merely exercises for the same muscle.
        Original exercise: "\(exercise)". Experience: \(experience). Goal: \(goal).
        Original primary muscle: \(muscle). Original movement pattern: \(movement).
        Available equipment: \(equipment). If "Any", assume no restriction; otherwise obey it strictly.
        Return up to 5 realistic, distinct substitutes. PRIORITIZE, in this order:
        1. Same primary joint actions, movement direction/plane, and horizontal/vertical push/pull or squat/hinge pattern.
        2. Similar primary muscle emphasis, ROM and line of resistance; explain meaningful differences.
        3. Appropriate stability demands, loading, and progression for the stated experience and goal.
        4. Equipment actually available. Do not suggest the original exercise.
        Do NOT substitute a fly for a press, an overhead press for a chest press, or a squat for a hip hinge merely because muscles overlap.
        If an equivalent is unavailable, return fewer alternatives; never invent exercises or falsely claim equivalence.
        Output ONLY JSON: {"alternatives":[{"name":"...","muscle":"...","equipment":"...","reason":"..."}]}.
        "name" in English. "muscle" and "equipment" each one word from: Chest, Shoulders, Quads, Glutes, Hamstrings, Back, Biceps, Triceps, Core / Bodyweight, Dumbbells, Gym, Resistance bands.
        Each reason: one short sentence (max 12 words) saying why it is similar. \(CoachAILanguage.instruction)
        """
        let content = try await AresAI.chatCompletion(
            systemPrompt: "You are an exercise programming coach. Return valid JSON only.",
            userPrompt: prompt,
            maxTokens: 900,
            temperature: 0.4,
            timeout: 45
        )
        guard let start = content.firstIndex(of: "{"),
              let end = content.lastIndex(of: "}"),
              let jsonData = String(content[start...end]).data(using: .utf8),
              let result = try? JSONDecoder().decode(CoachAlternativesResponse.self, from: jsonData) else {
            throw CoachError.message("The AI answer couldn't be read. Try again.")
        }

        let seen = Set([exercise.lowercased()])
        var unique = Set<String>()
        return result.alternatives.filter {
            let name = $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !seen.contains(name.lowercased()), !unique.contains(name.lowercased()) else { return false }
            unique.insert(name.lowercased())
            return true
        }
    }
}
struct CoachAIAlternative: Codable, Identifiable {
    var name: String
    var muscle: String
    var equipment: String
    var reason: String
    var id: String {name}
}
struct CoachAlternativesResponse: Codable {
    var alternatives: [CoachAIAlternative]
}

// MARK: - Coach

/// Where a tap on the AI Coach home goes. One tap, one screen, so Back always
/// returns straight here.
enum CoachRoute: Hashable {
    case workout(plan: UUID, day: Int)
    case plan(UUID)
    case camera, targets, review, charts, reminders, records
}

struct AICoachView: View {
    @StateObject private var store=CoachStore.shared
    @ObservedObject private var insights=CoachInsightsStore.shared
    @ObservedObject private var reminders=CoachReminderScheduler.shared
    @State private var route: CoachRoute?
    @State private var showingPlanBuilder=false
    @State private var showingGenerator=false

    private var nextDayIndex: Int? {
        guard let plan=store.active else { return nil }
        return CoachPlanRules.nextDayIndex(dayNames: plan.days.map(\.name),
                                           recentSessionDayNames: store.sessions.map(\.dayName))
    }

    var body: some View {
        NavigationStack {
            List {
                Section { todayCard }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                Section {
                    toolsGrid
                } header: {
                    Text("Tools")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                plansSection
                historySection
            }
            .navigationTitle("AI Coach")
            // Retries the cloud sync if Firestore refused it earlier (for
            // example before the email was verified).
            .onAppear { CoachCloudSync.shared.start() }
            .scrollContentBackground(.hidden)
            .background(AresPalette.background.ignoresSafeArea())
            .foregroundStyle(AresPalette.label)
            .tint(AresPalette.accent)
            .aresGlobalNavigationControls()
            .navigationDestination(item: $route) { destination($0) }
            .sheet(isPresented:$showingPlanBuilder) { CustomPlanBuilderView() }
            .sheet(isPresented:$showingGenerator) { CoachGeneratePlanView() }
            .task { await reminders.refresh() }
        }
        .tint(AresPalette.accent)
    }

    // MARK: Today

    @ViewBuilder
    private var todayCard: some View {
        if let plan=store.active, let index=nextDayIndex, plan.days.indices.contains(index) {
            let day=plan.days[index]
            VStack(alignment: .leading, spacing: 12) {
                Text("NEXT WORKOUT")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AresPalette.secondaryLabel)
                Text(CoachText.t(day.name))
                    .font(.title2.bold())
                Text(CoachText.t("%@ · %@ exercises", CoachText.t(day.focus), CoachText.number(day.exercises.count)))
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.secondaryLabel)
                HStack(spacing: 10) {
                    Button { route = .workout(plan: plan.id, day: index) } label: {
                        Label("Start", systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AresPalette.accent)
                    .foregroundStyle(AresPalette.onAccent)
                    Button { route = .plan(plan.id) } label: {
                        Label("Plan", systemImage: "list.bullet")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("GET STARTED")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AresPalette.secondaryLabel)
                Text("Make your weekly plan")
                    .font(.title2.bold())
                HStack(spacing: 10) {
                    Button { showingGenerator = true } label: {
                        Label("With AI", systemImage: "sparkles")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AresPalette.accent)
                    .foregroundStyle(AresPalette.onAccent)
                    Button { showingPlanBuilder = true } label: {
                        Label("My own", systemImage: "square.and.pencil")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    // MARK: Tools

    private var toolsGrid: some View {
        let waiting = insights.pending.filter(\.isActionable).count
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            CoachToolTile(title: "Camera", symbol: "camera.viewfinder", detail: CoachText.t("Count reps")) { route = .camera }
            CoachToolTile(title: "Targets", symbol: "chart.line.uptrend.xyaxis",
                          detail: waiting > 0 ? CoachText.t("%@ to approve", CoachText.number(waiting)) : CoachText.t("Next weights"),
                          badge: waiting) { route = .targets }
            CoachToolTile(title: "Progress", symbol: "chart.xyaxis.line", detail: CoachText.t("Charts")) { route = .charts }
            CoachToolTile(title: "Weekly review", symbol: "doc.text.magnifyingglass", detail: CoachText.t("AI summary")) { route = .review }
            CoachToolTile(title: "Reminders", symbol: "bell.badge", detail: reminders.summary) { route = .reminders }
            CoachToolTile(title: "Records", symbol: "trophy", detail: CoachText.t("Bests & history")) { route = .records }
        }
    }

    // MARK: Plans

    private var plansSection: some View {
        Section {
            ForEach(store.plans) { plan in
                Button { route = .plan(plan.id) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: plan.id == store.activeID ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(plan.id == store.activeID ? AresPalette.accent : AresPalette.secondaryLabel)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(CoachText.t(plan.title)).font(.headline).foregroundStyle(AresPalette.label)
                            Text(plan.isCustom
                                 ? CoachText.t("Custom · %@ days", CoachText.number(plan.days.count))
                                 : CoachText.t("AI · %@ days", CoachText.number(plan.days.count)))
                                .font(.caption)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                        Spacer()
                        Image(systemName: "chevron.forward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AresPalette.tertiaryLabel)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Delete", role: .destructive) { store.remove(plan) }
                    if plan.id != store.activeID {
                        Button("Use") { store.activate(plan) }.tint(AresPalette.accent)
                    }
                }
            }
            Button { showingGenerator = true } label: {
                Label("New plan with AI", systemImage: "sparkles")
            }
            Button { showingPlanBuilder = true } label: {
                Label("Build my own plan", systemImage: "square.and.pencil")
            }
        } header: {
            Text("My plans")
        } footer: {
            if store.plans.count > 1 {
                Text("Swipe a plan to use or delete it.")
            }
        }
    }

    // MARK: History

    @ViewBuilder
    private var historySection: some View {
        if !store.sessions.isEmpty {
            Section("Recent workouts") {
                ForEach(store.sessions.prefix(3)) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(CoachText.t(item.dayName)).font(.subheadline.weight(.semibold))
                            Text(CoachText.date(item.date))
                                .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                        }
                        Spacer()
                        Text(CoachText.t("%@ sets", CoachText.number(item.completedSets)))
                            .font(.subheadline).monospacedDigit()
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                }
            }
        }
    }

    // MARK: Destinations

    @ViewBuilder
    private func destination(_ route: CoachRoute) -> some View {
        switch route {
        case .workout(let planID, let index):
            if let plan = store.plans.first(where: { $0.id == planID }), plan.days.indices.contains(index) {
                CoachWorkoutView(day: plan.days[index])
            } else {
                ContentUnavailableView("Plan not found", systemImage: "questionmark.folder")
            }
        case .plan(let planID):
            if let plan = store.plans.first(where: { $0.id == planID }) {
                CoachPlanView(plan: plan)
            } else {
                ContentUnavailableView("Plan not found", systemImage: "questionmark.folder")
            }
        case .camera: CameraCoachView()
        case .targets: ProgressiveOverloadView()
        case .review: WeeklyPerformanceReviewView()
        case .charts: CoachProgressChartsView()
        case .reminders: WorkoutRemindersView()
        case .records: CoachRecordsView()
        }
    }
}

/// A square shortcut on the AI Coach home.
struct CoachToolTile: View {
    let title: LocalizedStringKey
    let symbol: String
    var detail: String = ""
    var badge: Int = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol)
                        .font(.title3)
                        .foregroundStyle(AresPalette.accent)
                    Spacer()
                    if badge > 0 {
                        Text(CoachText.number(badge))
                            .font(.caption.bold()).monospacedDigit()
                            .foregroundStyle(AresPalette.onAccent)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(AresPalette.accent, in: Capsule())
                    }
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AresPalette.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Make a plan with AI: choose, generate, check, save.
struct CoachGeneratePlanView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = CoachStore.shared
    @AppStorage("coach.preference.goal") private var goal = "Build muscle"
    @AppStorage("coach.preference.experience") private var experience = "Beginner"
    @AppStorage("coach.preference.equipment") private var equipment = "Bodyweight"
    @State private var days = 3
    @State private var activeRecovery = true
    @State private var generating = false
    @State private var errorMessage = ""
    @State private var draft: CoachPlan?
    private let goals = ["Build muscle", "Lose fat", "Strength", "General fitness"]

    var body: some View {
        NavigationStack {
            Form {
                if let draft {
                    Section {
                        Text(CoachText.t(draft.title)).font(.title3.bold())
                        ForEach(Array(draft.days.enumerated()), id: \.offset) { _, day in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(CoachText.t(day.name)).font(.headline)
                                Text(day.exercises.map { CoachText.t($0.name) }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                    } header: {
                        Text("Your plan")
                    }
                    Section {
                        Button {
                            store.save(draft)
                            dismiss()
                        } label: {
                            Label("Save and use", systemImage: "checkmark")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AresPalette.accent)
                        .foregroundStyle(AresPalette.onAccent)
                        NavigationLink {
                            CoachDraftEditor(plan: Binding(
                                get: { self.draft ?? draft },
                                set: { self.draft = $0 }
                            ))
                        } label: {
                            Label("Change exercises", systemImage: "arrow.left.arrow.right")
                        }
                        Button(role: .destructive) { self.draft = nil } label: {
                            Label("Start over", systemImage: "arrow.counterclockwise")
                        }
                    }
                } else {
                    Section {
                        Picker("Goal", selection: $goal) { ForEach(goals, id: \.self) { Text(CoachText.t($0)) } }
                        Picker("Level", selection: $experience) {
                            ForEach(["Beginner", "Intermediate", "Advanced"], id: \.self) { Text(CoachText.t($0)) }
                        }
                        Picker("Equipment", selection: $equipment) {
                            ForEach(["Bodyweight", "Dumbbells", "Gym", "Resistance bands"], id: \.self) { Text(CoachText.t($0)) }
                        }
                        Stepper(value: $days, in: 2...7) {
                            LabeledContent("Days a week", value: CoachText.number(days))
                        }
                        Toggle("Add a recovery day", isOn: $activeRecovery)
                    }
                    Section {
                        Button {
                            Task { await generate() }
                        } label: {
                            HStack {
                                Spacer()
                                if generating { ProgressView().tint(AresPalette.onAccent) }
                                Label(CoachText.t(generating ? "Creating…" : "Create plan"), systemImage: "sparkles")
                                    .font(.headline)
                                Spacer()
                            }
                            .frame(minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AresPalette.accent)
                        .foregroundStyle(AresPalette.onAccent)
                        .disabled(generating)
                        .aresProLocked("AI workout plans")
                        if !errorMessage.isEmpty {
                            Label(CoachText.t(errorMessage), systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(AresPalette.destructive)
                        }
                    }
                }
            }
            .navigationTitle("New plan with AI")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(AresPalette.background.ignoresSafeArea())
            .foregroundStyle(AresPalette.label)
            .tint(AresPalette.accent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func generate() async {
        generating = true
        errorMessage = ""
        defer { generating = false }
        do {
            var generated = try await CoachAPI.generate(goal: goal, experience: experience, equipment: equipment,
                                                        days: days, activeRecovery: activeRecovery)
            generated.goal = goal
            generated.experience = experience
            generated.equipment = equipment
            draft = generated
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
/// Opens from an exercise row: the guide or the camera, chosen by the member.
enum CoachExerciseRoute: Hashable {
    case guide(String)
    case camera(String)
}

struct CoachPlanView: View {
    private let original: CoachPlan
    @ObservedObject private var store=CoachStore.shared
    @State private var editing=false
    @State private var sharing: CommunityWorkout?
    @State private var exerciseRoute: CoachExerciseRoute?
    init(plan: CoachPlan) { self.original=plan }
    /// Always the saved version, so edits show straight away.
    private var plan: CoachPlan { store.plans.first(where:{$0.id==original.id}) ?? original }
    private var isSaved: Bool { store.plans.contains(where:{$0.id==original.id}) }
    var body: some View {
        List {
            if isSaved && plan.id != store.activeID {
                Section {
                    Button { store.activate(plan) } label: {
                        Label("Use this plan", systemImage: "checkmark.circle")
                    }
                }
            }
            ForEach(Array(plan.days.enumerated()), id: \.offset) { _, day in
                Section {
                    NavigationLink { CoachWorkoutView(day: day) } label: {
                        Label(CoachText.t("Start %@", CoachText.t(day.name)), systemImage: "play.fill")
                            .font(.headline)
                            .foregroundStyle(AresPalette.accent)
                    }
                    ForEach(day.exercises) { exercise in
                        CoachExerciseRow(exercise: exercise, route: $exerciseRoute)
                    }
                } header: {
                    Text(CoachText.t("%@ · %@", CoachText.t(day.name), CoachText.t(day.focus)))
                }
            }
        }
        .navigationTitle(CoachText.t(plan.title))
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .toolbar {
            if isSaved {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Edit") { editing=true }
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { sharing=CommunityWorkout(plan:plan) } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share to Community")
                }
            }
        }
        .navigationDestination(item: $exerciseRoute) { route in
            switch route {
            case .guide(let name): CoachExerciseGuideView(exerciseName: name)
            case .camera(let name): CameraCoachView(exerciseName: name)
            }
        }
        .sheet(isPresented:$editing) { CustomPlanBuilderView(editing:plan) }
        .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing=nil } })) {
            AresShareToCommunityView(draft: "", workout: sharing)
        }
    }
}

/// One exercise: name, prescription and two clear choices, Guide or Camera.
struct CoachExerciseRow: View {
    let exercise: CoachExercise
    @Binding var route: CoachExerciseRoute?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(CoachText.t(exercise.name))
                    .font(.headline)
                Spacer()
                Text(CoachText.t("%@ × %@", CoachText.number(exercise.sets), CoachText.t(exercise.reps)))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            HStack(spacing: 8) {
                CoachChoiceButton(title: "Guide", symbol: "play.rectangle.fill") { route = .guide(exercise.name) }
                if CameraCoachExercise.match(exercise.name) != nil {
                    CoachChoiceButton(title: "Camera", symbol: "camera.viewfinder") { route = .camera(exercise.name) }
                }
                Spacer()
                if exercise.restSeconds > 0 {
                    Label(CoachText.t("%@s rest", CoachText.number(exercise.restSeconds)), systemImage: "timer")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// A small capsule button that only reacts to its own tap inside a list row.
struct CoachChoiceButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(AresPalette.cardInset, in: Capsule())
                .foregroundStyle(AresPalette.label)
        }
        .buttonStyle(.borderless)
    }
}

struct CoachWorkoutView: View {
    let day: CoachDay
    @StateObject private var store=CoachStore.shared
    @ObservedObject private var insights=CoachInsightsStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var checked: Set<String> = []
    @State private var enteredWeights: [String: String] = [:]
    @State private var enteredReps: [String: String] = [:]
    /// Sprint 3: sets whose reps came from the Camera Coach.
    @State private var cameraSets: Set<String> = []
    @State private var rest=0
    @State private var paused=false
    @State private var started=Date()
    @State private var confirm=false
    @State private var exerciseRoute: WorkoutExerciseRoute?
    /// The timed set whose stopwatch is running, when it started, and the
    /// current time (moved on every second while it runs).
    @State private var stopwatchID: String?
    @State private var stopwatchStart = Date()
    @State private var now = Date()
    /// Guide or camera for the exercise at this index.
    enum WorkoutExerciseRoute: Hashable { case guide(Int), camera(Int) }
    private let ticker=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    private var total: Int {day.exercises.reduce(0){$0+$1.sets}}
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(CoachText.t("%@ of %@ sets", CoachText.number(checked.count), CoachText.number(total)))
                            .font(.headline).monospacedDigit()
                        Spacer()
                        if checked.count == total && total > 0 {
                            Label("Done", systemImage: "checkmark.seal.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AresPalette.success)
                        }
                    }
                    ProgressView(value:Double(checked.count),total:Double(max(1,total)))
                }
            }
            if rest>0 {
                Section {
                    HStack {
                        Label(CoachText.t("Rest %@", "\(rest / 60):\(String(format:"%02d",rest % 60))"), systemImage: "timer")
                            .font(.title2.bold().monospacedDigit())
                        Spacer()
                        Button {paused.toggle()} label: {
                            Image(systemName: paused ? "play.fill" : "pause.fill")
                                .frame(width: 22, height: 22)
                        }
                        .accessibilityLabel(CoachText.t(paused ? "Resume" : "Pause"))
                        Button("+15s") {rest+=15}
                        Button("Skip") {rest=0}
                    }
                    .buttonStyle(.bordered)
                }
            }
            ForEach(Array(day.exercises.enumerated()),id:\.offset) { index,exercise in
                let timeUnit = CoachExerciseKind.timeUnit(name: exercise.name, target: exercise.reps)
                Section {
                    HStack(spacing: 8) {
                        CoachChoiceButton(title: "Guide", symbol: "play.rectangle.fill") { exerciseRoute = .guide(index) }
                        if CameraCoachExercise.match(exercise.name) != nil {
                            CoachChoiceButton(title: "Count with camera", symbol: "camera.viewfinder") { exerciseRoute = .camera(index) }
                        }
                    }
                    if timeUnit != nil {
                        if let best = store.bestDuration(for: exercise.name) {
                            Label(CoachText.t("Best: %@", CoachExerciseKind.text(best.value, best.unit)), systemImage: "trophy")
                                .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                        }
                    } else if let target=insights.approvedTarget(for:exercise.name) {
                        Label(CoachText.t("Target: %@", target.targetText), systemImage: "target")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(AresPalette.accent)
                    } else if let best=store.bestWeight(for:exercise.name), best > 0 {
                        Label(CoachText.t("Best: %@", CoachText.kg(best)), systemImage: "trophy")
                            .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                    }
                    ForEach(0..<exercise.sets,id:\.self) { set in
                        let identifier="\(index)-\(set)"
                        HStack(spacing: 8) {
                            Button {
                                if checked.contains(identifier) {checked.remove(identifier);cameraSets.remove(identifier)}
                                else {checked.insert(identifier);rest=exercise.restSeconds;paused=false}
                            } label: {
                                Image(systemName: checked.contains(identifier) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(checked.contains(identifier) ? AresPalette.accent : AresPalette.label)
                            }.buttonStyle(.plain)
                            Text(CoachText.t("Set %@", CoachText.number(set+1))).font(.subheadline)
                            if cameraSets.contains(identifier) {
                                Image(systemName: "camera.viewfinder")
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.accent)
                                    .accessibilityLabel("Reps counted by the camera")
                            }
                            Spacer(minLength: 4)
                            if let timeUnit {
                                timedSetFields(identifier: identifier, unit: timeUnit, restSeconds: exercise.restSeconds)
                            } else {
                            TextField("kg", text: Binding(
                                get: {enteredWeights[identifier] ?? ""},
                                set: {enteredWeights[identifier]=$0}
                            ))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .frame(width: 55)
                            Text(CoachText.t("kg")).font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                            TextField("reps", text: Binding(
                                get: {enteredReps[identifier] ?? ""},
                                set: {
                                    // A typed change means the camera count no longer applies.
                                    if enteredReps[identifier] != $0 { cameraSets.remove(identifier) }
                                    enteredReps[identifier]=$0
                                }
                            ))
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            .frame(width: 48)
                            }
                        }
                    }
                } header: {
                    // Timed targets already carry their unit ("30-45 sec").
                    Text(timeUnit == nil
                         ? CoachText.t("%@ · %@ reps", CoachText.t(exercise.name), CoachText.t(exercise.reps))
                         : CoachText.t("%@ · %@", CoachText.t(exercise.name), CoachText.t(exercise.reps)))
                }
            }
            Section {
                Button { confirm = true } label: {
                    Label("Finish workout", systemImage: "flag.checkered")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(AresPalette.accent)
                .foregroundStyle(AresPalette.onAccent)
                .disabled(checked.isEmpty)
            }
        }
        .navigationTitle(CoachText.t(day.name))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $exerciseRoute) { route in
            switch route {
            case .guide(let index):
                CoachExerciseGuideView(exerciseName: day.exercises.indices.contains(index) ? day.exercises[index].name : "")
            case .camera(let index):
                if day.exercises.indices.contains(index) {
                    CameraCoachView(exerciseName: day.exercises[index].name,
                                    logContext: cameraLogContext(index: index, exercise: day.exercises[index]))
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .listRowBackground(AresPalette.card)
        .onReceive(ticker) { date in
            if rest>0 && !paused {rest-=1}
            if stopwatchID != nil { now = date }
        }
        .onAppear(perform: prefillApprovedTargets)
        .confirmationDialog("Save this workout?",isPresented:$confirm,titleVisibility:.visible) {
            Button("Save") {
                let logs: [CoachSetLog] = day.exercises.enumerated().flatMap { index, exercise in
                    (0..<exercise.sets).compactMap { set -> CoachSetLog? in
                        let identifier="\(index)-\(set)"
                        guard checked.contains(identifier) else {return nil}
                        let reps=Int(enteredReps[identifier] ?? "") ?? 0
                        if let unit = CoachExerciseKind.timeUnit(name: exercise.name, target: exercise.reps) {
                            // Timed set: the time goes in `reps`, no weight.
                            return CoachSetLog(exerciseName:exercise.name,setNumber:set+1,
                                               weight:0,reps:max(0,reps),durationUnit:unit)
                        }
                        let weight=Double((enteredWeights[identifier] ?? "0").replacingOccurrences(of:",",with:".")) ?? 0
                        return CoachSetLog(exerciseName:exercise.name,setNumber:set+1,
                                           weight:max(0,weight),reps:max(0,reps),
                                           cameraVerified:cameraSets.contains(identifier) ? true : nil)
                    }
                }
                store.complete(day:day,logs:logs,duration:Int(Date().timeIntervalSince(started)))
                dismiss()
            }
        } message: {
            let cameraCount = cameraSets.intersection(checked).count
            Text(cameraCount > 0
                 ? CoachText.t("%@ sets · %@ by camera", CoachText.number(checked.count), CoachText.number(cameraCount))
                 : CoachText.t("%@ sets", CoachText.number(checked.count)))
        }
    }

    // MARK: Sprint 3 – Camera Coach auto-logging

    private func cameraLogContext(index: Int, exercise: CoachExercise) -> CameraCoachLogContext {
        CameraCoachLogContext(
            exerciseName: exercise.name,
            totalSets: exercise.sets,
            logSet: { result in logFromCamera(index: index, exercise: exercise, result: result) },
            nextOpenSet: { openSet(index: index, exercise: exercise).map { $0 + 1 } }
        )
    }

    /// First set (0-based) of this exercise that isn't ticked off yet.
    private func openSet(index: Int, exercise: CoachExercise) -> Int? {
        let done = Set((0..<exercise.sets).filter { checked.contains("\(index)-\($0)") })
        return CoachCameraAutoLog.nextOpenSet(totalSets: exercise.sets, completed: done)
    }

    /// Writes the camera's count into the next open set, ticks it off and starts
    /// the rest timer, exactly as if the member had typed it. Returns the set
    /// number filled (1-based), or nil if every set is already done.
    private func logFromCamera(index: Int, exercise: CoachExercise, result: CoachCameraSetResult) -> Int? {
        guard result.reps > 0, let set = openSet(index: index, exercise: exercise) else { return nil }
        let identifier = "\(index)-\(set)"
        var typed: [Int: String] = [:]
        for other in 0..<exercise.sets {
            if let weight = enteredWeights["\(index)-\(other)"] { typed[other] = weight }
        }
        if let weight = CoachCameraAutoLog.carriedWeight(forSet: set, typed: typed) {
            enteredWeights[identifier] = weight
        }
        enteredReps[identifier] = "\(result.reps)"
        checked.insert(identifier)
        cameraSets.insert(identifier)
        rest = exercise.restSeconds
        paused = false
        return set + 1
    }

    /// Time field and stopwatch for a timed set (plank, walk). Stopping the
    /// stopwatch fills in the time and ticks the set off.
    @ViewBuilder
    private func timedSetFields(identifier: String, unit: CoachTimeUnit, restSeconds: Int) -> some View {
        let running = stopwatchID == identifier
        let elapsed = max(0, Int(now.timeIntervalSince(stopwatchStart)))
        Button {
            if running {
                let value = unit == .minutes ? max(1, Int((Double(elapsed) / 60).rounded())) : elapsed
                enteredReps[identifier] = String(value)
                stopwatchID = nil
                checked.insert(identifier)
                rest = restSeconds
                paused = false
            } else {
                stopwatchStart = Date()
                now = stopwatchStart
                stopwatchID = identifier
            }
        } label: {
            Label(running ? "\(elapsed / 60):\(String(format: "%02d", elapsed % 60))" : CoachText.t("Start"),
                  systemImage: running ? "stop.circle.fill" : "stopwatch")
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .buttonStyle(.borderless)
        .tint(running ? AresPalette.destructive : AresPalette.accent)
        .accessibilityLabel(CoachText.t(running ? "Stop timer" : "Start timer"))
        TextField(CoachExerciseKind.fieldLabel(unit), text: Binding(
            get: {enteredReps[identifier] ?? ""},
            set: {enteredReps[identifier]=$0}
        ))
        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
        .frame(width: 48)
        Text(CoachExerciseKind.fieldLabel(unit)).font(.caption).foregroundStyle(AresPalette.secondaryLabel)
    }

    /// Pre-fills empty weight/reps fields with approved progressive-overload targets.
    private func prefillApprovedTargets() {
        for (index, exercise) in day.exercises.enumerated() {
            guard CoachExerciseKind.timeUnit(name: exercise.name, target: exercise.reps) == nil,
                  let target = insights.approvedTarget(for: exercise.name), let reps = target.targetReps else { continue }
            for set in 0..<exercise.sets {
                let identifier = "\(index)-\(set)"
                if (enteredReps[identifier] ?? "").isEmpty { enteredReps[identifier] = "\(reps)" }
                if let weight = target.targetWeight, (enteredWeights[identifier] ?? "").isEmpty {
                    // Plain ASCII digits: the logger parses this text with Double(_:).
                    enteredWeights[identifier] = weight == weight.rounded() ? String(Int(weight)) : String(weight)
                }
            }
        }
    }
}


// MARK: - Exercise library and plan editor
struct CoachLibraryExercise: Identifiable {
    let name: String
    let muscle: String
    let equipment: String
    let movement: String
    let difficulty: String
    var id: String { name }
}
enum CoachExerciseLibrary {
    static let all: [CoachLibraryExercise] = [
        .init(name:"Push-ups",muscle:"Chest",equipment:"Bodyweight",movement:"Horizontal push",difficulty:"Beginner"),
        .init(name:"Incline Push-ups",muscle:"Chest",equipment:"Bodyweight",movement:"Horizontal push",difficulty:"Beginner"),
        .init(name:"Knee Push-ups",muscle:"Chest",equipment:"Bodyweight",movement:"Horizontal push",difficulty:"Beginner"),
        .init(name:"Decline Push-ups",muscle:"Chest",equipment:"Bodyweight",movement:"Horizontal push",difficulty:"Intermediate"),
        .init(name:"Dumbbell Bench Press",muscle:"Chest",equipment:"Dumbbells",movement:"Horizontal push",difficulty:"Beginner"),
        .init(name:"Dumbbell Floor Press",muscle:"Chest",equipment:"Dumbbells",movement:"Horizontal push",difficulty:"Beginner"),
        .init(name:"Barbell Bench Press",muscle:"Chest",equipment:"Gym",movement:"Horizontal push",difficulty:"Intermediate"),
        .init(name:"Chest Press Machine",muscle:"Chest",equipment:"Gym",movement:"Horizontal push",difficulty:"Beginner"),
        .init(name:"Resistance Band Chest Press",muscle:"Chest",equipment:"Resistance bands",movement:"Horizontal push",difficulty:"Beginner"),
        .init(name:"Pike Push-ups",muscle:"Shoulders",equipment:"Bodyweight",movement:"Vertical push",difficulty:"Intermediate"),
        .init(name:"Dumbbell Shoulder Press",muscle:"Shoulders",equipment:"Dumbbells",movement:"Vertical push",difficulty:"Beginner"),
        .init(name:"Overhead Press",muscle:"Shoulders",equipment:"Gym",movement:"Vertical push",difficulty:"Intermediate"),
        .init(name:"Band Overhead Press",muscle:"Shoulders",equipment:"Resistance bands",movement:"Vertical push",difficulty:"Beginner"),
        .init(name:"Bodyweight Squats",muscle:"Quads",equipment:"Bodyweight",movement:"Squat",difficulty:"Beginner"),
        .init(name:"Reverse Lunges",muscle:"Quads",equipment:"Bodyweight",movement:"Squat",difficulty:"Beginner"),
        .init(name:"Goblet Squats",muscle:"Quads",equipment:"Dumbbells",movement:"Squat",difficulty:"Beginner"),
        .init(name:"Dumbbell Lunges",muscle:"Quads",equipment:"Dumbbells",movement:"Squat",difficulty:"Intermediate"),
        .init(name:"Barbell Squats",muscle:"Quads",equipment:"Gym",movement:"Squat",difficulty:"Intermediate"),
        .init(name:"Leg Press",muscle:"Quads",equipment:"Gym",movement:"Squat",difficulty:"Beginner"),
        .init(name:"Band Squats",muscle:"Quads",equipment:"Resistance bands",movement:"Squat",difficulty:"Beginner"),
        .init(name:"Glute Bridges",muscle:"Glutes",equipment:"Bodyweight",movement:"Hip hinge",difficulty:"Beginner"),
        .init(name:"Single-leg Glute Bridges",muscle:"Glutes",equipment:"Bodyweight",movement:"Hip hinge",difficulty:"Intermediate"),
        .init(name:"Dumbbell Romanian Deadlift",muscle:"Hamstrings",equipment:"Dumbbells",movement:"Hip hinge",difficulty:"Beginner"),
        .init(name:"Barbell Romanian Deadlift",muscle:"Hamstrings",equipment:"Gym",movement:"Hip hinge",difficulty:"Intermediate"),
        .init(name:"Band Good Mornings",muscle:"Hamstrings",equipment:"Resistance bands",movement:"Hip hinge",difficulty:"Beginner"),
        .init(name:"Inverted Rows",muscle:"Back",equipment:"Bodyweight",movement:"Horizontal pull",difficulty:"Intermediate"),
        .init(name:"One-arm Dumbbell Row",muscle:"Back",equipment:"Dumbbells",movement:"Horizontal pull",difficulty:"Beginner"),
        .init(name:"Seated Cable Row",muscle:"Back",equipment:"Gym",movement:"Horizontal pull",difficulty:"Beginner"),
        .init(name:"Band Rows",muscle:"Back",equipment:"Resistance bands",movement:"Horizontal pull",difficulty:"Beginner"),
        .init(name:"Pull-ups",muscle:"Back",equipment:"Bodyweight",movement:"Vertical pull",difficulty:"Advanced"),
        .init(name:"Assisted Pull-ups",muscle:"Back",equipment:"Gym",movement:"Vertical pull",difficulty:"Beginner"),
        .init(name:"Lat Pulldown",muscle:"Back",equipment:"Gym",movement:"Vertical pull",difficulty:"Beginner"),
        .init(name:"Band Lat Pulldown",muscle:"Back",equipment:"Resistance bands",movement:"Vertical pull",difficulty:"Beginner"),
        .init(name:"Dumbbell Biceps Curl",muscle:"Biceps",equipment:"Dumbbells",movement:"Elbow flexion",difficulty:"Beginner"),
        .init(name:"Cable Biceps Curl",muscle:"Biceps",equipment:"Gym",movement:"Elbow flexion",difficulty:"Beginner"),
        .init(name:"Band Biceps Curl",muscle:"Biceps",equipment:"Resistance bands",movement:"Elbow flexion",difficulty:"Beginner"),
        .init(name:"Close-grip Push-ups",muscle:"Triceps",equipment:"Bodyweight",movement:"Elbow extension",difficulty:"Intermediate"),
        .init(name:"Dumbbell Triceps Extension",muscle:"Triceps",equipment:"Dumbbells",movement:"Elbow extension",difficulty:"Beginner"),
        .init(name:"Cable Triceps Pushdown",muscle:"Triceps",equipment:"Gym",movement:"Elbow extension",difficulty:"Beginner"),
        .init(name:"Band Triceps Pushdown",muscle:"Triceps",equipment:"Resistance bands",movement:"Elbow extension",difficulty:"Beginner"),
        .init(name:"Plank",muscle:"Core",equipment:"Bodyweight",movement:"Core stability",difficulty:"Beginner"),
        .init(name:"Dead Bug",muscle:"Core",equipment:"Bodyweight",movement:"Core stability",difficulty:"Beginner"),
        .init(name:"Side Plank",muscle:"Core",equipment:"Bodyweight",movement:"Core stability",difficulty:"Beginner"),
        .init(name:"Cable Crunch",muscle:"Core",equipment:"Gym",movement:"Core stability",difficulty:"Intermediate")
    ]
    static func match(_ name: String) -> CoachLibraryExercise? {
        let normalized=name.lowercased().replacingOccurrences(of:"-",with:" ")
        if let exact=all.first(where:{$0.name.lowercased().replacingOccurrences(of:"-",with:" ") == normalized}) {return exact}
        if normalized.contains("push up") {return all[0]}
        if normalized.contains("squat") {return all.first(where:{$0.name=="Bodyweight Squats"})}
        if normalized.contains("bench press") {return all.first(where:{$0.name=="Dumbbell Bench Press"})}
        if normalized.contains("row") {return all.first(where:{$0.name=="One-arm Dumbbell Row"})}
        if normalized.contains("lunge") {return all.first(where:{$0.name=="Reverse Lunges"})}
        if normalized.contains("pulldown") {return all.first(where:{$0.name=="Lat Pulldown"})}
        if normalized.contains("deadlift") {return all.first(where:{$0.name=="Dumbbell Romanian Deadlift"})}
        if normalized.contains("curl") {return all.first(where:{$0.name=="Dumbbell Biceps Curl"})}
        if normalized.contains("plank") {return all.first(where:{$0.name=="Plank"})}
        return nil
    }
    static func alternatives(for name: String, equipment: String) -> [CoachLibraryExercise] {
        guard let reference=match(name) else {return []}
        return all.filter { $0.movement==reference.movement && $0.name != name &&
            (equipment=="Any" || $0.equipment==equipment) }
            .sorted { ($0.muscle==reference.muscle ? 0 : 1, $0.name) <
                      ($1.muscle==reference.muscle ? 0 : 1, $1.name) }
    }
}
struct CoachDraftEditor: View {
    @Binding var plan: CoachPlan
    var body: some View {
        Form {
            Section {
                TextField("Plan name",text:$plan.title)
            }
            ForEach(plan.days.indices,id:\.self) { dayIndex in
                Section {
                    TextField("Day name",text:$plan.days[dayIndex].name)
                    TextField("Focus",text:$plan.days[dayIndex].focus)
                    ForEach(plan.days[dayIndex].exercises.indices,id:\.self) { exerciseIndex in
                        NavigationLink {
                            CoachExerciseEditor(exercise:$plan.days[dayIndex].exercises[exerciseIndex], initialGoal:plan.goal, initialExperience:plan.experience, initialEquipment:plan.equipment)
                        } label: {
                            let exercise=plan.days[dayIndex].exercises[exerciseIndex]
                            HStack(spacing:12) {
                                Image(systemName:"figure.strengthtraining.traditional")
                                    .font(.title3).foregroundStyle(AresPalette.label)
                                    .frame(width:36,height:36)
                                    .background(AresPalette.cardInset, in:RoundedRectangle(cornerRadius:10))
                                VStack(alignment:.leading,spacing:4) {
                                    Text(CoachText.t(exercise.name)).font(.headline)
                                    Text(CoachText.t("%@ × %@ · %@s rest", CoachText.number(exercise.sets), CoachText.t(exercise.reps), CoachText.number(exercise.restSeconds)))
                                        .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                                }
                            }.padding(.vertical,3)
                        }
                    }
                    .onDelete { offsets in plan.days[dayIndex].exercises.remove(atOffsets:offsets) }
                    Button {
                        plan.days[dayIndex].exercises.append(
                            CoachExercise(name:CoachText.t("New exercise"),sets:3,reps:"8-12",restSeconds:60))
                    } label: {Label("Add exercise",systemImage:"plus.circle.fill")}
                } header: {
                    Text(CoachText.t("Day %@ · %@", CoachText.number(dayIndex+1), CoachText.t(plan.days[dayIndex].focus)))
                } footer: {
                    Text("Tap to change · swipe to delete")
                }
            }
        }
        .navigationTitle("Change exercises")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .listRowBackground(AresPalette.card)
    }
}
struct CoachExerciseEditor: View {
    @Binding var exercise: CoachExercise
    let initialGoal: String
    let initialExperience: String
    let initialEquipment: String
    @State private var showingAlternatives=false
    var body: some View {
        Form {
            Section {
                VStack(alignment:.leading,spacing:12) {
                    Text(CoachText.t(exercise.name)).font(.title2.bold())
                    if let item=CoachExerciseLibrary.match(exercise.name) {
                        HStack(spacing: 8) {
                            CoachTag(text: CoachText.t(item.muscle), symbol: "figure.strengthtraining.traditional")
                            CoachTag(text: CoachText.t(item.equipment), symbol: "dumbbell")
                        }
                    }
                    CoachExerciseVideoCard(exerciseName: exercise.name)
                        .id(exercise.name)
                    Button {
                        showingAlternatives=true
                    } label: {
                        Label("Swap exercise",systemImage:"arrow.left.arrow.right")
                            .frame(maxWidth:.infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                }.padding(.vertical,8)
            }
            Section {
                Stepper(value:$exercise.sets,in:1...12) {
                    LabeledContent("Sets", value: CoachText.number(exercise.sets))
                }
                let timed = CoachExerciseKind.timeUnit(name: exercise.name, target: exercise.reps) != nil
                LabeledContent {
                    TextField(timed ? "30-45 sec" : "8-12", text:$exercise.reps)
                        .multilineTextAlignment(.trailing)
                } label: {
                    Text(CoachText.t(timed ? "Time" : "Reps"))
                }
                Stepper(value:$exercise.restSeconds,in:0...600,step:15) {
                    LabeledContent("Rest", value: CoachText.t("%@s", CoachText.number(exercise.restSeconds)))
                }
                TextField("Exercise name",text:$exercise.name)
            } footer: {
                Text("Rest is the break between sets.")
            }
        }
        .navigationTitle("Exercise")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .listRowBackground(AresPalette.card)
        .sheet(isPresented:$showingAlternatives) {
            CoachExercisePicker(currentName:exercise.name, initialGoal:initialGoal, initialExperience:initialExperience, initialEquipment:initialEquipment) { selected in
                exercise.name=selected.name
                showingAlternatives=false
            }
        }
    }
}
struct CoachExercisePicker: View {
    let currentName: String
    let initialGoal: String
    let initialExperience: String
    let initialEquipment: String
    let onSelect: (CoachLibraryExercise) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search=""
    @State private var equipment="Any"
    @State private var onlyAlternatives=true
    @State private var aiOptions: [CoachAIAlternative] = []
    @State private var aiLoading=false
    @State private var aiError=""
    @State private var experience="Beginner"
    @State private var goal="General fitness"
    @State private var didLoadPreferences=false
    private let equipmentOptions=["Any","Bodyweight","Dumbbells","Gym","Resistance bands"]
    private var recommendations: [CoachLibraryExercise] {
        CoachExerciseLibrary.alternatives(for:currentName,equipment:equipment)
    }
    private var results: [CoachLibraryExercise] {
        let base=onlyAlternatives ? recommendations : CoachExerciseLibrary.all.filter {
            equipment=="Any" || $0.equipment==equipment
        }
        guard !search.isEmpty else {return base}
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(search) ||
            CoachText.t($0.name).localizedCaseInsensitiveContains(search) ||
            $0.muscle.localizedCaseInsensitiveContains(search) ||
            CoachText.t($0.muscle).localizedCaseInsensitiveContains(search) ||
            $0.movement.localizedCaseInsensitiveContains(search)
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Similar moves only",isOn:$onlyAlternatives)
                    Picker("Equipment",selection:$equipment) {
                        ForEach(equipmentOptions,id:\.self) {Text(CoachText.t($0)).tag($0)}
                    }
                }
                Section {
                    VStack(alignment:.leading,spacing:8) {
                        Picker("Level",selection:$experience) {
                            ForEach(["Beginner","Intermediate","Advanced"],id:\.self) {Text(CoachText.t($0))}
                        }
                        Picker("Goal",selection:$goal) {
                            ForEach(["Build muscle","Lose fat","Strength","General fitness"],id:\.self) {Text(CoachText.t($0))}
                        }
                        Button {
                            Task {
                                aiLoading=true;aiError="";aiOptions=[]
                                defer {aiLoading=false}
                                do {
                                    aiOptions=try await CoachAPI.alternatives(
                                        for:currentName,equipment:equipment,
                                        experience:experience,goal:goal,refresh:true)
                                    if aiOptions.isEmpty {aiError=CoachText.t("No ideas this time. Try again.")}
                                } catch {aiError=error.localizedDescription}
                            }
                        } label: {
                            HStack {
                                Label(CoachText.t(aiLoading ? "Finding…" : "Ask AI again"),
                                      systemImage:"sparkles")
                                Spacer()
                                if aiLoading {ProgressView()}
                            }
                        }
                        .disabled(aiLoading)
                        .buttonStyle(.borderedProminent)
                        .aresProLocked("AI exercise swaps")
                        if !aiError.isEmpty {
                            Text(CoachText.t(aiError))
                                .font(.caption)
                                .foregroundStyle(AresPalette.label)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }.padding(.vertical,6)
                } header: {Text("AI ideas")}
                if !aiOptions.isEmpty {
                    Section("AI suggestions") {
                        ForEach(aiOptions) { item in
                            Button {
                                onSelect(CoachLibraryExercise(
                                    name:item.name,muscle:item.muscle,
                                    equipment:item.equipment,
                                    movement:"AI suggested",difficulty:experience))
                                dismiss()
                            } label: {
                                VStack(alignment:.leading,spacing:5) {
                                    HStack {
                                        Text(CoachText.t(item.name)).font(.headline).foregroundStyle(AresPalette.label)
                                        Spacer()
                                        Image(systemName:"arrow.left.arrow.right")
                                    }
                                    Text(CoachText.t("%@ · %@", CoachText.t(item.muscle), CoachText.t(item.equipment)))
                                        .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                                    Text(item.reason).font(.subheadline).foregroundStyle(AresPalette.secondaryLabel)
                                }.padding(.vertical,5)
                            }
                        }
                    }
                }
                Section(CoachText.t(onlyAlternatives ? "Similar moves" : "Exercise library")) {
                    if results.isEmpty {
                        ContentUnavailableView("No matches",
                                               systemImage:"magnifyingglass",
                                               description:Text("Try another equipment filter."))
                    }
                    ForEach(results) { item in
                        Button {
                            onSelect(item)
                            dismiss()
                        } label: {
                            HStack(spacing:12) {
                                Image(systemName:"dumbbell.fill")
                                    .foregroundStyle(AresPalette.label)
                                    .frame(width:30)
                                VStack(alignment:.leading,spacing:5) {
                                    Text(CoachText.t(item.name)).font(.headline).foregroundStyle(AresPalette.label)
                                    Text(CoachText.t("%@ · %@ · %@", CoachText.t(item.muscle), CoachText.t(item.equipment), CoachText.t(item.difficulty)))
                                        .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                                }
                                Spacer()
                                Image(systemName:"arrow.left.arrow.right").foregroundStyle(AresPalette.label)
                            }.padding(.vertical,5)
                        }
                    }
                }
            }
            .searchable(text:$search.aresClean,prompt:"Search exercises or muscles")
            .task {
                guard !didLoadPreferences else {return}
                didLoadPreferences=true
                experience=initialExperience
                goal=initialGoal
                equipment=initialEquipment
                guard AresSubscriptionStore.shared.isPro, !aiLoading && aiOptions.isEmpty else {return}
                aiLoading=true
                defer {aiLoading=false}
                do {
                    aiOptions=try await CoachAPI.alternatives(
                        for:currentName,equipment:equipment,
                        experience:experience,goal:goal)
                    if aiOptions.isEmpty {aiError=CoachText.t("No ideas this time. Try again.")}
                } catch {aiError=error.localizedDescription}
            }
            .navigationTitle("Swap exercise")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(AresPalette.background.ignoresSafeArea())
            .foregroundStyle(AresPalette.label)
            .tint(AresPalette.accent)
            .listRowBackground(AresPalette.card)
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Cancel") {dismiss()}
                }
            }
        }
    }
}
struct CoachRecordsView: View {
    @StateObject private var store=CoachStore.shared
    private var names: [String] {
        Array(Set(store.sessions.flatMap(\.sets).map(\.exerciseName))).sorted()
    }
    var body: some View {
        List {
            Section("Best lifts") {
                if names.isEmpty {
                    Text("Log a workout to see your bests.")
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                ForEach(names,id:\.self) { name in
                    HStack {
                        Text(CoachText.t(name)).font(.subheadline.weight(.semibold))
                        Spacer()
                        if let best=store.bestWeight(for:name), best > 0 {
                            Text(CoachText.kg(best)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        } else if let best=store.bestDuration(for:name) {
                            Text(CoachExerciseKind.text(best.value, best.unit)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        }
                    }
                }
            }
            Section("Workouts") {
                ForEach(store.sessions) { session in
                    DisclosureGroup {
                        ForEach(session.sets) { set in
                            HStack {
                                Text(CoachText.t(set.exerciseName)).font(.subheadline)
                                if set.cameraVerified == true {
                                    Image(systemName: "camera.viewfinder").font(.caption).foregroundStyle(AresPalette.accent)
                                }
                                Spacer()
                                Text(set.displayText)
                                    .font(.subheadline).monospacedDigit()
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                    } label: {
                        VStack(alignment:.leading,spacing:2) {
                            Text(CoachText.t(session.dayName)).font(.headline)
                            Text(CoachText.t("%@ · %@ sets", CoachText.date(session.date), CoachText.number(session.completedSets)))
                                .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                }
            }
        }
        .navigationTitle("Records")
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .listRowBackground(AresPalette.card)
    }
}


// MARK: - Exercise demonstration videos
// Bundled, original animated demonstrations (Resources/ExerciseVideos), found
// by ExerciseVideoLibrary. A publisher-provided HTTPS MP4/HLS URL stored under
// "coach.video.<slug>" overrides the bundled file. Third-party videos are never
// scraped or embedded.

/// Plays a short clip on a silent loop.
@MainActor
final class LoopingVideoModel: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var loadedURL: URL?

    init() {
        player.isMuted = true                               // never interrupts the user's music
        player.preventsDisplaySleepDuringVideoPlayback = false
    }

    func play(_ url: URL) {
        if loadedURL != url {
            loadedURL = url
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        }
        player.play()
    }

    func pause() { player.pause() }
}

/// The looping demonstration for an exercise, or a short note when there is
/// no comparable one. Used by the exercise guide and the exercise editor.
struct CoachExerciseVideoCard: View {
    let exerciseName: String
    @StateObject private var video = LoopingVideoModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var match: ExerciseVideoLibrary.Match? { ExerciseVideoLibrary.match(for: exerciseName) }

    private var videoURL: URL? {
        let slug = match?.slug ?? ExerciseVideoLibrary.slug(exerciseName)
        if let value = UserDefaults.standard.string(forKey: "coach.video.\(slug)"),
           let url = URL(string: value), url.scheme?.lowercased() == "https",
           ["mp4", "m3u8"].contains(url.pathExtension.lowercased()) {
            return url
        }
        guard let match else { return nil }
        return Bundle.main.url(forResource: match.slug, withExtension: "mp4")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let videoURL {
                VideoPlayer(player: video.player)
                    .aspectRatio(16/9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityLabel(CoachText.t("Demonstration: %@", CoachText.t(match?.title ?? exerciseName)))
                    .onAppear {
                        video.play(videoURL)
                        if reduceMotion { video.pause() }
                    }
                    .onDisappear { video.pause() }
                if let match, match.isClosestMatch {
                    Label(CoachText.t("Similar move: %@", CoachText.t(match.title)), systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            } else {
                Label("No video for this one yet", systemImage: "play.slash")
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.secondaryLabel)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }
}

struct CoachExerciseGuideView: View {
    let exerciseName: String

    private var tips: [String] {
        ExerciseTechniqueTips.tips(for: ExerciseVideoLibrary.match(for: exerciseName)?.slug ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(CoachText.t(exerciseName)).font(.title.bold())
                if let item = CoachExerciseLibrary.match(exerciseName) {
                    HStack(spacing: 8) {
                        CoachTag(text: CoachText.t(item.muscle), symbol: "figure.strengthtraining.traditional")
                        CoachTag(text: CoachText.t(item.equipment), symbol: "dumbbell")
                    }
                }
                CoachExerciseVideoCard(exerciseName: exerciseName)
                VStack(alignment: .leading, spacing: 12) {
                    Text("How to do it").font(.headline)
                    ForEach(Array(tips.enumerated()), id: \.offset) { number, tip in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(CoachText.number(number + 1))
                                .font(.subheadline.bold())
                                .foregroundStyle(AresPalette.onAccent)
                                .frame(width: 24, height: 24)
                                .background(AresPalette.accent, in: Circle())
                            Text(CoachText.t(tip)).font(.body)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Label("Stop if it hurts.", systemImage: "exclamationmark.shield")
                    .font(.footnote).foregroundStyle(AresPalette.secondaryLabel)
            }.padding()
        }
        .navigationTitle("Guide")
        .navigationBarTitleDisplayMode(.inline)
        .tint(AresPalette.accent)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
    }
}

/// A small rounded label, e.g. a muscle or a piece of equipment.
struct CoachTag: View {
    let text: String
    let symbol: String
    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(AresPalette.cardInset, in: Capsule())
            .foregroundStyle(AresPalette.label)
    }
}
