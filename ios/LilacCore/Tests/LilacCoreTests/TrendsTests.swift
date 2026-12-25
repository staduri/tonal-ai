import Foundation
import Testing
@testable import LilacCore

private let today = DayKey(year: 2026, month: 6, day: 15)

/// Made-up readings that are the same on every run.
private struct Noise {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 1 }
    mutating func uniform() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    mutating func normal() -> Double { (-2 * log(max(uniform(), 1e-12))).squareRoot() * cos(2 * .pi * uniform()) }
}

private func series(_ seed: Int, every step: Int = 1, days: Int = 230, sd: Double, carry: Double = 0, _ level: (Int) -> Double) -> [BodyPoint] {
    var noise = Noise(seed), last = 0.0
    return stride(from: days, through: 0, by: -step).map { ago in
        last = carry * last + (1 - carry * carry).squareRoot() * noise.normal()
        return BodyPoint(day: today.adding(-ago), value: level(ago) + sd * last)
    }
}
private func changed(_ o: TrendFinding.Outcome) -> TrendComparison? { if case let .changed(c) = o { c } else { nil } }
private func isSteady(_ o: TrendFinding.Outcome) -> Bool { if case .steady = o { true } else { false } }

@Suite struct TrendDetectionTests {
    /// Ordinary day-to-day noise around a level that never moves, 400 made-up people per metric.
    @Test(arguments: [
        (TrendMetric.weight, 70.0, 0.7, 1), (.weight, 70, 0.7, 7), (.bodyFat, 25, 0.9, 1), (.bodyFat, 25, 0.9, 7), (.leanMass, 50, 0.6, 2),
        (.restingHeartRate, 60, 3, 1), (.heartRateVariability, 45, 14, 1), (.sleep, 7, 1.1, 1), (.steps, 8000, 3500, 1),
        (.activeEnergy, 450, 180, 1), (.exercise, 30, 22, 1), (.calories, 2000, 350, 1), (.protein, 100, 25, 1),
        (.vo2Max, 40, 0.6, 5), (.tape("Stomach"), 85, 0.8, 14), (.tape("Stomach"), 85, 0.8, 28), (.tape("Bicep"), 30, 0.4, 14),
    ])
    func flatNoiseIsNotATrend(_ metric: TrendMetric, _ level: Double, _ sd: Double, _ every: Int) {
        for carry in [0, 0.4] {
            let hits = (0..<400).count { changed(TrendFinder.outcome(series($0, every: every, sd: sd, carry: carry) { _ in level }, rule: metric.rule, today: today)) != nil }
            #expect(hits <= 6, "\(metric.id) every \(every), carry \(carry): \(hits) of 400")
        }
    }

    @Test func busyWeekendsAreNotATrend() {
        for seed in 0..<100 {
            let p = series(seed, sd: 1500) { today.adding(-$0).weekday.rawValue >= 6 ? 14_000 : 7000 }
            #expect(isSteady(TrendFinder.outcome(p, rule: TrendMetric.steps.rule, today: today)))
        }
    }

    @Test func realChangesAreFound() throws {
        let found = (0..<100).compactMap { changed(TrendFinder.outcome(series($0, sd: 3) { $0 <= 30 ? 56 : 61 }, rule: TrendMetric.restingHeartRate.rule, today: today)) }
        #expect(found.count >= 97)
        #expect(found.allSatisfy { !$0.isHigher && abs($0.recent - 56) < 2.5 && abs($0.earlier - 61) < 1.5 })
        // Slow and steady counts too: 0.3 kg a week.
        let slow = (0..<100).count { changed(TrendFinder.outcome(series($0, sd: 0.6) { 70 + Double($0) * 0.3 / 7 }, rule: TrendMetric.weight.rule, today: today)) != nil }
        #expect(slow >= 95)
    }

    @Test func aTapeThatKeepsShrinkingIsFound() throws {
        let p = [140, 112, 84, 42, 7].enumerated().map { BodyPoint(day: today.adding(-$1), value: 90 - Double($0) * 1.5) }
        let c = try #require(changed(TrendFinder.outcome(p, rule: TrendMetric.tape("Stomach").rule, today: today)))
        #expect(!c.isHigher && abs(c.earlier - 88.5) < 0.001 && abs(c.recent - 84.75) < 0.001)
    }

