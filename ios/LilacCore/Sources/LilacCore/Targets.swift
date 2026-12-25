import Foundation

/// How fast to lose, as a share of body weight a week.
public enum Pace: Double, CaseIterable, Sendable {
    case slower = 0.0025, steady = 0.005, faster = 0.0075

    /// Gaining only ever uses the slow pace.
    public static let gain = Pace.slower

    /// In whole tenths of a kilogram. It is saved with the profile, and an exact number would give away the weight it came from.
    public func kg(for weight: Double) -> Double { max(0.1, (weight * rawValue * 10).rounded() / 10) }

    /// The choice a saved pace came from.
    public static func nearest(_ kg: Double, weight: Double) -> Pace {
        allCases.min { abs($0.rawValue - kg / weight) < abs($1.rawValue - kg / weight) } ?? .steady
    }
}

/// Calories for a goal, given what the body uses in a day. The setup estimate and the later check against the scale
/// both go through here, so they can't disagree about pace, caps or floors.
public struct EnergyPlan: Hashable, Sendable {
    public enum Limit: Hashable, Sendable { case maybeMinor, lowWeight, reached, deficit, surplus, floor }

    public static let kcalPerKg = 7700.0
    static let maxDeficit = 0.2, maxSurplus = 0.1, healthyBMI = 18.5

    public var goal: GoalKind
    public var burn: Double
    public var kcal: Double
    /// Below zero is losing. What `kcal` really gives, after every cap.
    public var kgPerWeek: Double
    /// What the chosen pace asked for.
    public var wantedKgPerWeek: Double
    public var limits: Set<Limit> = []
    public var floor: Double

    public static func floor(_ sex: Sex) -> Double { sex == .male ? 1500 : 1200 }

    /// Only the year is known, so the year someone turns 18 still counts.
    public static func maybeMinor(birthYear: Int, thisYear: Int) -> Bool { thisYear - birthYear <= 18 }

    public init(burn: Double, goal: GoalKind, pace: Pace, sex: Sex, heightCm: Double, weightKg: Double, goalWeightKg: Double?, maybeMinor: Bool) {
        self.goal = goal
        self.burn = burn
        floor = Self.floor(sex)
        let least = Self.healthyBMI * heightCm * heightCm / 10_000
        var change = 0.0
        switch goal {
        case .keep: break
        case .lose:
            if maybeMinor { limits.insert(.maybeMinor) }
            else if min(goalWeightKg ?? weightKg, weightKg) < least { limits.insert(.lowWeight) }
            else if let goalWeightKg, weightKg - goalWeightKg < 0.5 { limits.insert(.reached) }
            else { change = -weightKg * pace.rawValue }
        case .gain:
            if let goalWeightKg, goalWeightKg - weightKg < 0.5 { limits.insert(.reached) }
            else { change = weightKg * Pace.gain.rawValue }
        }
        wantedKgPerWeek = change
        let ideal = burn + change * Self.kcalPerKg / 7
        let low = Self.lowest(burn), high = (burn * (1 + Self.maxSurplus) / 10).rounded(.down) * 10
        kcal = (ideal / 10).rounded() * 10
        if change < 0, kcal < low {
            kcal = low
            if ideal < burn * (1 - Self.maxDeficit) { limits.insert(.deficit) }
        }
        if change > 0, kcal > high {
            kcal = high
            if ideal > burn * (1 + Self.maxSurplus) { limits.insert(.surplus) }
        }
        if kcal < floor {
            kcal = floor
            limits.insert(.floor)
        }
        kgPerWeek = (kcal - burn) * 7 / Self.kcalPerKg
    }

    /// The least to eat while losing: the biggest cut allowed, rounded the safe way.
    static func lowest(_ burn: Double) -> Double { (burn * (1 - maxDeficit) / 10).rounded(.up) * 10 }

