
import SwiftUI
import AVKit
import AVFoundation
import Combine
import Security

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
enum OpenRouterKeyStore {
    /// The one configuration variable used by every Ares AI feature.
    static let variableName = "OPENROUTER_API_KEY"
    private static let service = "Ares.OpenRouter"
    private static let legacyService = "NutriPlan.OpenRouter"
    private static let account = variableName
    private static let legacyAccount = "apiKey"

    static func read() -> String {
        if let current = read(service: service, account: account), !current.isEmpty {
            return current
        }

        // Migrate the existing AI Coach key from the earlier app version.
        if let legacy = read(service: legacyService, account: legacyAccount), !legacy.isEmpty {
            save(legacy)
            return legacy
        }
        return ""
    }

    static func save(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        let legacyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyService,
            kSecAttrAccount as String: legacyAccount
        ]
        SecItemDelete(legacyQuery as CFDictionary)
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { return }
        var values = query
        values[kSecValueData as String] = Data(cleanKey.utf8)
        SecItemAdd(values as CFDictionary, nil)
    }

    private static func read(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

enum AresOpenRouter {
    static let endpoint = URL(string: "https://openrouter.ai/api/v1/chat/completions")!
    static let model = "openrouter/free"

    /// All AI calls read the same OPENROUTER_API_KEY value from Keychain.
    static var OPENROUTER_API_KEY: String { OpenRouterKeyStore.read() }

    static func chatCompletion(
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int,
        temperature: Double,
        timeout: TimeInterval = 80,
        apiKey overrideKey: String? = nil
    ) async throws -> String {
        let apiKey = overrideKey ?? OPENROUTER_API_KEY
        guard !apiKey.isEmpty else {
            throw CoachError.message("Add your OpenRouter API key once in More → AI Settings.")
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Ares Fitness", forHTTPHeaderField: "X-OpenRouter-Title")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ],
            "max_tokens": maxTokens,
            "temperature": temperature
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CoachError.message("OpenRouter did not return an HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let details = String(decoding: data.prefix(260), as: UTF8.self)
            switch http.statusCode {
            case 401: throw CoachError.message("OpenRouter rejected the API key. Check the single key in AI Settings.")
            case 402: throw CoachError.message("The OpenRouter account needs available credits or a different model.")
            case 429: throw CoachError.message("OpenRouter is rate-limiting requests. Wait briefly and try again.")
            default: throw CoachError.message("OpenRouter HTTP \(http.statusCode): \(details)")
            }
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CoachError.message("OpenRouter returned an empty response. Try again.")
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
    func bestEstimatedOneRepMax(for name: String) -> Double? {
        sessions.flatMap(\.sets).filter { $0.exerciseName.lowercased() == name.lowercased() && $0.reps > 0 }
            .map { $0.weight * (1 + Double($0.reps) / 30) }.max()
    }
    private func persist() {
        defaults.set(try? JSONEncoder().encode(plans),forKey:"coach.plans")
        defaults.set(try? JSONEncoder().encode(sessions),forKey:"coach.sessions")
        defaults.set(activeID?.uuidString,forKey:"coach.active")
    }
}
enum CoachError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text)=self {return text};return nil }
}
enum CoachAPI {
    static func generate(goal: String, experience: String, equipment: String, days: Int, activeRecovery: Bool) async throws -> CoachPlan {
        let prompt = """
        Create a realistic \(days)-day weekly workout plan. \(activeRecovery ? "Reserve the final day for active recovery (light walking, mobility, gentle stretching, easy cycling), not strength training." : "Include sensible training variety and recovery advice.") Goal: \(goal). Experience: \(experience). Equipment: \(equipment).
        Output ONLY one JSON object with title (string) and days (array of exactly \(days) items).
        Each day must have name, focus, exercises (4-6 items). Each exercise needs name, sets (integer), reps (string), restSeconds (integer).
        No markdown, no explanations. Keep exercises safe and achievable.
        """
        let content = try await AresOpenRouter.chatCompletion(
            systemPrompt: "You are a fitness coach. Reply in strict JSON only.",
            userPrompt: prompt,
            maxTokens: 4000,
            temperature: 0.5
        )
        guard let start = content.firstIndex(of: "{"), let end = content.lastIndex(of: "}") else {
            throw CoachError.message("The AI did not return JSON. Please retry.")
        }
        let json = String(content[start...end])
        guard let jsonData = json.data(using: .utf8),
              let plan = try? JSONDecoder().decode(CoachPlan.self, from: jsonData),
              !plan.days.isEmpty,
              plan.days.allSatisfy({ !$0.exercises.isEmpty }) else {
            throw CoachError.message("The AI returned incomplete workout data. Please retry.")
        }

        if activeRecovery, !plan.days.isEmpty {
            var updated = plan
            updated.days[updated.days.count - 1] = CoachDay(
                name: "Active Recovery",
                focus: "Low-intensity movement & mobility",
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

    static func alternatives(for exercise: String, equipment: String, experience: String, goal: String) async throws -> [CoachAIAlternative] {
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
        In each reason explain why joint action and muscle emphasis are similar, and any important difference (max 25 words).
        """
        let content = try await AresOpenRouter.chatCompletion(
            systemPrompt: "You are an exercise programming coach. Return valid JSON only.",
            userPrompt: prompt,
            maxTokens: 1400,
            temperature: 0.4,
            timeout: 65
        )
        guard let start = content.firstIndex(of: "{"),
              let end = content.lastIndex(of: "}"),
              let jsonData = String(content[start...end]).data(using: .utf8),
              let result = try? JSONDecoder().decode(CoachAlternativesResponse.self, from: jsonData) else {
            throw CoachError.message("AI suggestions couldn't be read. Retry or use the exercise library.")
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
struct AICoachView: View {
    @StateObject private var store=CoachStore.shared
    @ObservedObject private var insights=CoachInsightsStore.shared
    @AppStorage("coach.preference.goal") private var goal="Build muscle"
    @AppStorage("coach.preference.experience") private var experience="Beginner"
    @AppStorage("coach.preference.equipment") private var equipment="Bodyweight"
    @State private var days=3
    @State private var activeRecovery=true
    @State private var generating=false
    @State private var errorMessage=""
    @State private var draft: CoachPlan?
    @State private var showingPlanBuilder=false
    @ObservedObject private var reminders=CoachReminderScheduler.shared
    private let goals=["Build muscle","Lose fat","Strength","General fitness"]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment:.leading,spacing:10) {
                        Label("YOUR TRAINING, YOUR RULES",systemImage:"sparkles")
                            .font(.caption.bold()).foregroundStyle(AresPalette.label)
                        Text("Build a plan that fits you")
                            .font(.title2.bold())
                        HStack(spacing:12) {
                            Label("Customizable",systemImage:"slider.horizontal.3")
                            Label("Track PRs",systemImage:"trophy")
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AresPalette.secondaryLabel)
                    }.padding(.vertical,8)
                }
                Section("Camera Coach") {
                    NavigationLink { CameraCoachView() } label: {
                        Label("Open rep counter & form coach", systemImage: "camera.viewfinder")
                            .font(.headline)
                            .foregroundStyle(AresPalette.label)
                    }
                }
                Section("Build your workout") {
                    Picker("Goal",selection:$goal) {ForEach(goals,id:\.self){Text(AresL10n.tr($0))}}
                    Picker("Experience",selection:$experience) {ForEach(["Beginner","Intermediate","Advanced"],id:\.self){Text(AresL10n.tr($0))}}
                    Picker("Equipment",selection:$equipment) {ForEach(["Bodyweight","Dumbbells","Gym","Resistance bands"],id:\.self){Text(AresL10n.tr($0))}}
                    Stepper("Days in weekly plan: \(days)",value:$days,in:2...7)
                    Toggle(isOn:$activeRecovery) {
                        Label("Include active recovery",systemImage:"figure.cooldown")
                    }
                    Text(activeRecovery
                         ? "\(days-1) training day(s) + 1 guided active-recovery day."
                         : "\(days) training days.")
                        .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                    Button {
                        Task {
                            generating=true;errorMessage=""
                            defer {generating=false}
                            do {
                                var generated=try await CoachAPI.generate(goal:goal,experience:experience,equipment:equipment,days:days,activeRecovery:activeRecovery)
                                generated.goal=goal;generated.experience=experience;generated.equipment=equipment
                                draft=generated
                            }
                            catch {errorMessage=error.localizedDescription}
                        }
                    } label: {
                        Label(generating ? "Generating..." : "Generate AI workout",systemImage:"sparkles")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AresPalette.accent)
                    .foregroundStyle(AresPalette.onAccent)
                    .disabled(generating)
                    if generating { ProgressView().tint(AresPalette.accent) }
                    if !errorMessage.isEmpty {
                        Text(AresL10n.tr(errorMessage))
                            .font(.footnote)
                            .foregroundStyle(AresPalette.label)
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                Section {
                    Button {
                        showingPlanBuilder=true
                    } label: {
                        Label("Create your own plan",systemImage:"square.and.pencil")
                    }
                } header: {
                    Text("Custom plan")
                } footer: {
                    Text("Pick exercises from the library and set your own sets, reps and rest.")
                }
                if draft != nil {
                    Section("Generated plan — review before saving") {
                        NavigationLink {

                            CoachDraftEditor(plan: Binding(
                                get: { draft ?? CoachPlan(title: "Workout", days: []) },
                                set: { draft = $0 }
                            ))
                        } label: {
                            Label("Preview and swap exercises",systemImage:"arrow.left.arrow.right")
                                .font(.headline)
                        }
                        if let draft {
                            Text(draft.title).font(.headline)
                            Text("\(draft.days.count) training days")
                            Button("Save and activate") {store.save(draft);self.draft=nil}
                        }
                    }
                }
                if let active=store.active {
                    Section("Active workout") {
                        NavigationLink(active.title) {CoachPlanView(plan:active)}
                    }
                }
                Section("Saved plans") {
                    if store.plans.isEmpty {Text("No saved workouts yet.").foregroundStyle(AresPalette.secondaryLabel)}
                    ForEach(store.plans) { plan in
                        NavigationLink {CoachPlanView(plan:plan)} label: {
                            VStack(alignment:.leading) {
                                Text(plan.title)
                                Text(plan.isCustom ? "Custom · \(plan.days.count) training days" : "\(plan.days.count) training days")
                                    .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                        .swipeActions {
                            Button("Activate") {store.activate(plan)}.tint(AresPalette.accent)
                            Button("Delete",role:.destructive) {store.remove(plan)}
                        }
                    }
                }
                Section {
                    NavigationLink { ProgressiveOverloadView() } label: {
                        HStack {
                            Label("Progressive overload targets", systemImage: "chart.line.uptrend.xyaxis")
                            Spacer()
                            let waiting = insights.pending.filter(\.isActionable).count
                            if waiting > 0 {
                                Text("\(waiting)")
                                    .font(.caption.bold()).monospacedDigit()
                                    .foregroundStyle(AresPalette.onAccent)
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(AresPalette.accent, in: Capsule())
                                    .accessibilityLabel("\(waiting) awaiting approval")
                            }
                        }
                    }
                    NavigationLink { WeeklyPerformanceReviewView() } label: {
                        Label("Weekly AI performance review", systemImage: "doc.text.magnifyingglass")
                    }
                    NavigationLink { CoachProgressChartsView() } label: {
                        Label("Progress charts", systemImage: "chart.xyaxis.line")
                    }
                    NavigationLink { WorkoutRemindersView() } label: {
                        HStack {
                            Label("Workout reminders", systemImage: "bell.badge")
                            Spacer()
                            Text(reminders.summary)
                                .font(.caption)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                } header: {
                    Text("Smart coaching")
                } footer: {
                    Text("Built from the weights and reps you log in your workouts.")
                }
                Section("Recent sessions") {
                    if store.sessions.isEmpty {Text("No completed workouts yet.").foregroundStyle(AresPalette.secondaryLabel)}
                    ForEach(store.sessions.prefix(8)) { item in
                        VStack(alignment: .leading) {
                            Text(item.dayName)
                            Text("\(item.completedSets) sets • \(item.date.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                    NavigationLink("Personal records and history") { CoachRecordsView() }
                }
                Section {
                    NavigationLink {CoachSettingsView()} label: {Label("OpenRouter API Settings",systemImage:"key")}
                }
            }
            .navigationTitle("AI Coach")
            .scrollContentBackground(.hidden)
            .background(AresPalette.background.ignoresSafeArea())
            .foregroundStyle(AresPalette.label)
            .tint(AresPalette.accent)
            .listRowBackground(AresPalette.card)
            .aresGlobalNavigationControls()
            .sheet(isPresented:$showingPlanBuilder) { CustomPlanBuilderView() }
            .task { await reminders.refresh() }
        }
        .tint(AresPalette.accent)
    }
}
struct CoachSettingsView: View {
    @State private var key=""
    @State private var showKey=false
    @State private var saved=false
    var body: some View {
        Form {
            Section("OpenRouter API key") {
                Group {
                    if showKey {TextField("sk-or-v1-...",text:$key).textInputAutocapitalization(.never).autocorrectionDisabled()}
                    else {SecureField("sk-or-v1-...",text:$key)}
                }
                Toggle("Show key",isOn:$showKey)
                Button("Save key") {OpenRouterKeyStore.save(key.trimmingCharacters(in:.whitespacesAndNewlines));saved=true}
                Button("Remove key",role:.destructive) {OpenRouterKeyStore.save("");key="";saved=true}
                if saved {Text("Settings saved on this device.").foregroundStyle(AresPalette.secondaryLabel)}
            }
            Section {
                Text("Your key is stored securely in Keychain on this iPhone.")
                    .font(.footnote).foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .navigationTitle("AI Settings")
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .listRowBackground(AresPalette.card)
        .onAppear {key=OpenRouterKeyStore.read()}
    }
}
struct CoachPlanView: View {
    private let original: CoachPlan
    @ObservedObject private var store=CoachStore.shared
    @State private var editing=false
    init(plan: CoachPlan) { self.original=plan }
    /// Sprint 4: always the saved version, so edits show straight away.
    private var plan: CoachPlan { store.plans.first(where:{$0.id==original.id}) ?? original }
    var body: some View {
        List {
            ForEach(plan.days) {day in
                Section {
                    ForEach(day.exercises) {exercise in
                        VStack(alignment:.leading,spacing:3) {
                            Text(exercise.name)
                                .font(.headline)
                                .foregroundStyle(AresPalette.label)
                            NavigationLink { CoachExerciseGuideView(exerciseName: exercise.name) } label: {
                                Label("Watch exercise guide", systemImage: "play.rectangle")
                            }
                            if CameraCoachExercise.match(exercise.name) != nil {
                                NavigationLink { CameraCoachView(exerciseName: exercise.name) } label: {
                                    Label("Analyze form with camera", systemImage: "camera.viewfinder")
                                }
                                .tint(AresPalette.accent)
                            }
                            Text("\(exercise.sets) sets × \(exercise.reps) reps • \(exercise.restSeconds)s rest")
                                .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                    NavigationLink {CoachWorkoutView(day:day)} label: {
                        Label("Start \(day.name)",systemImage:"play.fill")
                    }
                } header: {
                    Text("\(day.name) • \(day.focus)")
                }
            }
        }
        .navigationTitle(plan.title)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .listRowBackground(AresPalette.card)
        .toolbar {
            if store.plans.contains(where:{$0.id==original.id}) {
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Edit") { editing=true }
                }
            }
        }
        .sheet(isPresented:$editing) { CustomPlanBuilderView(editing:plan) }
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
    private let ticker=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    private var total: Int {day.exercises.reduce(0){$0+$1.sets}}
    var body: some View {
        List {
            Section {
                ProgressView(value:Double(checked.count),total:Double(max(1,total)))
                Text("\(checked.count) of \(total) sets complete")
            }
            if rest>0 {
                Section("Rest timer") {
                    Text("\(rest / 60):\(String(format:"%02d",rest % 60))").font(.largeTitle.monospacedDigit())
                    HStack {
                        Button(paused ? "Resume" : "Pause") {paused.toggle()}
                        Spacer()
                        Button("+15s") {rest+=15}
                        Spacer()
                        Button("Skip") {rest=0}
                    }.buttonStyle(.bordered)
                }
            }
            ForEach(Array(day.exercises.enumerated()),id:\.offset) { index,exercise in
                Section {
                    NavigationLink { CoachExerciseGuideView(exerciseName: exercise.name) } label: {
                        Label("Watch technique", systemImage: "play.rectangle.fill")
                    }
                    if CameraCoachExercise.match(exercise.name) != nil {
                        NavigationLink {
                            CameraCoachView(exerciseName: exercise.name,
                                            logContext: cameraLogContext(index: index, exercise: exercise))
                        } label: {
                            Label("Count and log sets with camera", systemImage: "camera.viewfinder")
                        }
                        .tint(AresPalette.accent)
                    }
                    if let best=store.bestWeight(for:exercise.name) {
                        Text("Weight PR: \(best.formatted()) kg").font(.caption).foregroundStyle(AresPalette.label)
                    }
                    if let target=insights.approvedTarget(for:exercise.name) {
                        Label("Approved target: \(target.targetText)", systemImage: "target")
                            .font(.caption.weight(.semibold)).foregroundStyle(AresPalette.accent)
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
                            Text("Set \(set+1)").font(.subheadline)
                            if cameraSets.contains(identifier) {
                                Image(systemName: "camera.viewfinder")
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.accent)
                                    .accessibilityLabel("Reps counted by the camera")
                            }
                            Spacer(minLength: 4)
                            TextField("kg", text: Binding(
                                get: {enteredWeights[identifier] ?? ""},
                                set: {enteredWeights[identifier]=$0}
                            ))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .frame(width: 55)
                            Text("kg").font(.caption).foregroundStyle(AresPalette.secondaryLabel)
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
                } header: {
                    Text("\(exercise.name) • \(exercise.reps) reps")
                }
            }
            Section {
                Button("Finish and log workout") { confirm = true }
                    .buttonStyle(.borderedProminent)
                    .tint(AresPalette.accent)
                    .foregroundStyle(AresPalette.onAccent)
                    .disabled(checked.isEmpty)
            }
        }
        .navigationTitle(day.name)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .listRowBackground(AresPalette.card)
        .onReceive(ticker) { _ in if rest>0 && !paused {rest-=1} }
        .onAppear(perform: prefillApprovedTargets)
        .confirmationDialog("Save completed workout?",isPresented:$confirm) {
            Button("Save workout") {
                let logs: [CoachSetLog] = day.exercises.enumerated().flatMap { index, exercise in
                    (0..<exercise.sets).compactMap { set -> CoachSetLog? in
                        let identifier="\(index)-\(set)"
                        guard checked.contains(identifier) else {return nil}
                        let weight=Double((enteredWeights[identifier] ?? "0").replacingOccurrences(of:",",with:".")) ?? 0
                        let reps=Int(enteredReps[identifier] ?? "") ?? 0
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
                 ? "\(checked.count) completed sets will be added to your history (\(cameraCount) counted by the camera)."
                 : "\(checked.count) completed sets will be added to your history.")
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

    /// Pre-fills empty weight/reps fields with approved progressive-overload targets.
    private func prefillApprovedTargets() {
        for (index, exercise) in day.exercises.enumerated() {
            guard let target = insights.approvedTarget(for: exercise.name), let reps = target.targetReps else { continue }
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
                    TextField("Training focus",text:$plan.days[dayIndex].focus)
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
                                    Text(exercise.name).font(.headline)
                                    Text("\(exercise.sets) sets · \(exercise.reps) reps · \(exercise.restSeconds)s rest")
                                        .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                                }
                            }.padding(.vertical,3)
                        }
                    }
                    .onDelete { offsets in plan.days[dayIndex].exercises.remove(atOffsets:offsets) }
                    Button {
                        plan.days[dayIndex].exercises.append(
                            CoachExercise(name:"New exercise",sets:3,reps:"8-12",restSeconds:60))
                    } label: {Label("Add exercise",systemImage:"plus.circle.fill")}
                } header: {
                    Label("Day \(dayIndex+1) · \(plan.days[dayIndex].focus)",systemImage:"calendar")
                } footer: {
                    Text("Tap to edit or swap. Swipe to delete.")
                }
            }
        }
        .navigationTitle("Review your plan")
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
                    Image(systemName:"figure.strengthtraining.traditional")
                        .font(.system(size:34)).foregroundStyle(AresPalette.label)
                    Text(exercise.name).font(.title2.bold())
                    if let item=CoachExerciseLibrary.match(exercise.name) {
                        HStack {
                            Label(AresL10n.tr(item.muscle),systemImage:"figure.strengthtraining.traditional")
                            Spacer()
                            Text(AresL10n.tr(item.equipment))
                        }.font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                    }
                    Button {
                        showingAlternatives=true
                    } label: {
                        Label("Replace exercise",systemImage:"arrow.left.arrow.right")
                            .frame(maxWidth:.infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AresPalette.accent)
                    .foregroundStyle(AresPalette.onAccent)
                }.padding(.vertical,8)
            }
            Section("Learn the movement") {
                NavigationLink {
                    CoachExerciseGuideView(exerciseName: exercise.name)
                } label: {
                    Label("Watch demonstration / technique", systemImage: "play.rectangle.fill")
                }
            }
            Section("Exercise details") {
                TextField("Exercise name",text:$exercise.name)
                Stepper("Sets: \(exercise.sets)",value:$exercise.sets,in:1...12)
                TextField("Target reps (e.g. 8–12)",text:$exercise.reps)
                Stepper("Rest: \(exercise.restSeconds)s",value:$exercise.restSeconds,in:0...600,step:15)
            }
        }
        .navigationTitle("Exercise details")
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
            $0.muscle.localizedCaseInsensitiveContains(search) ||
            $0.movement.localizedCaseInsensitiveContains(search)
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Show similar movements only",isOn:$onlyAlternatives)
                    Picker("Available equipment",selection:$equipment) {
                        ForEach(equipmentOptions,id:\.self) {Text(AresL10n.tr($0)).tag($0)}
                    }
                } footer: {
                    Text("AI suggestions need internet. Built-in options work offline.")
                }
                Section {
                    VStack(alignment:.leading,spacing:8) {
                        Label("AI-powered replacements",systemImage:"sparkles")
                            .font(.headline)
                        Picker("Experience",selection:$experience) {
                            ForEach(["Beginner","Intermediate","Advanced"],id:\.self) {Text(AresL10n.tr($0))}
                        }
                        Picker("Goal",selection:$goal) {
                            ForEach(["Build muscle","Lose fat","Strength","General fitness"],id:\.self) {Text(AresL10n.tr($0))}
                        }
                        Button {
                            Task {
                                aiLoading=true;aiError="";aiOptions=[]
                                defer {aiLoading=false}
                                do {
                                    aiOptions=try await CoachAPI.alternatives(
                                        for:currentName,equipment:equipment,
                                        experience:experience,goal:goal)
                                    if aiOptions.isEmpty {aiError="No suggestions returned. Try again."}
                                } catch {aiError=error.localizedDescription}
                            }
                        } label: {
                            HStack {
                                Label(aiLoading ? "Finding alternatives..." : "Regenerate similar exercises",
                                      systemImage:"sparkles")
                                Spacer()
                                if aiLoading {ProgressView()}
                            }
                        }
                        .disabled(aiLoading)
                        .buttonStyle(.borderedProminent)
                        if !aiError.isEmpty {
                            Text(AresL10n.tr(aiError))
                                .font(.caption)
                                .foregroundStyle(AresPalette.label)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }.padding(.vertical,6)
                } header: {Text("Ask AI")}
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
                                        Text(item.name).font(.headline).foregroundStyle(AresPalette.label)
                                        Spacer()
                                        Image(systemName:"arrow.left.arrow.right")
                                    }
                                    Text("\(AresL10n.tr(item.muscle)) · \(AresL10n.tr(item.equipment))")
                                        .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                                    Text(item.reason).font(.subheadline).foregroundStyle(AresPalette.secondaryLabel)
                                }.padding(.vertical,5)
                            }
                        }
                    }
                }
                Section(onlyAlternatives ? "Built-in similar movements" : "Exercise library") {
                    if results.isEmpty {
                        ContentUnavailableView("No matching exercises",
                                               systemImage:"magnifyingglass",
                                               description:Text("Try a different equipment filter, or turn off similar movements."))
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
                                    Text(item.name).font(.headline).foregroundStyle(AresPalette.label)
                                    Text("\(AresL10n.tr(item.muscle)) · \(AresL10n.tr(item.equipment)) · \(AresL10n.tr(item.difficulty))")
                                        .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                                }
                                Spacer()
                                Image(systemName:"arrow.left.arrow.right").foregroundStyle(AresPalette.label)
                            }.padding(.vertical,5)
                        }
                    }
                }
            }
            .searchable(text:$search,prompt:"Search exercises or muscles")
            .task {
                guard !didLoadPreferences else {return}
                didLoadPreferences=true
                experience=initialExperience
                goal=initialGoal
                equipment=initialEquipment
                guard !aiLoading && aiOptions.isEmpty else {return}
                aiLoading=true
                defer {aiLoading=false}
                do {
                    aiOptions=try await CoachAPI.alternatives(
                        for:currentName,equipment:equipment,
                        experience:experience,goal:goal)
                    if aiOptions.isEmpty {aiError="No suggestions returned. Try again."}
                } catch {aiError=error.localizedDescription}
            }
            .navigationTitle("Replace exercise")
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
            Section("Weight personal records") {
                if names.isEmpty {
                    Text("Complete a workout and log weights to see your PRs.")
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                ForEach(names,id:\.self) { name in
                    VStack(alignment:.leading,spacing:4) {
                        Text(name).font(.headline)
                        if let best=store.bestWeight(for:name) {
                            Text("Heaviest logged: \(best.formatted()) kg")
                        }
                        if let estimate=store.bestEstimatedOneRepMax(for:name) {
                            Text("Estimated 1RM: \(estimate.formatted(.number.precision(.fractionLength(1)))) kg")
                                .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                }
            }
            Section("Completed workouts") {
                ForEach(store.sessions) { session in
                    VStack(alignment:.leading,spacing:6) {
                        Text(session.dayName).font(.headline)
                        Text(session.date.formatted(date:.abbreviated,time:.shortened))
                            .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                        ForEach(session.sets) { set in
                            Text("\(set.exerciseName) • set \(set.setNumber): \(set.weight.formatted()) kg × \(set.reps)")
                                .font(.subheadline)
                        }
                    }
                }
            }
        }
        .navigationTitle("Records & history")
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

struct CoachExerciseGuideView: View {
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

    private var tips: [String] {
        ExerciseTechniqueTips.tips(for: match?.slug ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(exerciseName).font(.largeTitle.bold())
                if let videoURL {
                    VideoPlayer(player: video.player)
                        .aspectRatio(16/9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AresPalette.separator, lineWidth: 1))
                        .accessibilityLabel("Animated demonstration of \(match?.title ?? exerciseName)")
                        .onAppear {
                            video.play(videoURL)
                            // Reduce Motion: show it paused; the member can press play.
                            if reduceMotion { video.pause() }
                        }
                        .onDisappear { video.pause() }
                    Group {
                        if let match, match.isClosestMatch {
                            Label(String(format: AresL10n.tr("Showing the closest demonstration: %@"), AresL10n.tr(match.title)),
                                  systemImage: "info.circle")
                        } else {
                            Label("Animated demonstration · plays on a loop", systemImage: "play.circle")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "play.rectangle.on.rectangle")
                            .font(.system(size: 42)).foregroundStyle(AresPalette.secondaryLabel)
                        Text("No demonstration for this exercise yet").font(.headline)
                        Text("Follow the technique tips below.")
                            .font(.subheadline).foregroundStyle(AresPalette.secondaryLabel).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 190)
                    .padding().background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Technique guidance")
                        .font(.headline)
                        .foregroundStyle(AresPalette.label)
                    ForEach(tips, id: \.self) { tip in
                        Label(AresL10n.tr(tip), systemImage: "checkmark.circle")
                    }
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text("For guidance only. Not medical advice.")
                    .font(.footnote).foregroundStyle(AresPalette.secondaryLabel)
            }.padding()
        }
        .navigationTitle("Exercise guide")
        .navigationBarTitleDisplayMode(.inline)
        .tint(AresPalette.accent)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
    }
}
