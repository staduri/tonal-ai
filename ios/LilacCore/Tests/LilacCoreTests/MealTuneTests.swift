import Foundation
import Testing
@testable import LilacCore

// Made-up foods and targets throughout.
private let day = DayKey(year: 2027, month: 2, day: 1)
private let target = Macros(kcal: 2000, protein: 120, carbs: 230, fat: 65)

private func item(_ name: String, _ q: Double, _ unit: String = "g", kcal: Double, protein: Double = 0, carbs: Double = 0, fat: Double = 0, per: Double = 100) -> MealItem {
    MealItem(name: name, quantity: q, unit: unit, macros: Macros(kcal: kcal, protein: protein, carbs: carbs, fat: fat) * (q / per))
}
private let eggs = item("Eggs", 2, "pc", kcal: 72, protein: 6.3, carbs: 0.4, fat: 4.8, per: 1)
private let oats = item("Oats", 40, kcal: 389, protein: 17, carbs: 66, fat: 7)
private let milk = item("Milk", 200, "ml", kcal: 50, protein: 3.4, carbs: 4.8, fat: 2)
private let rice = item("Rice (cooked)", 150, kcal: 130, protein: 2.7, carbs: 28, fat: 0.3)
private let chicken = item("Chicken breast", 100, kcal: 165, protein: 31, fat: 3.6)
private let yogurt = item("Greek Yogurt", 100, kcal: 73, protein: 10, carbs: 4, fat: 2)

private func tuned(_ meal: Meal, _ t: Macros = target) throws -> MealTune {
    switch MealPlanner.tune(meal, target: t) {
    case .success(let r): return r
    case .failure(let p): Issue.record("Refused: \(p)"); throw p
    }
}
private func applied(_ meal: Meal, _ t: MealTune) -> Meal {
    var m = meal
    let ok = m.apply(t)
    #expect(ok)
    return m
}

@Suite struct MealTuneTests {
    @Test func tuneKeepsCountedUnitsWhole() throws {
        let meal = Meal(slot: .breakfast, items: [eggs, oats, milk])
        let t = try tuned(meal)
        #expect(t.changes)
        let n = try #require(t.amounts[eggs.id])
        #expect(n == n.rounded() && n >= 1)
        #expect(t.goal == target * 0.25)
    }

    @Test(arguments: [1500.0, 1800]) func oddCountsStayWholeWhenCut(_ kcal: Double) throws {
        let bread = item("Bread", 5, "slice", kcal: 80, protein: 3, carbs: 14, fat: 1, per: 1)
        for pb in [30.0, 40, 50] {
            let meal = Meal(slot: .breakfast, items: [bread, item("Peanut butter", pb, kcal: 588, protein: 25, carbs: 20, fat: 50)])
            let t = try tuned(meal, Macros(kcal: kcal, protein: kcal * 0.2 / 4, carbs: kcal * 0.5 / 4, fat: kcal * 0.3 / 9))
            let n = try #require(t.amounts[bread.id])
            #expect(n == n.rounded())
        }
    }

    @Test func tuneNeverSwapsOrAddsFoods() throws {
        let meal = Meal(slot: .lunch, items: [rice, chicken, yogurt])
        let after = applied(meal, try tuned(meal))
        #expect(after.items.map(\.id) == meal.items.map(\.id))
        #expect(after.items.map(\.name) == meal.items.map(\.name))
        #expect(after.items.map(\.unit) == meal.items.map(\.unit))
        #expect(after != meal)
    }

    @Test func tuneProteinHeavyTargetRaisesProteinFood() throws {
        let meal = Meal(slot: .lunch, items: [rice, chicken])
        let heavy = Macros(kcal: 2000, protein: 200, carbs: 150, fat: 60)
        let t = try tuned(meal, heavy)
        #expect(try #require(t.amounts[chicken.id]) > chicken.quantity)
        #expect(t.got.protein > MealPlanner.total(meal).protein)
    }

    @Test func tuneSingleFoodMeal() throws {
        let meal = Meal(slot: .snack, items: [item("Greek Yogurt", 150, kcal: 73, protein: 10, carbs: 4, fat: 2)])
        let t = try tuned(meal, Macros(kcal: 2000, protein: 100, carbs: 250, fat: 65))
        #expect(t.fits)
        #expect(abs(t.got.kcal - 200) <= 14)
        #expect(MealPlanner.meets(MealPlanner.total(applied(meal, t)), t.goal))
        // More than double is no longer the person's meal, so 100 g can't become 270.
        #expect(!(try tuned(Meal(slot: .snack, items: [yogurt]), Macros(kcal: 2000, protein: 100, carbs: 250, fat: 65))).changes)
    }

    @Test func tuneLeavesMacrosUnknownItemsUntouched() {
        var dates = MealItem(name: "Dates", quantity: 2, unit: "pc", macros: .zero)
        dates.macrosUnknown = true
        let meal = Meal(slot: .snack, items: [yogurt, dates])
        #expect(MealPlanner.tune(meal, target: target) == .failure(.unknown("Dates")))
        #expect(!MealPlanner.canTune(dates))
    }

