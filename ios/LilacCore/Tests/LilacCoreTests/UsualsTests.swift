import Foundation
import Testing
@testable import LilacCore

private let today = DayKey(year: 2026, month: 12, day: 30)

private func item(_ name: String, _ planned: Double, eaten: Double?, unit: String = "g") -> MealItem {
    MealItem(name: name, quantity: planned, unit: unit, macros: Macros(kcal: planned * 2), eaten: eaten)
}

private func day(_ ago: Int, _ meals: [Meal] = [], _ activities: [PlannedActivity] = [], extras: [ExtraFood] = []) -> DayRecord {
    DayRecord(day: today.adding(-ago), meals: meals, activities: activities, extras: extras)
}

private func breakfast(_ items: MealItem...) -> Meal { Meal(slot: .breakfast, items: items) }
private func done(_ kind: ActivityKind, _ minutes: Int = 30, focus: Focus? = nil) -> PlannedActivity {
    PlannedActivity(kind: kind, focus: focus, minutes: minutes, status: .done)
}
private let nothing = UsualWeek(meals: MealSlot.allCases.map { Meal(slot: $0, items: []) }, days: [])

@Suite struct UsualsCountTests {
    @Test func countsOnlyLoggedMealsAndOnlyWhatWasEaten() throws {
        let u = Usuals(days: [
            day(1, [breakfast(item("Oats", 70, eaten: 70), item("Milk", 200, eaten: nil))]),
            day(2, [breakfast(item("oats ", 70, eaten: 90), item("Milk", 200, eaten: 0))]),
            day(3, [breakfast(item("Oats", 70, eaten: nil))]),                       // never logged
            day(4, [breakfast(item("Oats", 70, eaten: 80))]),
            DayRecord(day: today.adding(-5), meals: [Meal(slot: .breakfast, items: [item("Oats", 70, eaten: nil)], skipped: true)], activities: []),
            day(0, [breakfast(item("Eggs", 2, eaten: 2))]),                          // today is still going
            day(8, [breakfast(item("Eggs", 2, eaten: 2))]),                          // outside the week
        ], today: today, window: .week)
        #expect(u.loggedDays == 4)
        let s = try #require(u.slots.first)
        #expect(u.slots.count == 1 && s.meals == 3)
        #expect(s.foods.map(\.times) == [3])
        #expect(s.foods[0].item.quantity == 80 && s.foods[0].item.macros.kcal == 160)
        #expect(!s.foods[0].item.isChecked)
    }

    @Test func windowsReachBackExactlyTheirLength() {
        let days = [1, 7, 8, 14, 15, 30, 31].map { day($0, [breakfast(item("Oats", 70, eaten: 70))]) }
        #expect(Usuals.Window.allCases.map { Usuals(days: days, today: today, window: $0).loggedDays } == [2, 4, 6])
    }

    @Test func sameFoodTwiceInAMealIsOneFood() {
        let u = Usuals(days: [day(1, [breakfast(item("Milk", 100, eaten: 100), item("Milk", 50, eaten: 50))])], today: today, window: .week)
        #expect(u.slots[0].foods.map(\.times) == [1])
        #expect(u.slots[0].foods[0].item.quantity == 150 && u.slots[0].foods[0].item.macros.kcal == 300)
    }

    @Test func pastMealsGroupByFoodAndKeepTheLatestAmounts() {
        let u = Usuals(days: [
            day(3, [breakfast(item("Oats", 70, eaten: 70))]),
            day(1, [breakfast(item("Oats", 70, eaten: 50))]),
            day(2, [breakfast(item("Eggs", 2, eaten: 2, unit: "pc"))]),
        ], today: today, window: .week)
        #expect(u.slots[0].pastMeals.map(\.day) == [today.adding(-1), today.adding(-2)])
        #expect(u.slots[0].pastMeals[0].times == 2 && u.slots[0].pastMeals[0].items[0].quantity == 50)
    }

    @Test func activitiesCountPerWeekdayAndTwoWalksStayApart() throws {
        let days = [7, 14, 21].map { day($0, [], [done(.walk, 20), done(.walk, 40), PlannedActivity(kind: .run, minutes: 30)]) }
        let u = Usuals(days: days, today: today, window: .month)
        let w = try #require(u.weekdays.first)
        #expect(u.weekdays.count == 1 && w.weekday == today.weekday && w.logged == 3)
        #expect(w.activities.map(\.times) == [3, 3])
        #expect(w.activities.map(\.activity.minutes).sorted() == [20, 40])
        #expect(u.kinds.map(\.days) == [3])
    }

