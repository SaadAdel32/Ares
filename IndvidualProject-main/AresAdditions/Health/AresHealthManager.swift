import Foundation
import Combine
import UIKit
import UserNotifications
import WidgetKit
@preconcurrency import HealthKit

// MARK: - Apple Health connection (Sprint 2 – Feature 11)
//
// Ares only READS from Apple Health and never writes samples. Health data stays
// on the iPhone unless the member shares it: in a post, a group challenge or the
// weekly steps ranking (step totals only). The member connects from the Home card, the More menu
// or the Activity Summary screen, and can disconnect inside Ares at any time.
//
// Privacy note: iOS does not tell an app whether read access was refused. If a
// member taps "Don't Allow", queries simply return no data. Ares therefore treats
// "connected but no data" as a normal state and explains how to turn access on.

@MainActor
final class AresHealthManager: ObservableObject {

    static let shared = AresHealthManager()

    enum ConnectionState: Equatable {
        /// HealthKit does not exist on this device (for example iPad or Mac).
        case unavailable
        /// The member has not connected Apple Health, or disconnected inside Ares.
        case notConnected
        /// The member connected; data may still be empty if access was refused.
        case connected
    }

    @Published private(set) var state: ConnectionState
    @Published private(set) var summary: AresHealthSummary?
    @Published private(set) var isLoading = false
    @Published private(set) var isRequestingAccess = false
    @Published var errorMessage: String?
    /// Information to show in place (not an error), such as iOS skipping its
    /// permission screen because it was already answered.
    @Published var permissionNotice: String?

    /// Daily step goal, saved on this device.
    @Published var stepGoal: Int {
        didSet {
            // Assigning inside didSet does not call didSet again, so save `clamped` directly.
            let clamped = AresActivityMath.clampedStepGoal(stepGoal)
            if clamped != stepGoal { stepGoal = clamped }
            UserDefaults.standard.set(clamped, forKey: Keys.stepGoal)
            // Sprint 4: the widget shows the goal too.
            updateWidget()
            // Streak badges depend on the goal.
            if state == .connected, !badgeProgress.isEmpty {
                Task { await refreshBadges() }
            }
        }
    }

    private enum Keys {
        static let connected = "ares.health.connected"
        static let stepGoal = "ares.health.stepGoal"
        static let history = "ares.health.history"
        static let homeMetrics = "ares.health.homeMetrics"
        static let earnedBadges = "ares.health.earnedBadges"
    }

    // MARK: Sprint 3 state

    /// True while HealthKit observers are running, so new steps, energy,
    /// exercise, distance or workouts refresh the Home card on their own.
    @Published private(set) var isLive = false
    /// When the last automatic (observer) refresh finished.
    @Published private(set) var lastLiveUpdate: Date?

    /// Metrics shown on the Home dashboard card, chosen by the member.
    @Published var homeMetrics: [AresHomeMetric] = AresHomeMetric.defaults {
        didSet { UserDefaults.standard.set(AresHomeMetric.encode(homeMetrics), forKey: Keys.homeMetrics) }
    }

    /// Step badge progress for the Achievements tab. Empty until loaded.
    @Published private(set) var badgeProgress: [AresBadgeProgress] = []
    @Published private(set) var isLoadingBadges = false

    /// Names of the devices and apps that recorded steps or workouts this week
    /// (for example "Tariq's iPhone" and "Tariq's Apple Watch").
    @Published private(set) var dataSources: [String] = []

    private var observerQueries: [HKObserverQuery] = []
    private var pendingLiveRefresh: Task<Void, Never>?

