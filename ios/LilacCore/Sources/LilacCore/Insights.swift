import Foundation

public struct BodyPoint: Codable, Hashable, Sendable, Identifiable {
    public var day: DayKey
    public var value: Double
    public var id: String { day.description }
    public init(day: DayKey, value: Double) {
        self.day = day
        self.value = value
    }
}

public enum Trend {
    /// Average of the readings in the 7 days ending on each point's day.
    public static func smoothed(_ points: [BodyPoint]) -> [BodyPoint] {
        let sorted = points.sorted { $0.day < $1.day }
        return sorted.map { p in
            let from = p.day.adding(-6)
            let window = sorted.filter { $0.day >= from && $0.day <= p.day }.map(\.value)
            return BodyPoint(day: p.day, value: window.reduce(0, +) / Double(window.count))
        }
    }

    /// Change per week over the last four weeks, from a straight-line fit. Nil without enough spread to mean anything.
    public static func perWeek(_ points: [BodyPoint], asOf today: DayKey) -> Double? {
        let recent = points.filter { $0.day > today.adding(-28) && $0.day <= today }
        guard recent.count >= 4, let first = recent.map(\.day).min(), let last = recent.map(\.day).max(), first.days(until: last) >= 10 else { return nil }
        let xs = recent.map { Double(first.days(until: $0.day)) }, ys = recent.map(\.value)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let varX = xs.map { ($0 - mx) * ($0 - mx) }.reduce(0, +)
        guard varX > 0 else { return nil }
        return zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +) / varX * 7
    }

    /// Too small a pace to name a direction or a date from.
    static let steadyPace = 0.1

    /// The pace in words, with the day the goal is reached only when there is a real pace towards it.
    public static func pace(_ perWeek: Double, current: Double, goal: Double?, from today: DayKey) -> String {
        guard abs(perWeek) >= steadyPace else { return "About steady over the last 4 weeks." }
        let rate = "\(perWeek < 0 ? "Down" : "Up") \(abs(perWeek).formatted(.number.precision(.fractionLength(1)))) kg a week."
        guard let goal, let day = arrival(current: current, goal: goal, perWeek: perWeek, from: today) else { return rate }
        return "\(rate) At this pace you reach \(goal.formatted()) kg around \(day.date().formatted(.dateTime.month(.wide).year()))."
    }

    /// The day the goal is reached at the current pace, when that pace heads there within two years.
    public static func arrival(current: Double, goal: Double, perWeek: Double, from today: DayKey) -> DayKey? {
        let weeks = (goal - current) / perWeek
        guard weeks.isFinite, weeks > 0, weeks < 104 else { return nil }
        return today.adding(Int((weeks * 7).rounded(.up)))
    }
}

public struct WeekSummary: Hashable, Sendable {
    public var sessionsDone = 0
    public var sessionsPlanned = 0
    public var cardioDone = 0
    public var cardioPlanned = 0
    public var walksDone = 0
    public var walksPlanned = 0
    /// Days with enough logged for their totals to mean something.
    public var loggedDays = 0
    /// Yoga, stretching and anything else that isn't strength, cardio or a walk.
    public var otherPlanned = 0
    public var otherDone = 0
    public var elapsedDays = 0
    /// Days with any food logged, extras included.
    public var foodDays = 0
    /// Days food could have been logged on. Today joins once something is.
    public var foodDaysElapsed = 0
    /// Any food planned or logged this week.
    public var hasFood = false
    public var averageKcal: Double?
    public var averageProtein: Double?
    public var extrasKcal = 0.0
    /// Days where everything planned got done. A planned rest day counts.
    public var daysOnPlan = 0

    /// "Not logged" is not "not eaten": days with gaps are left out of the averages.
    public init(days: [DayRecord], today: DayKey) {
        let elapsed = days.filter { $0.day <= today }
        elapsedDays = elapsed.count
        // With no activity all week there is no plan to be on.
        if days.contains(where: { !$0.activities.isEmpty }) {
            daysOnPlan = elapsed.count { d in d.activities.allSatisfy { $0.status == .done } }
        }
        for d in days {
            for a in d.activities {
                let done = a.status == .done
                switch a.kind {
                case .strength: sessionsPlanned += 1; sessionsDone += done ? 1 : 0
                case .walk: walksPlanned += 1; walksDone += done ? 1 : 0
                case _ where a.kind.isCardio: cardioPlanned += 1; cardioDone += done ? 1 : 0
                default: otherPlanned += 1; otherDone += done ? 1 : 0
                }
            }
        }
        hasFood = days.contains { d in Self.hasFoodLogged(d) || d.meals.contains { !$0.items.isEmpty } }
        foodDays = elapsed.count(where: Self.hasFoodLogged)
        foodDaysElapsed = elapsed.count { $0.day < today || Self.hasFoodLogged($0) }
        let logged = elapsed.filter(Self.isLogged)
        loggedDays = logged.count
        if !logged.isEmpty {
            averageKcal = logged.map(\.eaten.kcal).reduce(0, +) / Double(logged.count)
            averageProtein = logged.map(\.eaten.protein).reduce(0, +) / Double(logged.count)
        }
        extrasKcal = elapsed.flatMap(\.extras).map(\.macros.kcal).reduce(0, +)
    }

