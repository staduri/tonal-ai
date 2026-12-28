import Foundation
import LilacCore

/// Building meals: amounts that fit, and planning a day's empty meals.
extension AppStore {
    static let noFoodsToPlan = "Lilac plans from your foods. Add a few with calories to any meal first."

    /// The planner's foods, avoids and habits, the same for the week planner and for one day.
    func mealPlanner(avoids: [String]? = nil, today: DayKey) -> MealPlanner {
        MealPlanner(foods: knownFoods, avoids: avoids ?? profile.avoids ?? [], target: profile.target,
                    past: days.values.filter { $0.day >= today.adding(-60) }, usual: usualWeek)
    }

    /// The amount this food last had at this meal, from this day back four weeks, then the usual week.
    func lastAmount(of food: Food, in slot: MealSlot, upTo day: DayKey) -> Double? {
        let key = HomeFoodList.key(food.name)
        func find(_ meal: Meal?) -> Double? {
            meal?.items.last { HomeFoodList.key($0.name) == key && $0.unit == food.unit && $0.quantity > 0 && $0.quantity.isFinite }?.quantity
        }
        for back in 0...28 {
            if let d = days[day.adding(-back)], let q = find(d.meal(slot)) { return q }
        }
        return find(usualWeek.meals.first { $0.slot == slot })
    }

    /// Puts the tuned amounts into the meal on `day`. Nil, changing nothing, when the meal changed since it was tuned.
    func fit(_ slot: MealSlot, on day: DayKey, with tune: MealTune) -> MealStep? {
        let old = self.day(day)
        var applied = false
        edit(day) { d in d.update(slot) { applied = $0.apply(tune) } }
        guard applied, let now = self.day(day).meal(slot) else { return nil }
        // Says where the meal landed, so a fit is never taken for more than it is.
        let got = MealPlanner.total(now)
        let text = MealPlanner.meets(got, tune.goal) ? "Fits \(slot.name.lowercased()): \(FitLine.numbers(got, tune.goal))" : "Closer: \(FitLine.numbers(got, tune.goal))"
        return MealStep(from: old, to: self.day(day), text: text)
    }

    private func dayPlanner(_ day: DayKey) -> WeekPlanner {
        WeekPlanner(include: [], level: profile.activity, stepTarget: profile.stepTarget, history: PlanHistory(), usual: usualWeek,
                    schedule: schedule, today: today, minute: minute)
    }

    /// Meals on this day the planner may fill: empty, not skipped, nothing ticked, and not long past.
    func emptySlots(on day: DayKey) -> [MealSlot] {
        guard day >= today else { return [] }
        return dayPlanner(day).draft([day], mode: .fill, record: self.day).days.first?.slots ?? []
    }

    enum PlanMealsResult { case planned(MealStep), problem(String) }

    /// Fills the day's empty meals from the person's foods, with Lilac's own rules. Nothing else on the day changes.
    func planEmptyMeals(on day: DayKey) -> PlanMealsResult {
        let meals = mealPlanner(today: today)
        if meals.foods.isEmpty { return .problem(Self.noFoodsToPlan) }
        if let p = meals.problem { return .problem(p.replacingOccurrences(of: ", so this has activities only", with: "")) }
        var draft = dayPlanner(day).draft([day], mode: .fill, record: self.day)
        guard !draft.days.isEmpty else { return .problem("These meals can't be planned any more.") }
        draft.days[0].turn = day.weekday.rawValue
        meals.fill(&draft.days[0])
        guard !draft.days[0].drafted.isEmpty else {
            return .problem(meals.task(for: draft.days[0].now, open: draft.days[0].slots) == nil
                ? "There's no room left for more meals on this day." : "Your foods don't add up to a full day, so no meals are planned.")
        }
        let old = self.day(day)
        let earlier = problem
        problem = nil
        let skipped = applyPlan(draft.changes, week: nil)
        let failed = problem
        problem = earlier
        if let failed { return .problem("Not saved. \(failed)") }
        guard skipped.isEmpty, let step = MealStep(from: old, to: self.day(day), text: "Meals planned") else {
            return .problem("This day changed while planning, so nothing was added.")
        }
        return .planned(step)
    }
}
