import Foundation

/// How one metric is compared: a recent stretch against the stretch just before it, both cut into blocks (weeks, mostly).
/// Working from block averages evens out weekdays and weekends, and days that resemble the day before.
public struct TrendRule: Hashable, Sendable {
    /// The smallest change worth mentioning, in the metric's unit and as a share of the earlier average.
    public var minChange: Double
    public var minShare = 0.0
    public var blockDays = 7
    public var recentBlocks = 4
    public var earlierBlocks = 12
    /// Blocks and readings needed on each side before anything is said.
    public var minRecentBlocks = 3
    public var minEarlierBlocks = 4
    public var minRecent = 10
    public var minEarlier = 15
    /// How many times larger than its own uncertainty a change must be.
    public var strictness = 3.5
    /// Block-to-block noise to assume at least, for metrics with too few readings to show their own.
    public var noise = 0.0
    /// Leaves out readings that can't be right, such as someone else on the scale. Off where a rare big day is real.
    public var dropsOutliers = false
    /// Running totals mean nothing until the day is over.
    public var includesToday = false

    static func scale(_ minChange: Double) -> TrendRule {
        TrendRule(minChange: minChange, minRecent: 4, minEarlier: 6, dropsOutliers: true, includesToday: true)
    }
    static func daily(_ minChange: Double, share: Double = 0, dropsOutliers: Bool = false) -> TrendRule {
        TrendRule(minChange: minChange, minShare: share, dropsOutliers: dropsOutliers)
    }
    /// For readings taken every few weeks: the last 8 weeks against the 24 before.
    static func sparse(_ minChange: Double, noise: Double) -> TrendRule {
        TrendRule(minChange: minChange, blockDays: 14, minRecentBlocks: 2, minEarlierBlocks: 3, minRecent: 2, minEarlier: 3,
                  strictness: 2.5, noise: noise, includesToday: true)
    }

    /// The last day that counts.
    public func end(_ today: DayKey) -> DayKey { includesToday ? today : today.adding(-1) }
    /// The first day of the earlier stretch.
    public func start(_ today: DayKey) -> DayKey { end(today).adding(1 - (recentBlocks + earlierBlocks) * blockDays) }
    public var recentWeeks: Int { recentBlocks * blockDays / 7 }
}

public struct TrendMetric: Hashable, Sendable, Identifiable {
    public enum Format: Hashable, Sendable { case number(unit: String, decimals: Int), percent(decimals: Int), hours }
    public var id: String
    public var name: String
    /// Fills "Your ... is higher than usual."
    var subject: String
    var plural = false
    public var format: Format
    public var rule: TrendRule
    /// Single days say little, for example 0 or 100 percent, so charts show week averages.
    public var chartsByWeek = false
    /// Left out entirely until there is a reading: nobody needs a card for a sport they don't do.
    var hiddenWhenEmpty = false

    public var unitName: String {
        switch format {
        case let .number(unit, _): unit
        case .percent: "percent"
        case .hours: "hours"
        }
    }

    public func text(_ value: Double) -> String {
        switch format {
        case let .number(unit, decimals): return "\(value.formatted(.number.precision(.fractionLength(decimals)))) \(unit)"
        case let .percent(decimals): return "\(value.formatted(.number.precision(.fractionLength(decimals))))%"
        case .hours:
            let minutes = Int((value * 60).rounded())
            return "\(minutes / 60) h \(minutes % 60) min"
        }
    }
}

