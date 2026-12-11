import Foundation
import Combine
@preconcurrency import HealthKit

// MARK: - Apple Health connection (Sprint 2 – Feature 11)
//
// Ares only READS from Apple Health. It never writes samples and never uploads
// Health data to Firebase. The member connects from the Home card, the More menu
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

    /// Daily step goal, saved on this device.
    @Published var stepGoal: Int {
        didSet {
            // Assigning inside didSet does not call didSet again, so save `clamped` directly.
            let clamped = AresActivityMath.clampedStepGoal(stepGoal)
            if clamped != stepGoal { stepGoal = clamped }
            UserDefaults.standard.set(clamped, forKey: Keys.stepGoal)
        }
    }

    private enum Keys {
        static let connected = "ares.health.connected"
        static let stepGoal = "ares.health.stepGoal"
        static let history = "ares.health.history"
    }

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
        if status == .unnecessary {
            errorMessage = AresL10n.tr("iOS only shows the Health permission screen once for each app, and it has already been answered for Ares, so it didn't appear again. To change which data Ares can read, open the Health app, tap your profile picture, then Apps › Ares.")
        }
        await refresh(force: true)
    }

    /// Stops Ares reading Health data. iOS permissions are not changed; the
    /// member can remove them in Settings › Health › Data Access & Devices.
    func disconnect() {
        refreshTask?.cancel()
        UserDefaults.standard.set(false, forKey: Keys.connected)
        // The member chooses the history window again next time they connect.
        historyAccess = nil
        summary = nil
        lastRefresh = nil
        state = store == nil ? .unavailable : .notConnected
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
        lastRefresh = now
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
