import Foundation
import HealthKit
import LilacCore
import Observation

extension HealthService {
    /// True when Lilac reads a type this person was never asked about, for example after an update.
    func needsAsking() async -> Bool {
        guard isAvailable else { return false }
        return (try? await store.statusForAuthorizationRequest(toShare: [], read: types)) == .shouldRequest
    }

    /// Thirteen months of daily values. A query that fails, for example while the phone is locked, keeps its earlier answer.
    func trendReadings(today: DayKey, keeping old: TrendReadings) async -> (readings: TrendReadings, answered: Bool) {
        guard isAvailable else { return (old, false) }
        let start = today.adding(-395)
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        let perKiloMinute = HKUnit.literUnit(with: .milli).unitDivided(by: .gramUnit(with: .kilo).unitMultiplied(by: .minute()))
        async let resting = try? perDay(.restingHeartRate, perMinute, .discreteAverage, from: start)
        async let variability = try? perDay(.heartRateVariabilitySDNN, .secondUnit(with: .milli), .discreteAverage, from: start)
        async let steps = try? perDay(.stepCount, .count(), .cumulativeSum, from: start)
        async let energy = try? perDay(.activeEnergyBurned, .kilocalorie(), .cumulativeSum, from: start)
        async let exercise = try? perDay(.appleExerciseTime, .minute(), .cumulativeSum, from: start)
        async let vo2 = try? perDay(.vo2Max, perKiloMinute, .discreteAverage, from: start)
        async let nights = try? nights(from: start)
        async let workouts = try? workouts(from: start.date())

        var out = old, answered = false
        func take<T>(_ new: T?, _ path: WritableKeyPath<TrendReadings, T>) {
            guard let new else { return }
            out[keyPath: path] = new
            answered = true
        }
        take(await resting, \.restingHeartRate)
        take(await variability, \.heartRateVariability)
        take(await steps, \.steps)
        take(await energy, \.activeEnergy)
        take(await exercise, \.exercise)
        take(await vo2, \.vo2Max)
        take(await nights, \.sleep)
        take(await workouts, \.workouts)
        return (out, answered)
    }

    /// Apple Health's own daily totals, which count overlapping iPhone and Watch readings once. Days without readings are left out.
    private func perDay(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ options: HKStatisticsOptions, from start: DayKey) async throws -> [BodyPoint] {
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: start.date(), end: nil)),
            options: options, anchorDate: start.date(), intervalComponents: DateComponents(day: 1))
        return try await query.result(for: store).statistics().compactMap { s in
            (options == .cumulativeSum ? s.sumQuantity() : s.averageQuantity()).map { BodyPoint(day: DayKey(s.startDate), value: $0.doubleValue(for: unit)) }
        }
    }

    private func nights(from start: DayKey) async throws -> [BodyPoint] {
        let query = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: start.date(), end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        return TrendReadings.nights(try await query.result(for: store).filter { asleep.contains($0.value) }.map { DateInterval(start: $0.startDate, end: $0.endDate) })
    }
}

/// Holds the Trends tab's Apple Health readings while the app runs. Nothing here is written to disk.
@MainActor @Observable
final class TrendsHealth {
    static let shared = TrendsHealth()
    private(set) var readings = TrendReadings()
    /// The first read is over, whether or not Apple Health had anything.
    private(set) var finished = false
    private(set) var needsAsking = false
    private var loadedAt: Date?
    private var loadedDay: DayKey?
    private var running: Task<Void, Never>?

    /// Not tied to the screen, so leaving the tab halfway doesn't throw the work away.
    func load(today: DayKey, force: Bool = false) async {
        if let running {
            await running.value
            if !force { return }
        }
        if !force, loadedDay == today, let loadedAt, Date.now.timeIntervalSince(loadedAt) < 600 { return }
        let task = Task {
            needsAsking = await HealthService.shared.needsAsking()
            let result = await HealthService.shared.trendReadings(today: today, keeping: readings)
            // The first time, Apple Health's answer shows while Tonal is asked. After that both change together.
            if !finished { readings = result.readings }
            // Tonal knows sessions the Watch never saw.
            var all = result.readings
            let known = Set(all.workouts.map(\.id))
            all.workouts += await TonalService.shared.recorded(from: today.adding(-395)).filter { !known.contains($0.id) }
            readings = all
            if result.answered { (loadedAt, loadedDay) = (.now, today) }
            finished = true
        }
        running = task
        await task.value
        if running == task { running = nil }
    }

    func ask(today: DayKey) async throws {
        try await HealthService.shared.connect()
        await load(today: today, force: true)
    }
}