extension TrendMetric {
    static let weight = TrendMetric(id: "weight", name: "Weight", subject: "weight", format: .number(unit: "kg", decimals: 1), rule: .scale(0.8))
    static let bodyFat = TrendMetric(id: "bodyFat", name: "Body fat", subject: "body fat", format: .percent(decimals: 1), rule: .scale(0.8))
    static let leanMass = TrendMetric(id: "leanMass", name: "Lean mass", subject: "lean mass", format: .number(unit: "kg", decimals: 1), rule: .scale(0.8))
    static let restingHeartRate = TrendMetric(id: "restingHeartRate", name: "Resting heart rate", subject: "resting heart rate",
                                              format: .number(unit: "bpm", decimals: 0), rule: .daily(2, dropsOutliers: true))
    static let heartRateVariability = TrendMetric(id: "hrv", name: "Heart rate variability", subject: "heart rate variability",
                                                  format: .number(unit: "ms", decimals: 0), rule: .daily(4, share: 0.1, dropsOutliers: true))
    static let sleep = TrendMetric(id: "sleep", name: "Sleep", subject: "nightly sleep", format: .hours, rule: .daily(1.0 / 3, dropsOutliers: true))
    static let steps = TrendMetric(id: "steps", name: "Steps", subject: "daily steps", plural: true, format: .number(unit: "steps", decimals: 0), rule: .daily(1000, share: 0.1))
    static let activeEnergy = TrendMetric(id: "activeEnergy", name: "Active energy", subject: "active energy", format: .number(unit: "kcal", decimals: 0), rule: .daily(50, share: 0.1))
    static let exercise = TrendMetric(id: "exercise", name: "Exercise minutes", subject: "daily exercise minutes", plural: true, format: .number(unit: "min", decimals: 0), rule: .daily(5, share: 0.15))
    static let vo2Max = TrendMetric(id: "vo2Max", name: "VO2 max", subject: "VO2 max", format: .number(unit: "ml/kg/min", decimals: 1), rule: .sparse(1.5, noise: 0.5), hiddenWhenEmpty: true)
    static let calories = TrendMetric(id: "calories", name: "Calories, logged days", subject: "calories on logged days", plural: true, format: .number(unit: "kcal", decimals: 0), rule: .daily(100, share: 0.05))
    static let protein = TrendMetric(id: "protein", name: "Protein, logged days", subject: "protein on logged days", format: .number(unit: "g", decimals: 0), rule: .daily(8, share: 0.08))
    static let extras = TrendMetric(id: "extras", name: "Extras, logged days", subject: "daily calories from extras", plural: true, format: .number(unit: "kcal", decimals: 0), rule: .daily(75, share: 0.2), chartsByWeek: true)
    static let sessionsDone = TrendMetric(id: "sessionsDone", name: "Planned sessions done", subject: "share of planned sessions done", format: .percent(decimals: 0), rule: .daily(15), chartsByWeek: true)

    static func workout(_ kind: ActivityKind) -> TrendMetric {
        // Apple Health only knows it was a walk, not that a dog came along.
        let word = kind == .walk ? "Walk" : kind.name
        return TrendMetric(id: "workout.\(kind.rawValue)", name: "\(word) minutes", subject: "weekly \(word.lowercased()) minutes", plural: true,
                           format: .number(unit: "min a week", decimals: 0), rule: .daily(30, share: 0.25), chartsByWeek: true, hiddenWhenEmpty: true)
    }

    static func tape(_ field: String) -> TrendMetric {
        let small = field == "Neck" || field == "Bicep"
        return TrendMetric(id: "tape.\(field)", name: field, subject: "\(field.lowercased()) measurement", format: .number(unit: "cm", decimals: 1),
                           rule: .sparse(small ? 1 : 2, noise: small ? 0.35 : 0.7), hiddenWhenEmpty: true)
    }
}

public struct TrendComparison: Hashable, Sendable {
    public var earlier: Double
    public var recent: Double
    /// First day with a reading on the earlier side, first day of the recent stretch, and the last day compared.
    public var earlierFrom: DayKey
    public var recentFrom: DayKey
    public var end: DayKey
    public var isHigher: Bool { recent > earlier }
}

public struct TrendFinding: Hashable, Sendable, Identifiable {
    public enum Missing: Hashable, Sendable { case everything, recent, earlier }
    public enum Outcome: Hashable, Sendable { case changed(TrendComparison), steady(TrendComparison), notEnough(Missing) }
    public enum Goal: Hashable, Sendable { case closer, further }

    public var metric: TrendMetric
    /// Every reading, oldest first. A day can appear more than once.
    public var points: [BodyPoint]
    public var outcome: Outcome
    /// Only for weight and body fat, and only when a goal is set.
    public var goal: Goal?
    public var id: String { metric.id }

    public var comparison: TrendComparison? {
        switch outcome {
        case let .changed(c), let .steady(c): c
        case .notEnough: nil
        }
    }

    public var sentence: String {
        switch outcome {
        case let .changed(c): "Your \(metric.subject) \(metric.plural ? "are" : "is") \(c.isHigher ? "higher" : "lower") than usual"
        case .steady: "No clear change in your \(metric.subject)"
        case .notEnough: metric.name
        }
    }

    public var missingText: String? {
        guard case let .notEnough(missing) = outcome else { return nil }
        return switch missing {
        case .everything: "No readings yet"
        case .recent: "Not enough readings in the last \(metric.rule.recentWeeks) weeks"
        case .earlier: "Not enough earlier readings to compare with"
        }
    }

    /// Averages for a chart, one per block of days counted back from `end`, placed mid-block. Blocks without readings stay empty.
    public func averages(blockDays: Int, from start: DayKey, to end: DayKey) -> [BodyPoint] {
        let inRange = points.filter { $0.day >= start && $0.day <= end }
        return Dictionary(grouping: inRange) { $0.day.days(until: end) / blockDays }
            .map { block, p in BodyPoint(day: end.adding(-block * blockDays - blockDays / 2), value: TrendFinder.mean(p.map(\.value))) }
            .sorted { $0.day < $1.day }
    }
}