    /// Data types whose changes should update Ares straight away.
    private static let observedTypes: [HKSampleType] = [
        HKQuantityType(.stepCount),
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.appleExerciseTime),
        HKQuantityType(.distanceWalkingRunning),
        HKObjectType.workoutType()
    ]

    /// How far back Ares may read, chosen on the Connect screen. Nil until the
    /// member chooses; connecting is not possible without a choice.
    @Published var historyAccess: AresHealthHistoryAccess? {
        didSet {
            UserDefaults.standard.set(historyAccess?.rawValue, forKey: Keys.history)
            if oldValue != historyAccess, state == .connected {
                Task { await refresh(force: true) }
            }
        }
    }

    /// Share choices allowed by the history setting ("All" only with full history).
    var availableSharePeriods: [AresSharePeriod] {
        AresActivityMath.sharePeriods(for: historyAccess)
    }

    /// The earliest date Ares may read from Apple Health right now.
    private func readStart(store: HKHealthStore, now: Date) -> Date {
        AresActivityMath.readStart(
            for: historyAccess ?? .last30Days,
            now: now,
            earliest: store.earliestPermittedSampleDate()
        )
    }

    private let store: HKHealthStore?
    private var lastRefresh: Date?
    private var refreshTask: Task<Void, Never>?

    /// The Health data types Ares asks to read. Nothing is requested for writing.
    static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.stepCount),
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.appleExerciseTime),
        HKQuantityType(.distanceWalkingRunning),
        HKQuantityType(.restingHeartRate),
        HKObjectType.workoutType()
    ]

    private init() {
        let available = HKHealthStore.isHealthDataAvailable()
        store = available ? HKHealthStore() : nil

        let savedGoal = UserDefaults.standard.integer(forKey: Keys.stepGoal)
        stepGoal = savedGoal == 0
            ? AresActivityMath.defaultStepGoal
            : AresActivityMath.clampedStepGoal(savedGoal)

        if !available {
            state = .unavailable
        } else if UserDefaults.standard.bool(forKey: Keys.connected) {
            state = .connected
        } else {
            state = .notConnected
        }

        // Loaded last: every stored property must be set before this assignment.
        historyAccess = UserDefaults.standard.string(forKey: Keys.history)
            .flatMap(AresHealthHistoryAccess.init(rawValue:))
        homeMetrics = AresHomeMetric.decode(UserDefaults.standard.string(forKey: Keys.homeMetrics))

        // Start observing as soon as Ares launches, including when iOS wakes it
        // in the background to deliver new Health data.
        if state == .connected {
            startLiveUpdates()
        }
    }

    // MARK: Connecting

    /// Shows the iOS Health permission sheet (first time only), then loads data.
    /// Whatever the member chooses, Ares keeps working: refused categories just
    /// show as empty.
    func connect() async {
        guard let store else {
            state = .unavailable
            return
        }
        guard historyAccess != nil else {
            errorMessage = AresL10n.tr("Choose how much Health history Ares can read first.")
            return
        }
        isRequestingAccess = true
        defer { isRequestingAccess = false }

        // iOS shows its Health permission screen only while the question is
        // unanswered for this app. Check first, so Ares can explain when iOS
        // skips the screen instead of appearing to do nothing.
        let status: HKAuthorizationRequestStatus
        do {
            status = try await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes)
        } catch {
            print("Ares Health: could not check the permission status: \(error)")
            status = .unknown
        }
        print("Ares Health: permission status before asking = \(status.rawValue) (1 = will show screen, 2 = already answered)")

        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
        } catch {
            // Most often: the HealthKit capability is missing from the build.
            print("Ares Health: requestAuthorization failed: \(error)")
            errorMessage = AresL10n.tr("Apple Health could not be connected.") + " " + error.localizedDescription
            return
        }

        UserDefaults.standard.set(true, forKey: Keys.connected)
        state = .connected
        startLiveUpdates()
        if status == .unnecessary {
            permissionNotice = AresL10n.tr("iOS only asks once. Change access in Health › your profile › Apps › Ares.")
        }
        await refresh(force: true)
    }

    /// Stops Ares reading Health data. iOS permissions are not changed; the
    /// member can remove them in Settings › Health › Data Access & Devices.
    func disconnect() {
        stopLiveUpdates()
        refreshTask?.cancel()
        badgeProgress = []
        dataSources = []
        UserDefaults.standard.set(false, forKey: Keys.connected)
        // The member chooses the history window again next time they connect.
        historyAccess = nil
        permissionNotice = nil
        summary = nil
        lastRefresh = nil
        state = store == nil ? .unavailable : .notConnected
        // Sprint 4: the widget asks the member to connect again.
        updateWidget()
    }

    // MARK: Loading

    /// Refreshes activity, at most once every 60 seconds unless `force` is true.
    func refresh(force: Bool = false) async {
        guard state == .connected, let store else { return }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 60, summary != nil {
            return
        }
        if let refreshTask {
            // A refresh is already running; wait for it instead of starting another.
            await refreshTask.value
            return
        }

        let task = Task { await load(from: store) }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    private func load(from store: HKHealthStore) async {
        isLoading = true
        defer { isLoading = false }

        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        guard let weekStart = calendar.date(byAdding: .day, value: -6, to: startOfToday) else { return }

        // Each metric is loaded separately so one refused category (or a type
        // with no samples) never hides the others.
        let steps = await dailySums(.stepCount, unit: .count(), from: weekStart, to: now, store: store)
        let energy = await dailySums(.activeEnergyBurned, unit: .kilocalorie(), from: weekStart, to: now, store: store)
        let exercise = await dailySums(.appleExerciseTime, unit: .minute(), from: weekStart, to: now, store: store)
        let distance = await dailySums(.distanceWalkingRunning, unit: .meterUnit(with: .kilo), from: weekStart, to: now, store: store)
        let workouts = await recentWorkouts(since: weekStart, store: store)
        let restingHR = await latestRestingHeartRate(since: readStart(store: store, now: now), store: store)
        let sources = await sourceNames(since: weekStart, store: store)

        guard !Task.isCancelled, state == .connected else { return }

        var days: [AresDailyActivity] = []
        for offset in 0..<7 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: weekStart) else { continue }
            days.append(AresDailyActivity(
                date: date,
                steps: Int((steps[date] ?? 0).rounded()),
                activeEnergy: energy[date] ?? 0,
                exerciseMinutes: exercise[date] ?? 0,
                distanceKm: distance[date] ?? 0
            ))
        }

        summary = AresHealthSummary(
            week: AresActivityMath.filledWeek(from: days, endingOn: now),
            workouts: workouts,
            restingHeartRate: restingHR,
            updatedAt: now
        )
        dataSources = sources
        lastRefresh = now

        // Sprint 4: pass today's steps to the Home Screen widget, and send the
        // "almost at your goal" reminder if it is due.
        updateWidget()
        if let today = summary?.today {
            AresGoalReminder.shared.check(steps: today.steps, goal: stepGoal, now: now)
        }
        // iOS woke Ares for new steps: also look for new Community activity.
        if UIApplication.shared.applicationState == .background {
            await AresCommunityNotifier.shared.checkInBackground()
        }
    }

    /// Steps between two dates, for group challenges and the weekly ranking.
    /// Nil when Apple Health isn't connected.
    func steps(from start: Date, to end: Date) async -> Int? {
        guard state == .connected, let store else { return nil }
        let from = max(Calendar.current.startOfDay(for: start), readStart(store: store, now: Date()))
        guard from < end else { return 0 }
        let days = await dailySums(.stepCount, unit: .count(), from: from, to: end, store: store)
        return Int(days.values.reduce(0, +).rounded())
    }

    // MARK: Sprint 4 – widget

    /// Saves today's steps, goal and streak where the Home Screen widget can read them.
    private func updateWidget() {
        let week = summary?.week ?? []
        AresWidgetBridge.update(
            connected: state == .connected,
            steps: summary?.today.steps ?? 0,
            goal: stepGoal,
            streak: AresActivityMath.streak(in: week, goal: stepGoal),
            dataDate: summary?.updatedAt
        )
    }

    // MARK: Sprint 4 – weekly summary

    /// The last 7 days compared with the 7 days before. Never reads before the
    /// member's history window; if the 7 days before fall outside it, the
    /// summary has no comparison.
    func loadWeeklySummary() async -> AresWeeklySummary? {
        guard state == .connected, let store else { return nil }
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        guard let weekStart = calendar.date(byAdding: .day, value: -6, to: startOfToday),
              let previousStart = calendar.date(byAdding: .day, value: -13, to: startOfToday) else { return nil }
        let allowedStart = readStart(store: store, now: now)
        let start = max(previousStart, allowedStart)

        let steps = await dailySums(.stepCount, unit: .count(), from: start, to: now, store: store)
        let energy = await dailySums(.activeEnergyBurned, unit: .kilocalorie(), from: start, to: now, store: store)
        let exercise = await dailySums(.appleExerciseTime, unit: .minute(), from: start, to: now, store: store)
        let distance = await dailySums(.distanceWalkingRunning, unit: .meterUnit(with: .kilo), from: start, to: now, store: store)
        let workouts = await workoutCount(since: max(weekStart, allowedStart), store: store)

        var days: [AresDailyActivity] = []
        var date = start
        while date <= startOfToday {
            days.append(AresDailyActivity(
                date: date,
                steps: Int((steps[date] ?? 0).rounded()),
                activeEnergy: energy[date] ?? 0,
                exerciseMinutes: exercise[date] ?? 0,
                distanceKm: distance[date] ?? 0
            ))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        return AresActivityMath.weeklySummary(
            days: days,
            workouts: workouts,
            now: now,
            comparisonAvailable: allowedStart <= previousStart
        )
    }

    /// Daily totals for one cumulative quantity, keyed by start of day.
    /// Uses HealthKit statistics so steps from iPhone and Apple Watch are not double counted.
    private func dailySums(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        from start: Date,
        to end: Date,
        store: HKHealthStore
    ) async -> [Date: Double] {
        let type = HKQuantityType(identifier)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: HKSamplePredicate.quantitySample(type: type, predicate: predicate),
            options: .cumulativeSum,
            anchorDate: start,
            intervalComponents: DateComponents(day: 1)
        )
        do {
            let collection = try await descriptor.result(for: store)
            var values: [Date: Double] = [:]
            for statistics in collection.statistics() {
                if let sum = statistics.sumQuantity() {
                    values[Calendar.current.startOfDay(for: statistics.startDate)] = sum.doubleValue(for: unit)
                }
            }
            return values
        } catch {
            // No data or no permission for this type: show it as zero.
            return [:]
        }
    }

    private func recentWorkouts(since start: Date, store: HKHealthStore) async -> [AresWorkoutSummary] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: [])
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 5
        )
        do {
            let workouts = try await descriptor.result(for: store)
            return workouts.map { workout in
                let kind = AresWorkoutKind(workout.workoutActivityType)
                let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
                    .sumQuantity()?.doubleValue(for: .kilocalorie())
                let distance = workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?
                    .sumQuantity()?.doubleValue(for: .meterUnit(with: .kilo))
                return AresWorkoutSummary(
                    id: workout.uuid,
                    name: kind.name,
                    symbolName: kind.symbol,
                    start: workout.startDate,
                    duration: workout.duration,
                    activeEnergy: energy,
                    distanceKm: distance
                )
            }
        } catch {
            return []
        }
    }

    private func latestRestingHeartRate(since start: Date, store: HKHealthStore) async -> Double? {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: [])
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.restingHeartRate), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )
        do {
            let samples = try await descriptor.result(for: store)
            return samples.first?.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        } catch {
            return nil
        }
    }

    // MARK: Sprint 3 – live updates

    /// Starts HealthKit observers for steps, energy, exercise, distance and
    /// workouts. When any of them changes (for example the iPhone or Apple
    /// Watch records new steps), Ares refreshes after a short pause so a burst
    /// of samples causes one refresh, not dozens. Background delivery lets
    /// iOS wake Ares to update even when it is not open.
    func startLiveUpdates() {
        guard state == .connected, let store, observerQueries.isEmpty else { return }
        for type in Self.observedTypes {
            let query = Self.makeObserver(for: type)
            store.execute(query)
            observerQueries.append(query)
        }
        isLive = true

        Task {
            for type in Self.observedTypes {
                do {
                    try await store.enableBackgroundDelivery(for: type, frequency: .immediate)
                } catch {
                    // Not fatal: live updates still work while Ares is open.
                    print("Ares Health: background delivery for \(type.identifier) is off: \(error.localizedDescription)")
                }
            }
        }
    }

    func stopLiveUpdates() {
        pendingLiveRefresh?.cancel()
        pendingLiveRefresh = nil
        guard let store else { return }
        observerQueries.forEach { store.stop($0) }
        observerQueries = []
        isLive = false
        Task { try? await store.disableAllBackgroundDelivery() }
    }

    /// Built outside the main actor: HealthKit calls the handler on its own queue.
    nonisolated private static func makeObserver(for type: HKSampleType) -> HKObserverQuery {
        HKObserverQuery(sampleType: type, predicate: nil) { _, completionHandler, error in
            if error == nil {
                Task { @MainActor in
                    AresHealthManager.shared.scheduleLiveRefresh()
                }
            }
            // Tell HealthKit the update was received so it keeps delivering.
            completionHandler()
        }
    }

    private func scheduleLiveRefresh() {
        pendingLiveRefresh?.cancel()
        pendingLiveRefresh = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, state == .connected else { return }
            await refresh(force: true)
            if !badgeProgress.isEmpty {
                await refreshBadges()
            }
            lastLiveUpdate = Date()
        }
    }

    // MARK: Sprint 3 – data sources (iPhone, Apple Watch, other apps)

    private func sourceNames(since start: Date, store: HKHealthStore) async -> [String] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: [])
        var names = Set<String>()
        let steps = HKSourceQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: predicate)
        )
        if let sources = try? await steps.result(for: store) {
            sources.forEach { names.insert($0.name) }
        }
        let workouts = HKSourceQueryDescriptor(predicate: .workout(predicate))
        if let sources = try? await workouts.result(for: store) {
            sources.forEach { names.insert($0.name) }
        }
        return names.sorted()
    }

    // MARK: Sprint 3 – step badges

    /// Recomputes badge progress from the member's step history (the last 30
    /// days, or everything if they allowed all of their history). Badges stay
    /// earned once reached, even after those days leave the history window.
    func refreshBadges() async {
        guard state == .connected else {
            badgeProgress = []
            return
        }
        isLoadingBadges = true
        defer { isLoadingBadges = false }

        let period: AresSharePeriod = historyAccess == .all ? .allTime : .month
        guard let activity = await loadActivity(for: period) else { return }

        let earned = savedEarnedBadges()
        let progress = AresBadgeMath.progress(
            days: activity.days,
            goal: stepGoal,
            alreadyEarned: earned,
            now: Date()
        )
        var updated = earned
        for item in progress {
            if let date = item.earnedOn, updated[item.badge.rawValue] == nil {
                updated[item.badge.rawValue] = date
            }
        }
        if updated != earned {
            UserDefaults.standard.set(updated.mapValues { $0.timeIntervalSince1970 }, forKey: Keys.earnedBadges)
        }
        badgeProgress = progress
    }

    private func savedEarnedBadges() -> [String: Date] {
        let raw = UserDefaults.standard.dictionary(forKey: Keys.earnedBadges) as? [String: Double] ?? [:]
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    // MARK: Sprint 3 – monthly challenge totals

    /// Steps, distance and workouts so far this calendar month, used to fill in
    /// the Achievements monthly challenge form. Never reads before the
    /// member's history window.
    func monthToDateTotals() async -> AresMonthTotals? {
        guard state == .connected, let store else { return nil }
        let calendar = Calendar.current
        let now = Date()
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? calendar.startOfDay(for: now)
        let start = max(monthStart, readStart(store: store, now: now))

        let steps = await dailySums(.stepCount, unit: .count(), from: start, to: now, store: store)
        let distance = await dailySums(.distanceWalkingRunning, unit: .meterUnit(with: .kilo), from: start, to: now, store: store)
        let workouts = await workoutCount(since: start, store: store)
        return AresMonthTotals(
            steps: Int(steps.values.reduce(0, +).rounded()),
            distanceKm: distance.values.reduce(0, +),
            workouts: workouts
        )
    }

    // MARK: Sharing periods

    /// Loads day-by-day activity for the period a member chose to share
    /// (7 days, 30 days or everything Apple Health allows Ares to read).
    func loadActivity(for period: AresSharePeriod) async -> AresPeriodActivity? {
        guard state == .connected, let store else { return nil }
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        var start: Date
        switch period {
        case .today:
            start = startOfToday
        case .week:
            start = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
        case .month:
            start = calendar.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday
        case .allTime:
            start = readStart(store: store, now: now)
        }
        // Never read before the history window the member allowed.
        start = max(start, readStart(store: store, now: now))

        let steps = await dailySums(.stepCount, unit: .count(), from: start, to: now, store: store)
        let energy = await dailySums(.activeEnergyBurned, unit: .kilocalorie(), from: start, to: now, store: store)
        let exercise = await dailySums(.appleExerciseTime, unit: .minute(), from: start, to: now, store: store)
        let distance = await dailySums(.distanceWalkingRunning, unit: .meterUnit(with: .kilo), from: start, to: now, store: store)
        let workouts = await workoutCount(since: start, store: store)

        var days: [AresDailyActivity] = []
        var date = start
        while date <= startOfToday {
            days.append(AresDailyActivity(
                date: date,
                steps: Int((steps[date] ?? 0).rounded()),
                activeEnergy: energy[date] ?? 0,
                exerciseMinutes: exercise[date] ?? 0,
                distanceKm: distance[date] ?? 0
            ))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        return AresPeriodActivity(period: period, days: days, workouts: workouts)
    }

    private func workoutCount(since start: Date, store: HKHealthStore) async -> Int {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: [])
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: nil
        )
        do {
            return try await descriptor.result(for: store).count
        } catch {
            return 0
        }
    }
}