    /// The number in one or two plain sentences.
    public var why: String {
        let use = "You use about \(Self.whole((burn / 10).rounded() * 10)) kcal a day."
        let steady = abs(kgPerWeek) < 0.05 ? " This keeps you steady." : ""
        if limits.contains(.maybeMinor) { return "\(use)\(steady) Lilac doesn't suggest eating less to anyone who may be under 18." }
        if limits.contains(.lowWeight) { return "\(use)\(steady) Your weight or goal is below the usual healthy range for your height, so Lilac doesn't suggest eating less." }
        if limits.contains(.floor) {
            let least = "Lilac doesn't suggest less than \(Self.whole(floor))"
            if kgPerWeek >= 0.05 { return "\(use) \(least), so your weight may slowly go up." }
            return kgPerWeek > -0.05 ? "\(use) \(least), so your weight may hold steady." : "\(use) \(least), so \(slower)."
        }
        if limits.contains(.deficit) { return "\(use) Lilac cuts at most a fifth, so \(slower)." }
        if limits.contains(.surplus) { return "\(use) Lilac adds at most a tenth, so \(slower)." }
        if limits.contains(.reached) { return "\(use) You're already at your goal weight, so this keeps you steady." }
        switch goal {
        case .keep: return "\(use) This keeps your weight steady."
        case .lose: return "\(use) Eating about \(Self.whole(((burn - kcal) / 10).rounded() * 10)) less a day is \(Self.kg(kgPerWeek)) a week."
        case .gain: return "\(use) Eating about \(Self.whole(((kcal - burn) / 10).rounded() * 10)) more a day is \(Self.kg(kgPerWeek)) a week."
        }
    }

    private var slower: String {
        let real = Self.kg(kgPerWeek), wanted = Self.kg(wantedKgPerWeek)
        return real == wanted ? "expect about \(real) a week" : "expect about \(real) a week instead of \(wanted)"
    }

    private static func whole(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0))) }
    private static func kg(_ v: Double) -> String { "\(abs(v).formatted(.number.precision(.fractionLength(0...2)))) kg" }
}

/// Average days from Apple Health. Kept in memory only.
public struct ActivityAverages: Hashable, Sendable {
    public static let daysNeeded = 7
    /// Nil with under a week of days to go by.
    public var steps: Double?
    public var exerciseMinutes: Double?

    public init(steps: Double? = nil, exerciseMinutes: Double? = nil) {
        self.steps = steps
        self.exerciseMinutes = exerciseMinutes
    }

    /// Days without readings are unknown, not zero. Apple Health stores nothing for a day without exercise, so a day
    /// the Watch was worn counts as zero minutes, but only if exercise is readable at all.
    public init(steps: [BodyPoint], exercise: [BodyPoint], wornOn: Set<DayKey>) {
        if steps.count >= Self.daysNeeded { self.steps = steps.map(\.value).reduce(0, +) / Double(steps.count) }
        let days = wornOn.union(exercise.map(\.day)).count
        if !exercise.isEmpty, days >= Self.daysNeeded { exerciseMinutes = exercise.map(\.value).reduce(0, +) / Double(days) }
    }

    /// The higher of what steps and exercise point to. "Very active" is only ever chosen by hand.
    public var level: ActivityLevel? {
        guard steps != nil || exerciseMinutes != nil else { return nil }
        let steps = steps ?? 0, minutes = exerciseMinutes ?? 0
        if steps >= 8000 || minutes >= 35 { return .active }
        return steps >= 5000 || minutes >= 15 ? .light : .sitting
    }

    /// A little more than now. Someone already past 10,000 keeps what they do. Rounded, so the average itself is never saved.
    public var suggestedSteps: Int {
        guard let steps else { return 7000 }
        let round = { (v: Double) in Int((min(v, 100_000) / 500).rounded()) * 500 }
        return steps > 10_000 ? round(steps) : min(10_000, max(4000, round(steps + 1000)))
    }
}

public extension ActivityLevel {
    /// Times resting calories.
    var factor: Double {
        switch self {
        case .sitting: 1.2
        case .light: 1.375
        case .active: 1.55
        case .veryActive: 1.725
        }
    }
}

/// The numbers a person can change. Protein and fat are typed in grams, carbs take what's left, and new calories keep the split.
public struct TargetNumbers: Hashable, Sendable {
    public static let kcalRange = 1000.0...6000.0
    public static let stepRange = 1000...50_000