public enum TrendFinder {
    static func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(max(v.count, 1)) }

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted(), m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }

    /// Readings far outside what that stretch looked like, measured by medians so the odd ones can't hide themselves.
    static func withoutOutliers(_ points: [BodyPoint], floor: Double) -> [BodyPoint] {
        let middle = median(points.map(\.value))
        let spread = max(1.4826 * median(points.map { abs($0.value - middle) }), floor)
        return points.filter { abs($0.value - middle) <= 4 * spread }
    }

    public static func outcome(_ points: [BodyPoint], rule: TrendRule, today: DayKey) -> TrendFinding.Outcome {
        guard !points.isEmpty else { return .notEnough(.everything) }
        let end = rule.end(today)
        let recentFrom = end.adding(1 - rule.recentBlocks * rule.blockDays)
        let earliest = rule.start(today)
        var recent = points.filter { $0.day >= recentFrom && $0.day <= end }
        var earlier = points.filter { $0.day >= earliest && $0.day < recentFrom }
        if rule.dropsOutliers {
            recent = withoutOutliers(recent, floor: rule.minChange)
            earlier = withoutOutliers(earlier, floor: rule.minChange)
        }
        func blocks(_ p: [BodyPoint]) -> [Double] {
            // Sorted, so the same readings always add up in the same order.
            Dictionary(grouping: p) { $0.day.days(until: end) / rule.blockDays }.sorted { $0.key < $1.key }.map { mean($0.value.map(\.value)) }
        }
        let now = blocks(recent), before = blocks(earlier)
        guard recent.count >= rule.minRecent, now.count >= rule.minRecentBlocks else { return .notEnough(.recent) }
        guard earlier.count >= rule.minEarlier, before.count >= rule.minEarlierBlocks, let first = earlier.map(\.day).min() else { return .notEnough(.earlier) }

        let c = TrendComparison(earlier: mean(earlier.map(\.value)), recent: mean(recent.map(\.value)), earlierFrom: first, recentFrom: recentFrom, end: end)
        let change = c.recent - c.earlier
        let needed = max(rule.minChange, rule.minShare * abs(c.earlier))
        // The typical block must have moved too, so one extreme week can't make a trend.
        let typical = median(now) - median(before)
        func squares(_ v: [Double]) -> Double { let m = mean(v); return v.reduce(0) { $0 + ($1 - m) * ($1 - m) } }
        let spread = max(((squares(now) + squares(before)) / Double(now.count + before.count - 2)).squareRoot(), rule.noise)
        let uncertainty = spread * (1 / Double(now.count) + 1 / Double(before.count)).squareRoot()
        let clear = abs(change) >= needed && typical * change > 0 && abs(typical) >= needed / 2 && abs(change) >= rule.strictness * uncertainty
        return clear ? .changed(c) : .steady(c)
    }
}

/// A year of Apple Health readings, one per day. Kept in memory only.
public struct TrendReadings: Equatable, Sendable {
    public var restingHeartRate: [BodyPoint] = []
    public var heartRateVariability: [BodyPoint] = []
    public var sleep: [BodyPoint] = []
    public var steps: [BodyPoint] = []
    public var activeEnergy: [BodyPoint] = []
    public var exercise: [BodyPoint] = []
    public var vo2Max: [BodyPoint] = []
    public var workouts: [RecordedWorkout] = []
    public init() {}

    /// Hours asleep per night, 18:00 to noon, named after the morning. Overlapping sources count once and naps are left out.
    public static func nights(_ asleep: [DateInterval], calendar: Calendar = .current) -> [BodyPoint] {
        var hours: [DayKey: Double] = [:]
        var covered = Date.distantPast
        for s in asleep.sorted(by: { $0.start < $1.start }) {
            let minute = s.start.minuteOfDay(calendar: calendar)
            guard minute < 12 * 60 || minute >= 18 * 60 else { continue }
            let from = max(s.start, covered)
            guard s.end > from else { continue }
            let day = DayKey(s.start, calendar: calendar)
            hours[minute >= 18 * 60 ? day.adding(1) : day, default: 0] += s.end.timeIntervalSince(from) / 3600
            covered = s.end
        }
        return hours.map { BodyPoint(day: $0.key, value: $0.value) }.sorted { $0.day < $1.day }
    }
}

/// Everything the Trends tab compares.
public struct TrendInput: Equatable, Sendable {
    public var today: DayKey
    public var profile: Profile
    public var days: [DayKey: DayRecord]
    public var measurements: [BodyMeasurement]
    public var weight: [BodyPoint]
    public var bodyFat: [BodyPoint]
    public var leanMass: [BodyPoint]
    public var readings: TrendReadings

