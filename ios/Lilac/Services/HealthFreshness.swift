import Foundation
import HealthKit
import LilacCore

/// When each device last sent something to Apple Health. Dates stay in memory; only a pending reminder outlives the app.
final class HealthFreshness: @unchecked Sendable {
    static let shared = HealthFreshness()
    private let store = HKHealthStore()
    @MainActor private var observing: Set<String> = []

    private static let bodyTypes: [HKSampleType] = [HKQuantityType(.bodyMass), HKQuantityType(.bodyFatPercentage), HKQuantityType(.leanBodyMass)]
    private static let watchTypes: [HKSampleType] = [HKQuantityType(.restingHeartRate), HKCategoryType(.sleepAnalysis), HKWorkoutType.workoutType()]

    /// The newest weight or body composition reading. Throws when Apple Health couldn't be read, which is not the same as empty.
    func weighIn() async throws -> (last: LastReceived, fromHume: Bool) {
        var newest: HKSample?
        for type in Self.bodyTypes {
            if let s = try await latest(type, limit: 1).first, s.endDate > newest?.endDate ?? .distantPast { newest = s }
        }
        guard let newest else { return (.never, false) }
        let source = newest.sourceRevision.source
        return (.on(DayKey(newest.endDate)), (source.name + " " + source.bundleIdentifier).localizedCaseInsensitiveContains("hume"))
    }

    /// The newest workout, sleep or resting heart rate recorded by an Apple Watch. Every type must answer, or an old date could pass for the newest.
    func watch() async throws -> LastReceived {
        var newest: Date?
        for type in Self.watchTypes {
            // Phones and other apps write sleep and workouts too, so look past those.
            let dates = try await latest(type, limit: 200).filter(Self.isWatch).map(\.endDate)
            newest = ([newest].compactMap { $0 } + dates).max()
        }
        return newest.map { .on(DayKey($0)) } ?? .never
    }

    private static func isWatch(_ s: HKSample) -> Bool {
        s.sourceRevision.productType?.hasPrefix("Watch") == true || s.device?.model == "Watch"
    }

    private func latest(_ type: HKSampleType, limit: Int) async throws -> [HKSample] {
        let past = HKQuery.predicateForSamples(withStart: nil, end: .now)
        return try await HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: past)], sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: limit)
            .result(for: store)
    }

    /// Moves a "nothing received" reminder when something arrives, even with the app closed. iOS decides when.
    @MainActor
    func observe(_ changed: @escaping @Sendable (_ watch: Bool) async -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let watchTypes = Set(Self.watchTypes)
        for type in Self.bodyTypes + Self.watchTypes where observing.insert(type.identifier).inserted {
            store.execute(HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
                guard error == nil else {
                    Task { @MainActor in self.observing.remove(type.identifier) }
                    return done()
                }
                Task { await changed(watchTypes.contains(type)); done() }
            })
            // HealthService already asked for weight and workouts, right away. Asking again would replace that.
            if type != HKQuantityType(.bodyMass), type != HKWorkoutType.workoutType() {
                store.enableBackgroundDelivery(for: type, frequency: .hourly) { _, _ in }
            }
        }
    }
}