    @Test func aRealButTinyChangeIsNotMentioned() {
        let p = (0...120).map { BodyPoint(day: today.adding(-$0), value: $0 <= 27 ? 70.4 : 70) }
        #expect(isSteady(TrendFinder.outcome(p, rule: TrendMetric.weight.rule, today: today)))
    }

    @Test func oneWrongReadingChangesNothing() {
        // Someone else stood on the scale.
        var p = series(1, sd: 0.4) { _ in 70 }
        p[p.count - 5].value = 110
        guard case let .steady(c) = TrendFinder.outcome(p, rule: TrendMetric.weight.rule, today: today) else { Issue.record("Expected no change"); return }
        #expect(abs(c.recent - 70) < 0.5)
    }

    @Test func oneHugeWeekIsNotATrend() {
        let p = series(2, sd: 800) { (8...14).contains($0) ? 25_000 : 8000 }
        #expect(isSteady(TrendFinder.outcome(p, rule: TrendMetric.steps.rule, today: today)))
    }

    @Test func gapsAndShortHistory() {
        let rule = TrendMetric.restingHeartRate.rule
        #expect(TrendFinder.outcome([], rule: rule, today: today) == .notEnough(.everything))
        #expect(TrendFinder.outcome([BodyPoint(day: today, value: 60)], rule: rule, today: today) == .notEnough(.recent))
        let full = series(3, sd: 2) { $0 <= 30 ? 54 : 61 }
        #expect(TrendFinder.outcome(full.filter { $0.day < today.adding(-27) }, rule: rule, today: today) == .notEnough(.recent))
        #expect(TrendFinder.outcome(full.filter { $0.day > today.adding(-45) }, rule: rule, today: today) == .notEnough(.earlier))
        // Two weeks off the wrist on each side of the change doesn't hide it.
        let holes = full.filter { let ago = $0.day.days(until: today); return !(35...49).contains(ago) && !(5...9).contains(ago) }
        #expect(changed(TrendFinder.outcome(holes, rule: rule, today: today)) != nil)
    }

    @Test func todaysRunningTotalIsLeftOut() throws {
        let p = (0...120).map { BodyPoint(day: today.adding(-$0), value: $0 == 0 ? 12 : 8000) }
        guard case let .steady(c) = TrendFinder.outcome(p, rule: TrendMetric.steps.rule, today: today) else { Issue.record("Expected no change"); return }
        #expect(c.recent == 8000 && c.end == today.adding(-1) && c.recentFrom == today.adding(-28))
    }
}

@Suite struct TrendInputTests {
    private func one(_ input: TrendInput, _ id: String) -> TrendFinding? { input.findings().first { $0.id == id } }
    private func down(from high: Double, to low: Double) -> [BodyPoint] { (0...120).map { BodyPoint(day: today.adding(-$0), value: $0 <= 27 ? low : high) } }

    @Test func emptyAppClaimsNothing() {
        let all = TrendInput(today: today).findings()
        #expect(!all.isEmpty && all.allSatisfy { $0.outcome == .notEnough(.everything) && $0.goal == nil })
        // Nobody is asked about sports or tape spots they never used.
        #expect(!all.contains { $0.id.hasPrefix("workout.") || $0.id.hasPrefix("tape.") || $0.id == "vo2Max" })
        #expect(Set(all.map(\.id)).count == all.count)
    }

    @Test func judgesOnlyAgainstAGoal() {
        var p = Profile()
        let lost = down(from: 72, to: 70)
        #expect(one(TrendInput(today: today, profile: p, weight: lost), "weight")?.goal == nil)
        p.goalWeightKg = 65
        #expect(one(TrendInput(today: today, profile: p, weight: lost), "weight")?.goal == .closer)
        p.goalWeightKg = 75
        #expect(one(TrendInput(today: today, profile: p, weight: lost), "weight")?.goal == .further)
        p.goalWeightKg = 71
        #expect(one(TrendInput(today: today, profile: p, weight: lost), "weight")?.goal == nil)
        #expect(one(TrendInput(today: today, profile: p, leanMass: lost), "leanMass")?.goal == nil)
    }

