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

    func connect() async throws { try await store.requestAuthorization(toShare: [], read: types) }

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
            let kind: ActivityKind
            let distance: HKQuantityTypeIdentifier
            switch w.workoutActivityType {
            case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining: (kind, distance) = (.strength, .distanceWalkingRunning)
            case .walking, .hiking: (kind, distance) = (.walk, .distanceWalkingRunning)
            case .running: (kind, distance) = (.run, .distanceWalkingRunning)
            case .cycling: (kind, distance) = (.bike, .distanceCycling)
            case .swimming: (kind, distance) = (.swim, .distanceSwimming)
            default: return nil
            }
            return RecordedWorkout(
                id: w.uuid.uuidString, kind: kind, start: w.startDate, end: w.endDate,
                kcal: w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()).rounded(),
                km: w.statistics(for: HKQuantityType(distance))?.sumQuantity().map { ($0.doubleValue(for: .meterUnit(with: .kilo)) * 100).rounded() / 100 },
                fromTonal: w.sourceRevision.source.bundleIdentifier.lowercased().contains("tonal"))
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