    public var kcal: Double?
    public var proteinShare = 0.25
    public var fatShare = 0.3
    public var steps: Int?

    public init(kcal: Double? = nil, steps: Int? = nil) {
        self.kcal = kcal
        self.steps = steps
    }

    public init(kcal: Double, protein: Double, fat: Double, steps: Int?) {
        self.init(kcal: kcal, steps: steps)
        proteinShare = protein * 4 / kcal
        fatShare = fat * 9 / kcal
    }

    public init(_ p: Profile) {
        self.init(kcal: p.kcalTarget > 0 ? p.kcalTarget : nil, steps: p.stepTarget)
        (proteinShare, fatShare) = (p.proteinShare, p.fatShare)
    }

    private var known: Double? { kcal.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }

    /// Whole grams. Nil while there are no calories to take a share of.
    public var protein: Double? {
        get { grams(proteinShare, 4) }
        set { if let known { proteinShare = max(0, newValue ?? 0) * 4 / known } }
    }
    public var fat: Double? {
        get { grams(fatShare, 9) }
        set { if let known { fatShare = max(0, newValue ?? 0) * 9 / known } }
    }
    public var carbs: Double? { known.map { max(0, $0 * carbsShare / 4).rounded() } }
    public var carbsShare: Double { max(0, 1 - proteinShare - fatShare) }

    private func grams(_ share: Double, _ perGram: Double) -> Double? {
        known.flatMap { share > 0 ? ($0 * share / perGram).rounded() : nil }
    }

    public var kcalFits: Bool { kcal.map(Self.kcalRange.contains) ?? false }
    public var splitFits: Bool { proteinShare > 0 && fatShare > 0 && proteinShare + fatShare < 1.0005 }
    public var stepsFit: Bool { steps.map(Self.stepRange.contains) ?? true }
    public var isValid: Bool { kcalFits && splitFits && stepsFit }

    func sameFood(as other: TargetNumbers) -> Bool {
        kcal == other.kcal && proteinShare == other.proteinShare && fatShare == other.fatShare
    }
}

public struct TargetSuggestion: Hashable, Sendable {
    public var energy: EnergyPlan
    public var numbers: TargetNumbers
    /// Grams of protein per kilogram that were asked for.
    public var proteinPerKg: Double
}

/// What the setup and "You and targets" screens edit. Blank fields stay blank until the person or Apple Health fills them.
public struct TargetDraft: Hashable, Sendable {
    public enum Gap: String, CaseIterable, Sendable {
        case height, weight, birthYear = "birth year", sex, activity = "activity level", goal
    }

    public static let heights = 90.0...250.0, weights = 20.0...400.0

    public var name = ""
    public var sex: Sex?
    public var heightCm: Double?
    public var weightKg: Double?
    public var birthYear: Int?
    public var activity: ActivityLevel?
    public var goal: GoalKind?
    public var goalWeightKg: Double?
    public var goalBodyFat: Double?
    public var pace = Pace.steady
    public var numbers = TargetNumbers()

    public init() {}

    public init(_ p: Profile, weightKg: Double?) {
        name = p.name
        sex = p.sex
        heightCm = p.heightCm > 0 ? p.heightCm : nil
        self.weightKg = weightKg
        birthYear = p.birthYear
        activity = p.activity
        goal = p.goal
        goalWeightKg = p.goalWeightKg
        goalBodyFat = p.goalBodyFat
        pace = Self.pace(p, weightKg)
        numbers = TargetNumbers(p)
    }

    public static func pace(_ p: Profile, _ weightKg: Double?) -> Pace {
        guard p.goal == .lose, let kg = p.paceKgPerWeek, let weightKg, weightKg > 0 else { return .steady }
        return .nearest(kg, weight: weightKg)
    }

    public static func birthYears(_ thisYear: Int) -> ClosedRange<Int> { (thisYear - 110)...(thisYear - 13) }