    @Test func plainSentences() {
        var r = TrendReadings()
        r.restingHeartRate = down(from: 61, to: 56)
        r.steps = down(from: 6000, to: 9000)
        r.sleep = down(from: 7, to: 7)
        let input = TrendInput(today: today, readings: r)
        #expect(one(input, "restingHeartRate")?.sentence == "Your resting heart rate is lower than usual")
        #expect(one(input, "steps")?.sentence == "Your daily steps are higher than usual")
        #expect(one(input, "sleep")?.sentence == "No clear change in your nightly sleep")
        #expect(TrendMetric.sleep.text(6.999) == "7 h 0 min")
    }

    @Test func foodCountsLoggedDaysWithKnownCalories() {
        func day(_ ago: Int, eaten: Bool, unknown: Bool = false) -> DayRecord {
            let item = MealItem(name: "Sample", quantity: 100, unit: "g", macros: Macros(kcal: 500, protein: 20), eaten: eaten ? 100 : nil, macrosUnknown: unknown ? true : nil)
            return DayRecord(day: today.adding(-ago), meals: [Meal(slot: .lunch, items: [item])], activities: [])
        }
        let records = [day(0, eaten: true), day(1, eaten: true), day(2, eaten: false), day(3, eaten: true, unknown: true)]
        let input = TrendInput(today: today, days: Dictionary(uniqueKeysWithValues: records.map { ($0.day, $0) }))
        #expect(one(input, "calories")?.points == [BodyPoint(day: today.adding(-1), value: 500)])
        #expect(one(input, "extras")?.points.map(\.value) == [0, 0])
    }

    @Test func workoutMinutesReadAsAWeekAndCountOnce() throws {
        var r = TrendReadings()
        for ago in stride(from: 119, through: 1, by: -7) {
            let start = today.adding(-ago).date(minute: 600)
            r.workouts.append(RecordedWorkout(id: "w\(ago)", kind: .strength, start: start, end: start.addingTimeInterval(2400)))
            r.workouts.append(RecordedWorkout(id: "t\(ago)", kind: .strength, start: start.addingTimeInterval(60), end: start.addingTimeInterval(2460), fromTonal: true))
        }
        let f = try #require(one(TrendInput(today: today, readings: r), "workout.strength"))
        let c = try #require(f.comparison)
        #expect(isSteady(f.outcome) && abs(c.recent - 40) < 0.001)
    }

    @Test func aWornWatchWithNoExerciseIsZero() {
        var r = TrendReadings()
        r.restingHeartRate = (0...5).map { BodyPoint(day: today.adding(-$0), value: 60) }
        #expect(one(TrendInput(today: today, readings: r), "exercise")?.points.isEmpty == true)
        r.exercise = [BodyPoint(day: today.adding(-3), value: 20)]
        #expect(one(TrendInput(today: today, readings: r), "exercise")?.points.map(\.value) == [20, 0, 0, 0])
    }

    @Test func nightsMergeSourcesAndSkipNaps() {
        func at(_ d: Int, _ h: Int) -> Date { today.adding(d).date(minute: h * 60) }
        let nights = TrendReadings.nights([
            DateInterval(start: at(-1, 23), end: at(0, 6)), DateInterval(start: at(0, 1), end: at(0, 7)), DateInterval(start: at(-1, 14), end: at(-1, 15)),
        ])
        #expect(nights == [BodyPoint(day: today, value: 8)])
    }

    @Test func chartAveragesLeaveGaps() {
        let f = TrendFinding(metric: .weight, points: [(0, 70.0), (1, 72), (20, 74)].map { BodyPoint(day: today.adding(-$0), value: $1) }, outcome: .notEnough(.recent))
        #expect(f.averages(blockDays: 7, from: today.adding(-27), to: today).map(\.value) == [74, 71])
        #expect(f.averages(blockDays: 1, from: today.adding(-5), to: today).map(\.day) == [today.adding(-1), today])
    }
}