    @Test func emptyStaysEmpty() {
        let u = Usuals(days: [], today: today, window: .month)
        #expect(u.loggedDays == 0 && u.slots.isEmpty && u.facts.isEmpty)
        #expect(u.summary == "Nothing is logged here yet.")
        #expect(u.mealSuggestions(for: SampleWeek.usualWeek).isEmpty && u.activitySuggestions(for: SampleWeek.usualWeek).isEmpty)
    }
}

@Suite struct UsualsSuggestionTests {
    private func eaten(_ n: Int, _ items: [MealItem]) -> [DayRecord] { (1...n).map { day($0, [Meal(slot: .breakfast, items: items)]) } }

    @Test func needsFourMeals() {
        let plate = [item("Oats", 70, eaten: 70)]
        #expect(Usuals(days: eaten(3, plate), today: today, window: .week).mealSuggestions(for: nothing).isEmpty)
        #expect(Usuals(days: eaten(4, plate), today: today, window: .week).mealSuggestions(for: nothing).count == 1)
    }

    @Test func showsEveryChangeAndSettlesOnceAccepted() throws {
        let u = Usuals(days: eaten(5, [item("Oats", 70, eaten: 90), item("Milk", 200, eaten: 205), item("Banana", 1, eaten: 1, unit: "pc"), item("Almonds", 30, eaten: nil)]), today: today, window: .week)
        let usual = nothing.replacing(Meal(slot: .breakfast, title: "Porridge", items: [item("Oats", 70, eaten: nil), item("Milk", 200, eaten: nil), item("Almonds", 30, eaten: nil)]))
        let s = try #require(u.mealSuggestions(for: usual).first)
        #expect(s.changes.map(\.kind) == [.change, .remove, .add])
        #expect(s.changes.map(\.text) == ["Oats, 70 g to 90 g", "Almonds", "Banana, 1 pc"])
        #expect(s.changes[1].evidence == "In 0 of 5 logged breakfasts")
        #expect(s.kept == ["Milk"])
        #expect(s.meal.items.map(\.quantity) == [90, 200, 1] && s.meal.title == nil)
        let after = usual.replacing(s.meal)
        #expect(after.meals.map(\.slot) == MealSlot.allCases)
        #expect(u.mealSuggestions(for: after).isEmpty)
    }

    @Test func oneCommonIngredientIsNotAMeal() {
        let days = (1...6).map { n in day(n, [breakfast(item("Olive Oil", 10, eaten: 10), item("Dish \(n)", 100, eaten: 100), item("Side \(n)", 50, eaten: 50))]) }
        #expect(Usuals(days: days, today: today, window: .week).mealSuggestions(for: nothing).isEmpty)
    }

    @Test func aFreshlyChangedUsualIsNotArguedBack() {
        // Oats for weeks, then a new usual of eggs, or of less oats.
        let old = (4...20).map { day($0, [breakfast(item("Oats", 70, eaten: 70))]) }
        let eggs = (1...3).map { day($0, [breakfast(item("Eggs", 2, eaten: 2, unit: "pc"))]) }
        let less = (1...3).map { day($0, [breakfast(item("Oats", 50, eaten: 50))]) }
        #expect(Usuals(days: old + eggs, today: today, window: .month).mealSuggestions(for: nothing.replacing(breakfast(item("Eggs", 2, eaten: nil, unit: "pc")))).isEmpty)
        #expect(Usuals(days: old + less, today: today, window: .month).mealSuggestions(for: nothing.replacing(breakfast(item("Oats", 50, eaten: nil)))).isEmpty)
        let runs = [14, 21, 28].map { day($0, [], [done(.run)]) } + [day(7, [], [done(.swim)])]
        let swim = nothing.replacing([PlannedActivity(kind: .swim, minutes: 30)], on: today.weekday)
        #expect(Usuals(days: runs, today: today, window: .month).activitySuggestions(for: swim).isEmpty)
    }

    @Test func weekdaysNeedThreeLoggedOnes() throws {
        let days = [7, 14, 21].map { day($0, [], [done(.run, 45)]) }
        #expect(Usuals(days: days, today: today, window: .twoWeeks).activitySuggestions(for: nothing).isEmpty)
        let u = Usuals(days: days, today: today, window: .month)
        let usual = nothing.replacing([PlannedActivity(kind: .swim, minutes: 30)], on: today.weekday)
        let s = try #require(u.activitySuggestions(for: usual).first)
        #expect(s.changes.map(\.kind) == [.remove, .add] && s.activities.map(\.kind) == [.run])
        #expect(s.activities[0].status == .planned && s.activities[0].minutes == 45)
        #expect(u.activitySuggestions(for: usual.replacing(s.activities, on: s.weekday)).isEmpty)
    }