// MARK: - Workout names and symbols

private struct AresWorkoutKind {
    let name: String
    let symbol: String

    init(_ type: HKWorkoutActivityType) {
        switch type {
        case .running: name = "Running"; symbol = "figure.run"
        case .walking: name = "Walking"; symbol = "figure.walk"
        case .cycling: name = "Cycling"; symbol = "figure.outdoor.cycle"
        case .swimming: name = "Swimming"; symbol = "figure.pool.swim"
        case .hiking: name = "Hiking"; symbol = "figure.hiking"
        case .yoga: name = "Yoga"; symbol = "figure.yoga"
        case .traditionalStrengthTraining, .functionalStrengthTraining:
            name = "Strength Training"; symbol = "figure.strengthtraining.traditional"
        case .highIntensityIntervalTraining: name = "HIIT"; symbol = "figure.highintensity.intervaltraining"
        case .coreTraining: name = "Core Training"; symbol = "figure.core.training"
        case .elliptical: name = "Elliptical"; symbol = "figure.elliptical"
        case .rowing: name = "Rowing"; symbol = "figure.rower"
        case .stairClimbing, .stairs: name = "Stairs"; symbol = "figure.stairs"
        case .cardioDance, .socialDance: name = "Dance"; symbol = "figure.dance"
        case .cooldown, .flexibility: name = "Flexibility"; symbol = "figure.flexibility"
        case .soccer: name = "Football"; symbol = "figure.soccer"
        case .basketball: name = "Basketball"; symbol = "figure.basketball"
        case .tennis: name = "Tennis"; symbol = "figure.tennis"
        case .boxing, .kickboxing: name = "Boxing"; symbol = "figure.boxing"
        case .pilates: name = "Pilates"; symbol = "figure.pilates"
        case .mixedCardio: name = "Cardio"; symbol = "figure.mixed.cardio"
        default: name = "Workout"; symbol = "figure.mixed.cardio"
        }
    }
}