    /// "5 of 6". Nil when there is no food to log this week, or no day to have logged it on yet.
    public var foodDaysText: String? { hasFood && foodDaysElapsed > 0 ? "\(foodDays) of \(foodDaysElapsed)" : nil }

    /// Something a shared card could show.
    public var isWorthSharing: Bool { sessionsDone + cardioDone + walksDone + otherDone + loggedDays > 0 }

    static func hasFoodLogged(_ d: DayRecord) -> Bool { !d.extras.isEmpty || d.meals.contains(where: \.hasAnyCheck) }

    /// Enough logged for the day's total to mean something.
    public static func isLogged(_ d: DayRecord) -> Bool {
        let meals = d.meals.filter { !$0.items.isEmpty }
        return !meals.isEmpty && meals.allSatisfy { $0.skipped || $0.hasAnyCheck || d.closed }
            && (meals.contains(where: \.hasAnyCheck) || !d.extras.isEmpty)
    }

    /// Facts for the optional AI suggestion. No name, no body measurements.
    public func facts(target: Macros) -> String {
        var lines = ["Strength sessions: \(sessionsDone) of \(sessionsPlanned)", "Cardio: \(cardioDone) of \(cardioPlanned)",
                     "Dog walks: \(walksDone) of \(walksPlanned)", "Days fully logged: \(loggedDays) of \(elapsedDays)"]
        if otherPlanned > 0 { lines.append("Other activities: \(otherDone) of \(otherPlanned)") }
        if let averageKcal, let averageProtein {
            lines.append("Average on logged days: \(Int(averageKcal)) kcal (target \(Int(target.kcal))), \(Int(averageProtein)) g protein (target \(Int(target.protein)))")
        }
        lines.append("Extras beyond the plan: \(Int(extrasKcal)) kcal in total")
        return lines.joined(separator: "\n")
    }
}

/// What the planned meals need, added up across days.
public struct ShoppingItem: Hashable, Sendable, Identifiable {
    public var name: String
    public var unit: String
    public var quantity: Double
    public var id: String { "\(name.lowercased())|\(unit)" }

    public var amount: String {
        let (q, u) = quantity >= 1000 && unit == "g" ? (quantity / 1000, "kg") : quantity >= 1000 && unit == "ml" ? (quantity / 1000, "L") : (quantity, unit)
        return "\(q.formatted(.number.precision(.fractionLength(0...2)))) \(u)"
    }

    /// Meals already eaten or skipped need nothing bought.
    public static func list(for days: [DayRecord]) -> [ShoppingItem] {
        var out: [String: ShoppingItem] = [:]
        for item in days.flatMap(\.meals).filter({ !$0.skipped }).flatMap(\.items) where !item.isChecked {
            let one = ShoppingItem(name: item.name, unit: item.unit, quantity: item.quantity)
            out[one.id, default: ShoppingItem(name: item.name, unit: item.unit, quantity: 0)].quantity += item.quantity
        }
        return out.values.sorted { ($0.name.lowercased(), $0.unit) < ($1.name.lowercased(), $1.unit) }
    }
}

/// Works out the real daily burn from what was logged and what the scale did, then checks the calorie target against it.
public struct EnergyCheck: Hashable, Sendable {
    public var burn: Double
    public var suggested: Double
    public var loggedDays: Int

    /// Nil until there are 14 logged days and a real weight trend in the last four weeks.
    public init?(days: [DayRecord], weights: [BodyPoint], profile: Profile, today: DayKey) {
        let logged = days.filter { $0.day < today && $0.day > today.adding(-28) && WeekSummary.isLogged($0) }
        guard logged.count >= 14, let perWeek = Trend.perWeek(weights, asOf: today), let current = Trend.smoothed(weights).last?.value else { return nil }
        loggedDays = logged.count
        let eaten = logged.map(\.eaten.kcal).reduce(0, +) / Double(logged.count)
        burn = eaten - perWeek * EnergyPlan.kcalPerKg / 7
        // Profiles from before goals were asked for only have a goal weight.
        let gap = (profile.goalWeightKg ?? current) - current
        let goal = profile.goal ?? (abs(gap) < 0.5 ? .keep : gap < 0 ? .lose : .gain)
        let plan = EnergyPlan(burn: burn, goal: goal, pace: TargetDraft.pace(profile, current), sex: profile.sex, heightCm: profile.heightCm, weightKg: current,
                              goalWeightKg: profile.goalWeightKg, maybeMinor: profile.birthYear.map { EnergyPlan.maybeMinor(birthYear: $0, thisYear: today.year) } ?? false)
        // Small steps, because the estimate is noisy, but never a suggestion below what the plan allows.
        let step = min(200, max(-200, plan.kcal - profile.kcalTarget))
        let least = plan.wantedKgPerWeek < 0 ? EnergyPlan.lowest(burn) : plan.limits.isDisjoint(with: [.maybeMinor, .lowWeight]) ? 0 : plan.kcal
        suggested = max(plan.floor, least, ((profile.kcalTarget + step) / 10).rounded() * 10)
    }

    public func isWorthChanging(_ target: Double) -> Bool { abs(suggested - target) >= 75 }
}
