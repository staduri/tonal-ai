import Foundation
import HealthKit
import LilacCore

/// Read-only. iOS never says whether the user allowed a read, only that nothing came back.
final class HealthService: @unchecked Sendable {
    static let shared = HealthService()
    let store = HKHealthStore()
    @MainActor private var observing: Set<String> = []

    struct Snapshot: Sendable {
        var weight: [BodyPoint] = []
        var bodyFat: [BodyPoint] = []
        var leanMass: [BodyPoint] = []
        var steps: Int?
        var sleepHours: Double?
        var restingHeartRate: Int?
        var workouts: [RecordedWorkout] = []
        /// Apple Health answered at least once. It refuses while the phone is locked.
        var answered = false
    }

    let types: Set<HKObjectType> = [
        HKQuantityType(.bodyMass), HKQuantityType(.bodyFatPercentage), HKQuantityType(.leanBodyMass), HKQuantityType(.stepCount),
        HKQuantityType(.restingHeartRate), HKCategoryType(.sleepAnalysis), HKWorkoutType.workoutType(),
        HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming),
        HKQuantityType(.heartRateVariabilitySDNN), HKQuantityType(.appleExerciseTime), HKQuantityType(.vo2Max),
    ]

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Only for filling in "About you". Kept apart from `types` so Trends doesn't ask again on their account.
    private let aboutTypes: Set<HKObjectType> = [HKQuantityType(.height), HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex)]

    func connect() async throws { try await store.requestAuthorization(toShare: [], read: types.union(aboutTypes)) }

    /// Asks for whatever this phone wasn't asked about yet, and starts listening for new readings.
    @MainActor
    func setUp() async throws {
        try await connect()
        UserDefaults.standard.set(true, forKey: "health.asked")
        AppDelegate.watchHealth()
    }

    /// What Apple Health knows for the setup screens. In memory only: height, sex and birth year are saved once the person
    /// confirms them, weight and averages never.
    struct About: Sendable {
        var heightCm: Double?
        var weight: BodyPoint?
        var sex: Sex?
        var birthYear: Int?
        var averages = ActivityAverages()
    }

    func about(today: DayKey) async -> About {
        async let height = latest(.height, .meterUnit(with: .centi))
        async let weight = latest(.bodyMass, .gramUnit(with: .kilo))
        async let averages = averages(before: today)
        let sex: Sex? = switch try? store.biologicalSex().biologicalSex {
        case .male: .male
        case .female: .female
        default: nil
        }
        return await About(heightCm: height?.value, weight: weight, sex: sex, birthYear: (try? store.dateOfBirthComponents())?.year, averages: averages)
    }

    private func latest(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit) async -> BodyPoint? {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id))], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
        return (try? await query.result(for: store))?.first.map { BodyPoint(day: DayKey($0.startDate), value: ($0.quantity.doubleValue(for: unit) * 10).rounded() / 10) }
    }

    /// The last 30 full days.
    func averages(before today: DayKey) async -> ActivityAverages {
        async let steps = totals(.stepCount, .count(), .cumulativeSum, before: today)
        async let exercise = totals(.appleExerciseTime, .minute(), .cumulativeSum, before: today)
        async let resting = totals(.restingHeartRate, .count().unitDivided(by: .minute()), .discreteAverage, before: today)
        return await ActivityAverages(steps: steps, exercise: exercise, wornOn: Set(resting.map(\.day)))
    }

    /// Apple Health's own daily numbers, which count an iPhone and a Watch once.
    private func totals(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ options: HKStatisticsOptions, before today: DayKey) async -> [BodyPoint] {
        let start = today.adding(-30).date()
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: start, end: today.date(), options: .strictStartDate)),
            options: options, anchorDate: start, intervalComponents: DateComponents(day: 1))
        return ((try? await query.result(for: store))?.statistics() ?? []).compactMap { s in
            (options == .cumulativeSum ? s.sumQuantity() : s.averageQuantity()).map { BodyPoint(day: DayKey(s.startDate), value: $0.doubleValue(for: unit)) }
        }
    }

    /// A query that fails, for example while the phone is locked, keeps the earlier answer instead of looking empty.
    func snapshot(from firstDay: DayKey, today: DayKey, keeping old: Snapshot) async -> Snapshot {
        async let weight = try? daily(.bodyMass, .gramUnit(with: .kilo))
        async let fat = try? daily(.bodyFatPercentage, .percent(), scale: 100)
        async let lean = try? daily(.leanBodyMass, .gramUnit(with: .kilo))
        async let steps = steps(on: today)
        async let sleep = sleep(before: today)
        async let resting = try? daily(.restingHeartRate, .count().unitDivided(by: .minute()), days: 14)
        async let workouts = try? workouts(from: firstDay.date())
        let weighed = await weight
        return await Snapshot(weight: weighed ?? old.weight, bodyFat: fat ?? old.bodyFat, leanMass: lean ?? old.leanMass, steps: steps, sleepHours: sleep,
                              restingHeartRate: resting?.last.map { Int($0.value.rounded()) }, workouts: workouts ?? old.workouts, answered: old.answered || weighed != nil)
    }

    /// The last reading of each day, oldest first.
    private func daily(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, scale: Double = 1, days: Double = 1100) async throws -> [BodyPoint] {
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: .now.addingTimeInterval(-days * 86_400), end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        var last: [DayKey: Double] = [:]
        for s in try await query.result(for: store) { last[DayKey(s.startDate)] = s.quantity.doubleValue(for: unit) * scale }
        return last.map { BodyPoint(day: $0.key, value: $0.value) }.sorted { $0.day < $1.day }
    }

    private func steps(on day: DayKey) async -> Int? {
        let query = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: HKQuery.predicateForSamples(withStart: day.date(), end: day.adding(1).date())),
            options: .cumulativeSum)
        return (try? await query.result(for: store))??.sumQuantity().map { Int($0.doubleValue(for: .count())) }
    }

    /// Time asleep between yesterday 18:00 and today noon. Overlapping sources count once.
    private func sleep(before day: DayKey) async -> Double? {
        let query = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: day.adding(-1).date(minute: 18 * 60), end: day.date(minute: 12 * 60)))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        var total = 0.0, covered = Date.distantPast
        for s in (try? await query.result(for: store)) ?? [] where asleep.contains(s.value) {
            let from = max(s.startDate, covered)
            if s.endDate > from {
                total += s.endDate.timeIntervalSince(from)
                covered = s.endDate
            }
        }
        return total > 0 ? total / 3600 : nil
    }

    func workouts(from start: Date, to end: Date? = nil) async throws -> [RecordedWorkout] {
        let query = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: end))], sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).compactMap { w in
            guard let (kind, name) = w.workoutActivityType.lilacKind else { return nil }
            return RecordedWorkout(
                id: w.uuid.uuidString, kind: kind, start: w.startDate, end: w.endDate,
                kcal: w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()).rounded(),
                km: kind.distanceType.flatMap { w.statistics(for: HKQuantityType($0))?.sumQuantity() }.map { ($0.doubleValue(for: .meterUnit(with: .kilo)) * 100).rounded() / 100 },
                fromTonal: w.sourceRevision.source.bundleIdentifier.lowercased().contains("tonal"), name: name)
        }
    }

    /// Lets a finished workout or weigh-in clear its reminder without opening the app. iOS decides when.
    @MainActor
    func observe(_ changed: @escaping @Sendable () async -> Void) {
        guard isAvailable else { return }
        for type in [HKWorkoutType.workoutType(), HKQuantityType(.bodyMass)] as [HKSampleType] where observing.insert(type.identifier).inserted {
            store.execute(HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
                guard error == nil else {
                    // No permission yet. Connecting later tries again.
                    Task { @MainActor in self.observing.remove(type.identifier) }
                    return done()
                }
                Task { await changed(); done() }
            })
            store.enableBackgroundDelivery(for: type, frequency: .immediate) { _, _ in }
        }
    }
}