// MARK: - Home Screen widget bridge (Sprint 4 – Feature 11)
//
// The widget can't read Apple Health itself, so Ares saves a small snapshot
// (today's steps, the step goal and the streak) in the App Group that the app
// and the widget share. Only these numbers are shared; nothing leaves the
// iPhone. The keys must match AresWidget/AresStepsWidget.swift.

enum AresWidgetBridge {
    static let appGroup = "group.polytechnic.IndvidualProject-main"
    static let widgetKind = "AresStepsWidget"

    private enum Keys {
        static let connected = "widget.connected"
        static let steps = "widget.steps"
        static let goal = "widget.goal"
        static let streak = "widget.streak"
        static let day = "widget.day"
        static let language = "widget.language"
    }

    /// When the widget was last asked to reload while Ares was in the background.
    private static var lastBackgroundReload: Date?

    /// Saves the snapshot and asks the widget to redraw when something changed.
    /// `dataDate` is when the Health data was read; nil means no data was read
    /// yet, so the saved step count is kept (only the goal or connection changes).
    static func update(connected: Bool, steps: Int, goal: Int, streak: Int, dataDate: Date?) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return }
        let now = Date()

        let oldConnected = defaults.bool(forKey: Keys.connected)
        let oldSteps = defaults.integer(forKey: Keys.steps)
        let oldGoal = defaults.integer(forKey: Keys.goal)
        let oldStreak = defaults.integer(forKey: Keys.streak)
        let oldDay = defaults.object(forKey: Keys.day) as? Date
        let oldLanguage = defaults.string(forKey: Keys.language)

        let language = AppLanguage.stored.resolvedCode
        defaults.set(connected, forKey: Keys.connected)
        defaults.set(goal, forKey: Keys.goal)
        defaults.set(language, forKey: Keys.language)
        if !connected {
            defaults.set(0, forKey: Keys.steps)
            defaults.set(0, forKey: Keys.streak)
            defaults.removeObject(forKey: Keys.day)
        } else if let dataDate {
            defaults.set(steps, forKey: Keys.steps)
            defaults.set(streak, forKey: Keys.streak)
            defaults.set(Calendar.current.startOfDay(for: dataDate), forKey: Keys.day)
        }

        let newSteps = defaults.integer(forKey: Keys.steps)
        let newStreak = defaults.integer(forKey: Keys.streak)
        let newDay = defaults.object(forKey: Keys.day) as? Date
        let settingsChanged = oldConnected != connected || oldGoal != goal
            || oldDay != newDay || oldLanguage != language
        let numbersChanged = oldSteps != newSteps || oldStreak != newStreak
        guard settingsChanged || numbersChanged else { return }

        // iOS limits how often a widget can reload. While Ares is open there is
        // no limit; in the background (Health waking Ares for new steps) step
        // changes reload at most every 15 minutes. The widget also re-reads
        // the snapshot by itself every 30 minutes.
        let isForeground = UIApplication.shared.applicationState == .active
        let reloadIsDue = lastBackgroundReload.map { now.timeIntervalSince($0) >= 15 * 60 } ?? true
        if settingsChanged || isForeground || reloadIsDue {
            WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
            if !isForeground { lastBackgroundReload = now }
        }
    }
}