    /// What a suggestion still needs. An impossible number counts as missing.
    public func missing(thisYear: Int) -> [Gap] {
        Gap.allCases.filter { gap in
            switch gap {
            case .height: !(heightCm.map(Self.heights.contains) ?? false)
            case .weight: !(weightKg.map(Self.weights.contains) ?? false)
            case .birthYear: !(birthYear.map(Self.birthYears(thisYear).contains) ?? false)
            case .sex: sex == nil
            case .activity: activity == nil
            case .goal: goal == nil
            }
        }
    }

    /// Mifflin-St Jeor resting calories times the activity level, then the goal. Nil when anything it needs is missing.
    public func suggestion(averages: ActivityAverages?, thisYear: Int) -> TargetSuggestion? {
        guard missing(thisYear: thisYear).isEmpty, let sex, let heightCm, let weightKg, let birthYear, let activity, let goal else { return nil }
        let resting = 10 * weightKg + 6.25 * heightCm - 5 * Double(thisYear - birthYear) + (sex == .male ? 5 : -161)
        let energy = EnergyPlan(burn: resting * activity.factor, goal: goal, pace: pace, sex: sex, heightCm: heightCm, weightKg: weightKg, goalWeightKg: goalWeightKg,
                                maybeMinor: EnergyPlan.maybeMinor(birthYear: birthYear, thisYear: thisYear))
        // Extra weight past BMI 25 doesn't need its own protein.
        let lean = min(weightKg, 25 * heightCm * heightCm / 10_000)
        let perKg = energy.goal == .lose && energy.wantedKgPerWeek < 0 ? 1.8 : 1.6
        let protein = min((perKg * lean).rounded(), (energy.kcal * 0.35 / 4).rounded(.down))
        let leastFat = (0.6 * lean).rounded(.up)
        var fat = max(leastFat, (energy.kcal * 0.3 / 9).rounded())
        // Room for 130 g of carbs comes out of fat, down to its minimum.
        fat = max(leastFat, min(fat, ((energy.kcal - protein * 4 - 130 * 4) / 9).rounded(.down)))
        fat = max(0, min(fat, ((energy.kcal - protein * 4) / 9).rounded(.down)))
        return TargetSuggestion(energy: energy, numbers: TargetNumbers(kcal: energy.kcal, protein: protein, fat: fat, steps: (averages ?? ActivityAverages()).suggestedSteps),
                                proteinPerKg: perKg)
    }

    /// Writes only what changed since `original`, and only what makes sense, onto the profile as it is now.
    public func apply(to p: inout Profile, from original: TargetDraft, thisYear: Int) {
        if name != original.name { p.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let sex, sex != original.sex { p.sex = sex }
        if let heightCm, heightCm != original.heightCm, Self.heights.contains(heightCm) { p.heightCm = heightCm }
        if birthYear != original.birthYear, birthYear.map(Self.birthYears(thisYear).contains) ?? true { p.birthYear = birthYear }
        if activity != original.activity { p.activity = activity }
        if goalWeightKg != original.goalWeightKg, goalWeightKg.map(Self.weights.contains) ?? true { p.goalWeightKg = goalWeightKg }
        if goalBodyFat != original.goalBodyFat, goalBodyFat.map((2.0...70).contains) ?? true { p.goalBodyFat = goalBodyFat }
        if goal != original.goal || pace != original.pace {
            p.goal = goal
            let known = weightKg.flatMap { Self.weights.contains($0) ? $0 : nil }
            switch goal {
            case .lose: p.paceKgPerWeek = known.map(pace.kg)
            case .gain: p.paceKgPerWeek = known.map(Pace.gain.kg)
            case .keep, nil: p.paceKgPerWeek = nil
            }
        }
        if !numbers.sameFood(as: original.numbers), numbers.kcalFits, numbers.splitFits, let kcal = numbers.kcal {
            p.kcalTarget = kcal
            (p.proteinShare, p.carbsShare, p.fatShare) = (numbers.proteinShare, numbers.carbsShare, numbers.fatShare)
        }
        if numbers.steps != original.numbers.steps, numbers.stepsFit { p.stepTarget = numbers.steps }
    }
}