    @Test func tuneLeavesCheckedItemsAndCountsThem() throws {
        var ticked = oats
        ticked.eaten = 50
        let meal = Meal(slot: .breakfast, items: [ticked, yogurt])
        let t = try tuned(meal)
        #expect(t.amounts[ticked.id] == nil && t.from[ticked.id] == nil)
        // The ticked oats count as eaten: 50 g, not the 40 planned.
        let rest = yogurt.macros * (try #require(t.amounts[yogurt.id]) / yogurt.quantity)
        #expect(abs(t.got.kcal - (ticked.eatenMacros.kcal + rest.kcal)) < 0.01)
        #expect(applied(meal, t).items[0] == ticked)
    }

    @Test func tuneUnderLowestDayRefuses() {
        #expect(MealPlanner.tune(Meal(slot: .lunch, items: [rice]), target: Macros(kcal: 1100, protein: 80)) == .failure(.underLowest))
        #expect(MealPlanner.tune(Meal(slot: .lunch, items: [rice]), target: Macros(kcal: .nan)) == .failure(.underLowest))
    }

    @Test func aSnackOnASmallDayCanStillBeFitted() throws {
        let big = item("Greek Yogurt", 300, kcal: 73, protein: 10, carbs: 4, fat: 2)
        let t = try tuned(Meal(slot: .snack, items: [big]), Macros(kcal: 1200, protein: 90, carbs: 120, fat: 40))
        #expect(t.fits)
        #expect(try #require(t.amounts[big.id]) < 300)
    }

    @Test func tuneNoRoom() {
        var big = item("Granola", 120, kcal: 400, protein: 10, carbs: 60, fat: 15)
        big.eaten = 120
        #expect(MealPlanner.tune(Meal(slot: .breakfast, items: [big, yogurt]), target: target) == .failure(.noRoom))
    }

    @Test func tuneKeepsOutOfRangeAmountAsStart() throws {
        let lots = item("Rice (cooked)", 400, kcal: 130, protein: 2.7, carbs: 28, fat: 0.3)
        let meat = item("Chicken breast", 300, kcal: 165, protein: 31, fat: 3.6)
        let meal = Meal(slot: .dinner, items: [lots, meat])
        let t = try tuned(meal, Macros(kcal: 2600, protein: 220, carbs: 300, fat: 90))
        // The plate is bigger than a usual portion; it moves down from 400 g, not up from 250.
        #expect(t.changes)
        #expect(try #require(t.amounts[lots.id]) > 250)
        #expect(t.fits)
    }

    @Test func tuneSkipsFractionalUnknownUnits() throws {
        let oil = item("Olive oil", 0.5, "tsp", kcal: 40, fat: 4.5, per: 1)
        let meal = Meal(slot: .lunch, items: [rice, chicken, oil])
        let t = try tuned(meal)
        #expect(t.amounts[oil.id] == nil)
        #expect(applied(meal, t).items[2] == oil)
        #expect(MealPlanner.canTune(item("Dates", 2, "pc", kcal: 66, carbs: 18, per: 1)))
    }

    @Test func sameMealSameAmountsEveryDay() throws {
        let a = Meal(slot: .breakfast, items: [eggs, oats, milk])
        let b = Meal(slot: .breakfast, items: a.items.map { $0.freshCopy() })
        let (x, y) = (try tuned(a), try tuned(b))
        #expect(a.items.map { x.amounts[$0.id] } == b.items.map { y.amounts[$0.id] })
        // Once fitted, fitting again changes nothing.
        #expect(!(try tuned(applied(a, x))).changes)
    }

    @Test func aMealThatCannotFitMovesLittleAndOnlyOnce() throws {
        // A 40%-protein day: dinner needs 70 g of protein that these foods can't give without an absurd plate.
        let meal = Meal(slot: .dinner, items: [item("Potatoes", 300, kcal: 87, protein: 1.9, carbs: 20, fat: 0.1),
                                               item("Salmon", 150, kcal: 208, protein: 20, fat: 13),
                                               item("Broccoli", 150, kcal: 35, protein: 2.8, carbs: 7, fat: 0.4),
                                               item("Olive Oil", 10, kcal: 88, fat: 10, per: 10)])
        let t = try tuned(meal, Macros(kcal: 2000, protein: 200, carbs: 150, fat: 67))
        #expect(!t.fits && !t.changes, "These foods can't fit, so nothing moves")
        let again = try tuned(applied(meal, t), Macros(kcal: 2000, protein: 200, carbs: 150, fat: 67))
        #expect(!again.changes, "Fitting twice must change nothing")
    }

    @Test func anOverShareLunchMovesEachFoodTheRightWay() throws {
        var lunch = SampleWeek.meals[1]
        lunch.items[0].setQuantity(150)  // a heavy hand on the pasta
        let t = try tuned(lunch, Macros(kcal: 2000, protein: 200, carbs: 150, fat: 67))
        #expect(t.fits)
        let (pasta, sauce, chicken, broccoli) = (lunch.items[0], lunch.items[1], lunch.items[2], lunch.items[3])
        #expect(t.amounts[pasta.id]! < 150 && t.amounts[pasta.id]! >= 75)
        #expect(t.amounts[sauce.id]! <= sauce.quantity)
        #expect(t.amounts[chicken.id]! >= chicken.quantity && t.amounts[chicken.id]! <= chicken.quantity * 2)
        #expect(t.amounts[broccoli.id] == broccoli.quantity)
        #expect(!(try tuned(applied(lunch, t), Macros(kcal: 2000, protein: 200, carbs: 150, fat: 67))).changes)
    }

    @Test func applyStopsWhenTheMealChangedSince() throws {
        let meal = Meal(slot: .lunch, items: [rice, chicken])
        let t = try tuned(meal)
        var changed = meal
        changed.items[1].setQuantity(180)
        let before = changed
        var ok = changed.apply(t)
        #expect(!ok && changed == before)
        changed = meal
        changed.items[0].eaten = 150
        ok = changed.apply(t)
        #expect(!ok)
    }

    @Test func undoPutsBackOnlyWhileTheMealIsUnchanged() throws {
        let old = DayRecord(day: day, meals: [Meal(slot: .lunch, items: [rice, chicken])], activities: [])
        var record = old
        let t = try tuned(old.meal(.lunch)!)
        record.update(.lunch) { $0.apply(t) }
        let step = try #require(MealStep(from: old, to: record, text: "Amounts fitted"))
        var later = record
        later.update(.lunch) { $0.items[0].eaten = 10 }
        #expect(!step.canUndo(in: later))
        step.undo(in: &later)
        #expect(later.meal(.lunch)?.items[0].eaten == 10)
        step.undo(in: &record)
        #expect(record == old)
    }
}

@Suite struct PlanMealsTests {
    private let usual = UsualWeek(meals: [Meal(slot: .breakfast, items: [eggs, oats]), Meal(slot: .lunch, items: []), Meal(slot: .snack, items: []), Meal(slot: .dinner, items: [])], days: [])
    private var planner: MealPlanner { MealPlanner(foods: SampleWeek.foods, avoids: [], target: target, past: [], usual: usual) }
    private func week(_ mode: WeekPlanner.Mode, today: DayKey = day) -> WeekPlanner {
        WeekPlanner(include: [], level: nil, stepTarget: nil, history: PlanHistory(), usual: usual, schedule: Schedule(), today: today, minute: 0)
    }