// MARK: - Step goal reminder (Sprint 4 – Feature 11)
//
// When the member turns it on, Ares sends one notification a day once their
// steps reach 80% of the daily goal, between 8 AM and 10 PM, if the goal
// isn't reached yet. It runs after every Apple Health refresh, including when
// iOS wakes Ares in the background to deliver new steps. The notification is
// created on the iPhone; nothing is sent to a server.

@MainActor
final class AresGoalReminder: ObservableObject {

    static let shared = AresGoalReminder()

    private enum Keys {
        static let enabled = "ares.health.goalReminder.enabled"
        static let lastReminder = "ares.health.goalReminder.last"
    }

    private static let notificationID = "ares.goalReminder"

    /// The member's choice in Activity › Step goal reminder.
    @Published private(set) var isEnabled: Bool
    /// True when notifications for Ares are turned off in iOS Settings.
    @Published private(set) var isBlockedInSettings = false
    @Published private(set) var isAskingPermission = false

    private init() {
        isEnabled = UserDefaults.standard.bool(forKey: Keys.enabled)
    }

    /// Turns the reminder on (asking iOS for permission the first time) or off.
    func setEnabled(_ enabled: Bool) async {
        let center = UNUserNotificationCenter.current()
        guard enabled else {
            isEnabled = false
            UserDefaults.standard.set(false, forKey: Keys.enabled)
            center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
            center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
            return
        }

        isAskingPermission = true
        defer { isAskingPermission = false }
        // Shows the iOS permission alert only the first time.
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        isBlockedInSettings = !granted
        isEnabled = granted
        UserDefaults.standard.set(granted, forKey: Keys.enabled)
    }

