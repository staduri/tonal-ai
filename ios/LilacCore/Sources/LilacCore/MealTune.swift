import Foundation

/// One meal fitted to its share of the day. The person's foods stay; only amounts change.
public struct MealTune: Equatable, Sendable {
    public enum Problem: Error, Equatable, Sendable {
        /// What is already ticked leaves less than 150 kcal of the meal's share.
        case noRoom
        /// The day's target is under the lowest day Lilac plans for.
        case underLowest
        /// This food has no calories yet, so nothing can add up.
        case unknown(String)
    }

    /// The new amount of every item that was tuned, by item id.
    public var amounts: [UUID: Double]
    /// The meal with those amounts, counting what was left as it is.
    public var got: Macros
    /// The slot's fixed share of the day, the same every day.
    public var goal: Macros
    public var fits: Bool
    /// The amount each tuned item had, so a change in between is noticed.
    public var from: [UUID: Double]

    /// Whether any amount would change.
    public var changes: Bool { amounts.contains { from[$0.key] != $0.value } }
}

public extension MealPlanner {
    /// A slot's fixed part of the day's target. Not what is left today, so the same meal gets the same amounts every day.
    static func goal(for slot: MealSlot, target: Macros) -> Macros { target * (shares[slot] ?? 0) }

    /// What the meal adds up to now. Ticked food counts as eaten.
    static func total(_ meal: Meal) -> Macros {
        meal.items.filter { $0.macrosUnknown != true }.map { $0.isChecked ? $0.eatenMacros : $0.macros }.filter(\.isFinite).total
    }

    /// The amount a food gets when nothing better is known.
    static func typicalAmount(of food: Food) -> Double {
        guard food.quantity > 0, food.macros.isFinite, food.macros.kcal > 0 else { return food.quantity }
        return Portion(food).typical
    }

    /// Only amounts that can move a sensible step: weights and volumes, or whole counts. Half a teaspoon stays half.
    static func canTune(_ i: MealItem) -> Bool {
        guard !i.isChecked, i.macrosUnknown != true, i.quantity.isFinite, i.quantity > 0, i.macros.isFinite, i.macros.kcal > 0 else { return false }
        return Portion.grams(per: i.unit) != nil || i.quantity == i.quantity.rounded()
    }

    /// Changes only the amounts of this meal's untouched foods so it meets its share of `target`. Never adds,
    /// removes or swaps a food. A meal that already meets its share keeps its amounts.
    static func tune(_ meal: Meal, target: Macros) -> Result<MealTune, MealTune.Problem> {
        guard target.isFinite, target.kcal >= lowestDay else { return .failure(.underLowest) }
        if let unknown = meal.items.first(where: { $0.macrosUnknown == true }) { return .failure(.unknown(unknown.name)) }
        let goal = goal(for: meal.slot, target: target)
        let rows = meal.items.filter(canTune)
        let kept = total(Meal(slot: meal.slot, items: meal.items.filter { !canTune($0) }))
        func left(_ p: KeyPath<Macros, Double>) -> Double { max(0, goal[keyPath: p] - kept[keyPath: p]) }
        let room = Macros(kcal: left(\.kcal), protein: left(\.protein), carbs: left(\.carbs), fat: left(\.fat))
        // A snack on a small day is under 150 kcal, so the floor follows the share.
        guard room.kcal >= min(150, goal.kcal * 0.5) else { return .failure(.noRoom) }
        let from = Dictionary(rows.map { ($0.id, $0.quantity) }, uniquingKeysWith: { a, _ in a })
        let now = total(meal)
        guard !rows.isEmpty, !meets(now, goal) else { return .success(MealTune(amounts: from, got: now, goal: goal, fits: meets(now, goal), from: from)) }

        let task = MealTask(day: DayKey(year: 2000, month: 1, day: 1), slots: [meal.slot], goal: room)
        let picks = rows.map { FoodPick(food: Food(id: $0.id, name: $0.name, quantity: $0.quantity, unit: $0.unit, macros: $0.macros), amount: $0.quantity) }
        let over = now.kcal > goal.kcal, short = now.protein < goal.protein * 0.9
        /// What a person would call a small change: each food within half and double of its amount, moving only the way
        /// the share needs. Over on calories, only a protein food may grow, and only while protein is short. Under,
        /// nothing shrinks. A vegetable is never cut to make room.
        func limits(_ size: inout Portion, _ p: FoodPick) {
            let a = p.amount, role = role(p.food)
            // Half and double land on the food's step, so three slices never become one and a half.
            size.least = max(min(size.least, a), (a / 2 / size.step).rounded(.up) * size.step)
            size.most = min(max(size.most, a), a * 2)
            if role == .vegetable || !over { size.least = a }
            if over, !(role == .protein && short) { size.most = a }
        }
        // The smallest change that fits: first holding hard to the person's amounts, then less.
        var out: [FoodPick] = [], got = now
        for keep in [4.0, 1, 0.05] {
            out = tuned([meal.slot: picks], task, keep: keep, bound: limits).choice[meal.slot] ?? []
            got = kept + out.map { $0.food.macros(for: $0.amount) }.total
            if meets(got, goal) { break }
        }
        // A meal these foods can't fit within those limits keeps its amounts, and adding a food is the better advice.
        // It also means fitting twice never moves anything.
        guard out.count == rows.count, meets(got, goal) else { return .success(MealTune(amounts: from, got: now, goal: goal, fits: false, from: from)) }
        // A food the search never moved keeps its exact amount, not one rounded to the step, unless that tips it out.
        let exact = zip(rows, out).map { r, p in
            var size = Portion(p.food)
            limits(&size, FoodPick(food: p.food, amount: r.quantity))
            return p.amount == size.fit(r.quantity) ? r.quantity : p.amount
        }
        func sum(_ amounts: [Double]) -> Macros { kept + zip(rows, amounts).map { $0.macros * ($1 / $0.quantity) }.total }
        let amounts = meets(sum(exact), goal) ? exact : out.map(\.amount)
        let result = Dictionary(zip(rows, amounts).map { ($0.id, $1) }, uniquingKeysWith: { a, _ in a })
        return .success(MealTune(amounts: result, got: sum(amounts), goal: goal, fits: true, from: from))
    }
}

public extension Meal {
    /// Puts tuned amounts in. Changes nothing and returns false when a tuned item is gone, ticked or a different amount since.
    @discardableResult
    mutating func apply(_ t: MealTune) -> Bool {
        for (id, was) in t.from {
            guard let i = items.first(where: { $0.id == id }), !i.isChecked, i.quantity == was else { return false }
        }
        for k in items.indices { if let new = t.amounts[items[k].id], new > 0 { items[k].setQuantity(new) } }
        return true
    }
}

extension Macros {
    var isFinite: Bool { kcal.isFinite && protein.isFinite && carbs.isFinite && fat.isFinite }
}