    @Test func replaceKeepsUsualMeals() {
        var first = week(.fill).draft([day], mode: .fill, record: usual.makeDay)
        planner.fill(&first.days[0])
        let saved = first.days[0].now
        #expect(saved.meal(.lunch)?.items.isEmpty == false)
        var again = week(.replace).draft([day], mode: .replace) { _ in saved }
        #expect(!again.days[0].slots.contains(.breakfast))
        // Lilac's own lunch may be planned again; the usual breakfast is the person's.
        #expect(again.days[0].slots.contains(.lunch))
        planner.fill(&again.days[0])
        #expect(again.days[0].now.meal(.breakfast) == saved.meal(.breakfast))
        // A usual meal whose amounts were changed is the person's too.
        var mine = saved
        mine.update(.breakfast) { $0.items[0].setQuantity(3) }
        #expect(!week(.replace).draft([day], mode: .replace) { _ in mine }.days[0].slots.contains(.breakfast))
    }

    @Test func planDayMealsOnlyAddsNoActivities() {
        var record = usual.makeDay(day)
        record.activities = [PlannedActivity(kind: .run, minutes: 30)]
        var d = week(.fill).draft([day], mode: .fill) { _ in record }
        #expect(d.days[0].slots == [.lunch, .snack, .dinner])
        planner.fill(&d.days[0])
        let now = d.days[0].now
        #expect(now.activities == record.activities)
        #expect(now.meal(.breakfast) == record.meal(.breakfast))
        #expect([MealSlot.lunch, .dinner].allSatisfy { now.meal($0)?.items.isEmpty == false })
        #expect(Set(now.autoMeals?.map(\.slot) ?? []) == Set(d.days[0].drafted.map(\.slot)))
        let step = MealStep(from: record, to: now, text: "Meals planned")
        var undone = now
        step?.undo(in: &undone)
        #expect(undone == record)
    }

    @Test func applyPlanSkipsDayChangedAfterDraft() {
        var d = week(.fill).draft([day, day.adding(1)], mode: .fill, record: usual.makeDay)
        for i in d.days.indices { planner.fill(&d.days[i]) }
        var changed = usual.makeDay(day)
        changed.extras = [ExtraFood(name: "Tea", macros: Macros(kcal: 20))]
        let current = { (k: DayKey) in k == day ? changed : usual.makeDay(k) }
        #expect(WeekDraft.stale(d.changes, today: day, current: current) == [day])
        // A day that has passed is left alone too.
        #expect(WeekDraft.stale(d.changes, today: day.adding(1), current: usual.makeDay) == [day])
    }
}