    /// Re-checks iOS Settings (the member may have changed them while Ares was closed).
    func refreshPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        isBlockedInSettings = settings.authorizationStatus == .denied
    }

    /// Called after each Health refresh with today's steps.
    func check(steps: Int, goal: Int, now: Date = Date()) {
        guard isEnabled else { return }
        let last = UserDefaults.standard.object(forKey: Keys.lastReminder) as? Date
        guard AresGoalReminderMath.shouldRemind(steps: steps, goal: goal, now: now, lastReminder: last) else { return }

        // Saved before sending, so two refreshes close together send one reminder.
        UserDefaults.standard.set(now, forKey: Keys.lastReminder)

        let remaining = AresGoalReminderMath.remainingSteps(steps: steps, goal: goal)
        let content = UNMutableNotificationContent()
        content.title = AresL10n.tr("Almost there!")
        content.body = String(format: AresL10n.tr("Only %@ steps to go to reach your %@-step goal today."),
                              remaining.formatted(), goal.formatted())
        content.sound = .default

        let request = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil)
        Task {
            do {
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                print("Ares: step goal reminder was not shown: \(error.localizedDescription)")
            }
        }
    }
}

/// Shows Ares notifications as banners even while Ares is open (iOS hides
/// them by default when the app is in the foreground).
final class AresNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AresNotificationDelegate()

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    /// Opens what a tapped notification is about.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let isCommunity = response.notification.request.identifier.hasPrefix("community_")
        Task { @MainActor in
            if isCommunity {
                AresRouter.shared.showingCommunityActivity = true
            } else {
                AresRouter.shared.showingSteps = true
            }
        }
        completionHandler()
    }
}

/// Screens that are opened from outside the app: a tapped notification or widget.
@MainActor
final class AresRouter: ObservableObject {
    static let shared = AresRouter()

    @Published var showingCommunityActivity = false
    @Published var showingSteps = false
}