    public init(today: DayKey, profile: Profile = Profile(), days: [DayKey: DayRecord] = [:], measurements: [BodyMeasurement] = [],
                weight: [BodyPoint] = [], bodyFat: [BodyPoint] = [], leanMass: [BodyPoint] = [], readings: TrendReadings = TrendReadings()) {
        self.today = today
        self.profile = profile
        self.days = days
        self.measurements = measurements
        self.weight = weight
        self.bodyFat = bodyFat
        self.leanMass = leanMass
        self.readings = readings
    }

    /// One finding per metric, in a fixed order.
    public func findings() -> [TrendFinding] {
        let onScale = Set(weight.map(\.day))
        let typed = measurements.compactMap { m in m.weightKg.map { BodyPoint(day: m.day, value: $0) } }.filter { !onScale.contains($0.day) }
        let past = days.values.filter { $0.day < today }.sorted { $0.day < $1.day }
        let logged = past.filter(WeekSummary.isLogged)
        // A day that includes food with unknown calories has no true total.
        let counted = logged.filter { d in !d.meals.contains { $0.items.contains { $0.isChecked && $0.macrosUnknown == true } } }

        var out = [
            finding(.weight, weight + typed, goal: profile.goalWeightKg),
            finding(.bodyFat, bodyFat, goal: profile.goalBodyFat),
            finding(.leanMass, leanMass),
            finding(.restingHeartRate, readings.restingHeartRate),
            finding(.heartRateVariability, readings.heartRateVariability),
            finding(.sleep, readings.sleep),
            finding(.steps, readings.steps),
            finding(.activeEnergy, readings.activeEnergy),
            finding(.exercise, exerciseWithRestDays),
            finding(.vo2Max, readings.vo2Max),
        ]
        // The Watch and Tonal can both record one session.
        let sessions = WorkoutMatcher.groups(readings.workouts).compactMap(\.first)
        out += ActivityKind.allCases.map { finding(.workout($0), weeklyMinutes($0, sessions)) }
        out += [
            finding(.calories, counted.map { BodyPoint(day: $0.day, value: $0.eaten.kcal) }),
            finding(.protein, counted.map { BodyPoint(day: $0.day, value: $0.eaten.protein) }),
            finding(.extras, logged.map { d in BodyPoint(day: d.day, value: d.extras.map(\.macros.kcal).reduce(0, +)) }),
            // A plan on a day nobody logged says nothing about what was done.
            finding(.sessionsDone, past.filter(Usuals.isLogged).flatMap { d in d.activities.map { BodyPoint(day: d.day, value: $0.status == .done ? 100 : 0) } }),
        ]
        out += BodyMeasurement.fields.map { f in
            finding(.tape(f.name), measurements.compactMap { m in m[keyPath: f.path].map { BodyPoint(day: m.day, value: $0) } })
        }
        return out.filter { !($0.metric.hiddenWhenEmpty && $0.points.isEmpty) }
    }

    private func finding(_ metric: TrendMetric, _ points: [BodyPoint], goal: Double? = nil) -> TrendFinding {
        let sorted = points.filter { $0.value.isFinite && $0.day <= today }.sorted { $0.day < $1.day }
        var f = TrendFinding(metric: metric, points: sorted, outcome: TrendFinder.outcome(sorted, rule: metric.rule, today: today))
        if case let .changed(c) = f.outcome, let goal {
            let was = abs(c.earlier - goal), now = abs(c.recent - goal)
            // Passing the goal and landing about as far on the other side is neither.
            if abs(was - now) >= metric.rule.minChange / 2 { f.goal = now < was ? .closer : .further }
        }
        return f
    }

    /// Apple Health stores nothing for a day without exercise. A resting heart rate shows the Watch was worn, so that day was a real zero.
    private var exerciseWithRestDays: [BodyPoint] {
        guard let first = readings.exercise.map(\.day).min() else { return [] }
        let known = Set(readings.exercise.map(\.day))
        return readings.exercise + readings.restingHeartRate.map(\.day).filter { $0 > first && !known.contains($0) }.map { BodyPoint(day: $0, value: 0) }
    }

    /// Every day since the first recorded workout of this kind, times seven, so an average reads as minutes a week.
    private func weeklyMinutes(_ kind: ActivityKind, _ sessions: [RecordedWorkout]) -> [BodyPoint] {
        var minutes: [DayKey: Double] = [:]
        for s in sessions where s.kind == kind { minutes[DayKey(s.start), default: 0] += s.minutes }
        guard let first = minutes.keys.min(), first <= today else { return [] }
        return (0...first.days(until: today)).map { let d = first.adding($0); return BodyPoint(day: d, value: (minutes[d] ?? 0) * 7) }
    }
}