    @Test func doingLessThanPlannedIsNotASuggestion() {
        let days = [7, 14, 21].map { day($0, [], [done(.walk, 20), PlannedActivity(kind: .run, minutes: 30)]) }
        let usual = nothing.replacing([PlannedActivity(kind: .walk, minutes: 20), PlannedActivity(kind: .run, minutes: 30)], on: today.weekday)
        #expect(Usuals(days: days, today: today, window: .month).activitySuggestions(for: usual).isEmpty)
    }
}

@Suite struct MealReuseTests {
    private let past = Usuals.PastMeal(id: "x", day: today.adding(-2), title: "Eggs", items: [item("Eggs", 2, eaten: nil, unit: "pc")], times: 1)

    @Test func replacesAnUntouchedUsualAndUndoes() throws {
        var d = SampleWeek.usualWeek.makeDay(today)
        let before = d
        let r = try #require(MealReuse(past, in: .breakfast, of: d, usual: SampleWeek.usualWeek))
        r.apply(to: &d)
        #expect(d.meal(.breakfast)?.items.map(\.name) == ["Eggs"] && d.meal(.breakfast)?.hasAnyCheck == false)
        #expect(MealReuse(past, in: .breakfast, of: d, usual: SampleWeek.usualWeek) == nil)
        r.undo(in: &d)
        #expect(d == before)
    }

    @Test func aStartedMealOnlyGains() throws {
        var d = SampleWeek.usualWeek.makeDay(today)
        d.update(.breakfast) { $0.items[0].eaten = 70 }
        let r = try #require(MealReuse(past, in: .breakfast, of: d, usual: SampleWeek.usualWeek))
        r.apply(to: &d)
        #expect(d.meal(.breakfast)?.items.map(\.name) == ["Oats", "Milk", "Banana", "Eggs"])
        d.update(.breakfast) { $0.items[1].eaten = 200 }
        r.undo(in: &d)
        #expect(d.meal(.breakfast)?.items.map(\.name) == ["Oats", "Milk", "Banana"])
        #expect(d.meal(.breakfast)?.items[1].eaten == 200)
    }

    @Test func worksWhenTheDayHasNoSuchMeal() throws {
        var d = day(0)
        let r = try #require(MealReuse(adding: past.items, to: .snack, of: d))
        r.apply(to: &d)
        #expect(d.meal(.snack)?.items.count == 1)
        #expect(MealReuse(adding: past.items, to: .snack, of: d) == nil)
    }
}

@Suite struct UsualsSummaryTests {
    private let facts = ["Oats in 5 of 6 logged breakfasts (typically 70 g)", "Chai as an extra on 4 of 7 logged days", "Run on 2 of 7 logged days"]

    @Test func factsHoldOnlyRepeatedThings() {
        let days = (1...3).map { n in day(n, [breakfast(item("Oats\n{1}", 70, eaten: 70), item("Dish \(n)", 100, eaten: 100))], [done(.run)], extras: [ExtraFood(name: "Chai", macros: .zero)]) }
        let u = Usuals(days: days, today: today, window: .week)
        #expect(u.facts == ["Oats 1 in 3 of 3 logged breakfasts (typically 70 g)", "Chai as an extra on 3 of 3 logged days", "Run on 3 of 3 logged days"])
        #expect(u.summary == "Breakfast was mostly Oats 1. Chai was an extra on 3 days. Activity: run on 3 days.")
        #expect(AI.usualsPrompt(u.facts).user.split(separator: "\n").count == 3)
    }

    @Test func fillsFactsIn() throws {
        let text = try AI.parseUsuals(#"{"summary":"you kept coming back to {0}. {1} was there too"}"#, facts: facts)
        #expect(text == "You kept coming back to Oats in 5 of 6 logged breakfasts (typically 70 g). Chai as an extra on 4 of 7 logged days was there too.")
    }

    @Test(arguments: [
        "You kept coming back to {0}, {1} and pizza.",   // a food that isn't there
        "You had {0} and {1} 9 times.",                  // a number of its own
        "You had {0} and {1} nine times.",
        "You had {0} and {7}.",                          // no such fact
        "You had {0} and {0}.",
        "You had {0}.",                                  // too thin
        "You had {0} and {1",
        "You had {0} and {1} \u{2014} so there.",
        "",
    ])
    func refusesAnythingElse(_ summary: String) throws {
        let json = String(decoding: try JSONEncoder().encode(["summary": summary]), as: UTF8.self)
        #expect(throws: AI.Failure.unusable) { try AI.parseUsuals(json, facts: facts) }
    }

    @Test func theExampleInThePromptFollowsItsOwnRules() throws {
        let example = #"{"summary":"You kept coming back to {0} and {4}. Alongside that there was {6}, with {2} on the side."}"#
        #expect(AI.usualsPrompt(facts).system.contains(example))
        #expect(throws: Never.self) { try AI.parseUsuals(example, facts: (0..<7).map { "Fact \($0)" }) }
    }
}
