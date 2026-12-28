import Foundation
import Testing
@testable import LilacCore

// A made-up Monday and made-up foods throughout.
private let monday = DayKey(year: 2027, month: 1, day: 4)
private let empty = UsualWeek(meals: MealSlot.allCases.map { Meal(slot: $0, items: []) }, days: [])
private let target = Macros(kcal: 2000, protein: 120, carbs: 230, fat: 65)
private let pantry = SampleWeek.foods + [
    Food(name: "Eggs", quantity: 1, unit: "pc", macros: Macros(kcal: 72, protein: 6.3, carbs: 0.4, fat: 4.8)),
    Food(name: "Greek Yogurt", quantity: 100, unit: "g", macros: Macros(kcal: 73, protein: 10, carbs: 4, fat: 2)),
    Food(name: "Rice", quantity: 100, unit: "g", macros: Macros(kcal: 360, protein: 7, carbs: 79, fat: 0.6)),
    Food(name: "Lentils", quantity: 100, unit: "g", macros: Macros(kcal: 350, protein: 25, carbs: 60, fat: 1)),
]

private func planner(_ include: Set<ActivityKind> = [.strength, .run, .bike, .walk], level: ActivityLevel? = .active, history: PlanHistory = .init(), usual: UsualWeek = empty,
                     steps: Int? = nil, today: DayKey = monday, minute: Int = 480) -> WeekPlanner {
    WeekPlanner(include: include, level: level, stepTarget: steps, history: history, usual: usual, schedule: Schedule(), today: today, minute: minute)
}
private func foods(_ foods: [Food] = pantry, avoids: [String] = [], target: Macros = target, usual: UsualWeek = empty) -> MealPlanner {
    MealPlanner(foods: foods, avoids: avoids, target: target, past: [], usual: usual)
}
private func workout(custom: Bool? = nil, sending: Bool? = nil) -> TonalDraft {
    var d = TonalDraft(title: "Mine", exercises: [])
    (d.custom, d.sending) = (custom, sending)
    return d
}
private func training(_ d: WeekDraft) -> [PlannedActivity] { d.days.flatMap(\.now.activities).filter(\.kind.isTraining) }
private func done(_ ago: Int, _ kinds: ActivityKind...) -> DayRecord {
    DayRecord(day: monday.adding(-ago), meals: [], activities: kinds.map { PlannedActivity(kind: $0, minutes: 45, status: .done) })
}

@Suite struct WeekLayoutTests {
    @Test(arguments: [(ActivityLevel?.none, 2, 2), (.sitting, 2, 1), (.light, 2, 2), (.active, 3, 2), (.veryActive, 4, 2)])
    func sessionsFollowTheLevel(_ level: ActivityLevel?, _ strength: Int, _ cardio: Int) {
        let d = planner(level: level).draft(monday.week, mode: .fill, record: empty.makeDay)
        let all = training(d)
        #expect(all.count { $0.kind == .strength } == strength && all.count(where: \.kind.isCardio) == cardio)
        #expect(d.days.contains { !$0.now.activities.contains(where: \.kind.isTraining) })
        #expect(d.days.allSatisfy { $0.now.activities.contains { $0.kind == .walk } })
    }

    @Test func theSameMusclesAreNeverBackToBack() {
        for level in ActivityLevel.allCases {
            let d = planner(level: level).draft(monday.week, mode: .fill, record: empty.makeDay)
            let lifts = d.days.compactMap { x in x.now.activities.first { $0.kind == .strength }.map { (x.id, Set($0.target.muscles)) } }
            for (a, b) in zip(lifts, lifts.dropFirst()) where a.0.days(until: b.0) == 1 { #expect(a.1.isDisjoint(with: b.1)) }
        }
    }

    @Test func onlyWhatWasAskedFor() {
        #expect(training(planner([.swim], level: .active).draft(monday.week, mode: .fill, record: empty.makeDay)).map(\.kind) == [.swim, .swim])
        #expect(planner([], level: .active).draft(monday.week, mode: .fill, record: empty.makeDay).changes.isEmpty)
    }

    @Test func neverMoreThanOneAboveTheRecentWeek() {
        // Two sessions a week in two of the weeks; the empty weeks don't pull it down.
        let h = PlanHistory(days: [done(1, .strength), done(3, .run), done(15, .strength), done(17, .strength)], recorded: [], steps: [], today: monday)
        #expect(h.weekly == 2)
        #expect(training(planner(level: .veryActive, history: h).draft(monday.week, mode: .fill, record: empty.makeDay)).count == 3)
    }

    @Test func historyCountsASessionOnceWhereverItWasRecorded() {
        let start = monday.adding(-1).date(minute: 600)
        let watch = RecordedWorkout(id: "w", kind: .strength, start: start, end: start.addingTimeInterval(2700))
        let tonal = RecordedWorkout(id: "t", kind: .strength, start: start, end: start.addingTimeInterval(2700), fromTonal: true)
        var no = done(2)
        no.rejectedWorkouts = ["x"]
        let rejected = RecordedWorkout(id: "x", kind: .run, start: no.day.date(minute: 600), end: no.day.date(minute: 640))
        let h = PlanHistory(days: [done(1, .strength), no], recorded: [watch, tonal, rejected], steps: [BodyPoint(day: monday.adding(-1), value: 9000)], today: monday)
        #expect(h.counts == [.strength: 1] && h.weekly == 1)
        #expect(h.steps == nil)  // one day says nothing about a habit
        #expect(PlanHistory(days: [DayRecord](), recorded: [], steps: [], today: monday).weekly == nil)
    }

    @Test func walksGrowTowardsTheStepTarget() {
        let steps = (1...10).map { BodyPoint(day: monday.adding(-$0), value: 5000) }
        let h = PlanHistory(days: [DayRecord](), recorded: [], steps: steps, today: monday)
        #expect(planner(history: h, steps: 8000).walkMinutes == 30)
        #expect(planner(history: h, steps: 40000).walkMinutes == 60)
        #expect(planner(history: h, steps: 4000).walkMinutes == 20)
        #expect(planner(steps: 8000).walkMinutes == 20)
    }

    @Test func whichDaysArePlanned() {
        func days(_ add: Int, _ minute: Int, week: DayKey = monday) -> [DayKey] { WeekPlanner.days(for: week, today: monday.adding(add), minute: minute) }
        #expect(days(0, 480) == monday.week)
        #expect(days(1, 959).first == monday.adding(1))
        #expect(days(1, 960).first == monday.adding(2))
        #expect(days(4, 480).count == 3)
        #expect(days(4, 960) == monday.adding(7).week)
        #expect(days(5, 480) == monday.adding(7).week)
        #expect(days(5, 480, week: monday.adding(7)) == monday.adding(7).week)
        #expect(days(0, 480, week: monday.adding(-7)) == monday.adding(7).week)
    }

    @Test func aShortWeekGetsFewerSessionsAndCountsWhatIsDone() {
        let d = planner(today: monday.adding(3)).draft(Array(monday.week.dropFirst(3)), mode: .fill) { key in
            var r = empty.makeDay(key)
            if key < monday.adding(3) { r.activities = [PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40, status: .done)] }
            return r
        }
        #expect(!training(d).contains { $0.kind == .strength })
        #expect(training(d).count == 1)
    }

    @Test func todayGetsATimeThatIsStillAhead() {
        let p = planner([.strength], level: .veryActive, minute: 15 * 60)
        var d = p.draft(monday.week, mode: .fill, record: empty.makeDay)
        p.setSession(.strength, focus: .fullBody, on: monday, in: &d)
        #expect(d.days[0].now.activities.first?.startMinute == 16 * 60)
        p.setSession(nil, on: monday.adding(1), in: &d)
        p.swap(monday, monday.adding(1), in: &d)
        #expect(d.days[0].now.activities.isEmpty)
        #expect(d.days[1].now.activities.first?.startMinute == nil)
    }

    // MARK: Swapping the person's own sessions

    private static let split = UsualWeek(meals: [], days: [
        ActivityTemplate(weekday: .monday, activities: [PlannedActivity(kind: .strength, focus: .chestTriceps, minutes: 40)]),
        ActivityTemplate(weekday: .wednesday, activities: [PlannedActivity(kind: .strength, focus: .lowerCore, minutes: 40)]),
    ])
    private func swapped() -> (WeekPlanner, WeekDraft) {
        let p = planner(usual: Self.split)
        var d = p.draft(monday.week, mode: .fill, record: Self.split.makeDay)
        for (day, focus) in [(monday, Focus.chestTriceps), (monday.adding(2), .lowerCore)] {
            let i = d.days.firstIndex { $0.id == day }!
            #expect(d.days[i].now.activities.first?.focus == focus)
        }
        p.swap(monday, monday.adding(2), in: &d)
        return (p, d)
    }
    private func ids(_ d: WeekDraft) -> [UUID] { d.days.flatMap(\.now.activities).map(\.id) }

    @Test func aSwapIsSavedWhole() {
        let (_, d) = swapped()
        #expect(d.days[0].now.activities.first?.focus == .lowerCore && d.days[2].now.activities.first?.focus == .chestTriceps)
        #expect(d.links.allSatisfy { $0 == [monday, monday.adding(2)] } && d.links.count == 2)
    }

    @Test func aDayThatChangedUndoesItsSwap() {
        var (_, d) = swapped()
        let strength = training(d).count { $0.kind == .strength }
        var real = Self.split.makeDay(monday)
        real.activities[0].workout = workout(custom: true)
        d.catchUp(on: real, usual: Self.split)
        #expect(d.days[0].now.activities.starts(with: real.activities) && d.days[2].now.activities.first?.focus == .lowerCore)
        #expect(d.days[2].now.activities.contains { $0.kind == .walk } && training(d).count { $0.kind == .strength } == strength)
        #expect(d.links.isEmpty && Set(ids(d)).count == ids(d).count)
    }

    @Test func leavingOutADayUndoesItsSwap() {
        var (_, d) = swapped()
        d.keep { $0 > monday }
        #expect(d.days.first { $0.id == monday.adding(2) }?.now.activities.first?.focus == .lowerCore && d.links.isEmpty)
    }

    @Test func aMealChangeKeepsTheSwap() {
        var (_, d) = swapped()
        var real = Self.split.makeDay(monday)
        real.extras = [ExtraFood(name: "Samosa", amount: "1", macros: Macros(kcal: 260))]
        d.catchUp(on: real, usual: Self.split)
        #expect(d.days[0].now.activities.first?.focus == .lowerCore && d.links.count == 2)
    }

    @Test func aProgramDoesNotBecomeTheUsual() {
        let (p, _) = swapped()
        var following = Self.split.makeDay(monday)
        following.activities[0] = .tonals(id: "w", title: "Week 1", minutes: 30, exercises: [], programID: "p")
        let d = p.draft(monday.week, mode: .fill) { $0 == monday ? following : Self.split.makeDay($0) }
        let usual = d.usual(Self.split).activities(on: .monday).filter { $0.kind == .strength }
        #expect(usual.map(\.focus) == [.chestTriceps] && usual.allSatisfy { $0.workout == nil })
    }
}

@Suite struct WeekDraftSafetyTests {
    private static let usual = SampleWeek.usualWeek

    private func records() -> [DayKey: DayRecord] {
        var all = Dictionary(uniqueKeysWithValues: monday.week.map { ($0, Self.usual.makeDay($0)) })
        // Monday logged, Tuesday built by hand, Wednesday mid-send, Thursday from a program, Friday closed.
        all[monday]!.setStatus(.done, activity: all[monday]!.activities[0].id)
        all[monday]!.eatAll(.breakfast)
        all[monday.adding(1)]!.activities[0].workout = workout(custom: true)
        all[monday.adding(1)]!.update(.dinner) { $0.items[0].setQuantity(999) }
        all[monday.adding(2)]!.activities[0].workout = workout(sending: true)
        all[monday.adding(3)]!.activities = [PlannedActivity(kind: .strength, minutes: 40, programID: "p")]
        all[monday.adding(4)]!.closed = true
        return all
    }

    @Test(arguments: [WeekPlanner.Mode.fill, .replace]) func whatThePersonDidSurvives(_ mode: WeekPlanner.Mode) {
        let before = records(), p = planner(usual: Self.usual), m = foods(usual: Self.usual)
        var d = p.draft(monday.week, mode: mode) { before[$0] ?? Self.usual.makeDay($0) }
        for i in d.days.indices { m.fill(&d.days[i]) }
        let now = Dictionary(uniqueKeysWithValues: d.days.map { ($0.id, $0.now) })
        for i in 0..<5 {
            let key = monday.adding(i)
            #expect(Array(now[key]!.activities.prefix(before[key]!.activities.count)) == before[key]!.activities)
        }
        #expect(now[monday]!.meal(.breakfast) == before[monday]!.meal(.breakfast))
        #expect(now[monday.adding(1)]!.meal(.dinner) == before[monday.adding(1)]!.meal(.dinner))
        #expect(now[monday.adding(4)] == before[monday.adding(4)])
        // Saturday still follows the usual week. Its meals are the person's own amounts, so even "replace" keeps them.
        #expect(now[monday.adding(5)]!.meals == before[monday.adding(5)]!.meals)
        #expect(p.canReplaceMore(d))
    }

    @Test func anAcceptedPlanCanBeReplacedButNotOnceItIsTheirs() {
        let p = planner()
        let d = p.draft(monday.week, mode: .fill, record: empty.makeDay)
        var saved = Dictionary(uniqueKeysWithValues: d.days.map { ($0.id, $0.now) })
        #expect(saved.values.allSatisfy { $0.canReplaceActivities(usual: empty) })
        saved[monday]!.activities[0].minutes += 5
        let again = p.draft(monday.week, mode: .replace) { saved[$0] ?? empty.makeDay($0) }
        #expect(again.days[0].now.activities == saved[monday]!.activities)
    }

    @Test func acceptingTwiceChangesNothing() {
        let p = planner(), m = foods()
        var d = p.draft(monday.week, mode: .fill, record: empty.makeDay)
        for i in d.days.indices { m.fill(&d.days[i]) }
        let saved = Dictionary(uniqueKeysWithValues: d.changes.map { ($0.now.day, $0.now) })
        for i in d.days.indices { d.days[i].rebase(on: saved[d.days[i].id] ?? d.days[i].was, usual: empty) }
        #expect(d.changes.isEmpty)
        var next = p.draft(monday.week, mode: .fill) { saved[$0] ?? empty.makeDay($0) }
        for i in next.days.indices { m.fill(&next.days[i]) }
        #expect(next.changes.isEmpty)
    }

    @Test func aDayThatChangedMeanwhileKeepsTheChange() throws {
        let p = planner([.strength, .walk], level: .veryActive), m = foods()
        var d = p.draft(monday.week, mode: .fill, record: empty.makeDay)
        for i in d.days.indices { m.fill(&d.days[i]) }
        let i = try #require(d.days.firstIndex { $0.now.activities.contains { $0.kind == .strength } })
        let dinner = d.days[i].now.meal(.dinner)
        var changed = d.days[i].was
        let mine = PlannedActivity(kind: .strength, minutes: 30, workout: workout(custom: true))
        changed.activities = [mine]
        changed.update(.lunch) { $0.items = [MealItem(name: "Soup", quantity: 1, unit: "bowl", macros: Macros(kcal: 300))] }
        d.days[i].rebase(on: changed, usual: empty)
        #expect(d.days[i].was == changed)
        #expect(d.days[i].now.activities.map(\.kind) == [.strength, .walk] && d.days[i].now.activities[0] == mine)
        #expect(d.days[i].now.meal(.lunch) == changed.meal(.lunch) && d.days[i].now.meal(.dinner) == dinner)
        #expect(!d.days[i].isOpen)
    }

    @Test func usualWeekTakesOnlySavedDaysAndNoLateStart() {
        let p = planner(minute: 15 * 60)
        var d = p.draft(monday.week, mode: .fill, record: empty.makeDay)
        p.setSession(.strength, focus: .fullBody, on: monday, in: &d)
        let u = d.usual(empty, except: [monday.adding(1)])
        #expect(u.activities(on: .monday).first?.focus == .fullBody && u.activities(on: .monday).first?.startMinute == nil)
        #expect(u.activities(on: .tuesday).isEmpty)
    }
}

@Suite struct MealPlanTests {
    private func filled(_ m: MealPlanner, _ change: (inout DayRecord) -> Void = { _ in }) -> WeekDraft.Day {
        var d = planner([]).draft([monday], mode: .fill) { var r = empty.makeDay($0); change(&r); return r }.days[0]
        m.fill(&d)
        return d
    }

    @Test(arguments: [1400.0, 1600, 2000, 2600]) func anOfflineWeekHitsTheTarget(_ kcal: Double) {
        let m = foods(target: Macros(kcal: kcal, protein: kcal * 0.06, carbs: kcal * 0.115, fat: kcal * 0.0325))
        var d = planner().draft(monday.week, mode: .fill, record: empty.makeDay)
        for i in d.days.indices {
            d.days[i].turn = i
            m.fill(&d.days[i])
            #expect(m.fit(d.days[i].now, open: d.days[i].slots) == .good)
            #expect(d.days[i].now.meals.allSatisfy { !$0.items.isEmpty })
            for item in d.days[i].now.meals.flatMap(\.items) where item.unit == "pc" { #expect(item.quantity == item.quantity.rounded() && item.quantity >= 1) }
            #expect(d.days[i].now.meals.allSatisfy { d.days[i].now.canReplace($0.slot, usual: empty) })
        }
        #expect(Set(d.days.map { $0.now.meal(.dinner)!.items.map(\.name) }).count > 1)
    }

    @Test func oneMealNeverHasTwoOfTheSameKind() {
        func food(_ name: String, _ m: Macros) -> Food { Food(name: name, quantity: 100, unit: "g", macros: m) }
        let two = pantry + [food("Yogurt (Plain)", Macros(kcal: 62, protein: 5, carbs: 6, fat: 2)), food("Yogurt (Greek)", Macros(kcal: 97, protein: 9, carbs: 4, fat: 5))]
        let m = foods(two)
        for turn in 0..<14 {
            var d = filled(m)
            d.turn = turn
            m.fill(&d)
            for meal in d.now.meals { #expect(Set(meal.items.map { $0.name.prefix { $0 != "(" } }).count == meal.items.count) }
        }
    }

    @Test func hardCheeseStaysASliceOrTwo() {
        #expect(Portion(Food(name: "Cheddar", quantity: 100, unit: "g", macros: Macros(kcal: 400, protein: 25, carbs: 1, fat: 33))).most == 40)
        #expect(Portion(Food(name: "Paneer", quantity: 100, unit: "g", macros: Macros(kcal: 300, protein: 18, carbs: 4, fat: 23))).most == 120)
    }

    @Test func skippedAndEatenMealsKeepTheirShare() {
        let m = foods()
        let d = filled(m) { r in
            r.update(.breakfast) { $0.skipped = true }
            r.update(.lunch) { $0.items = [MealItem(name: "Pie", quantity: 1, unit: "pc", macros: Macros(kcal: 700, protein: 40), eaten: 1)] }
        }
        #expect(d.slots == [.snack, .dinner])
        // Three quarters of the day without breakfast, less the 700 already eaten.
        #expect(m.task(for: d.was, open: d.slots)?.goal.kcal == 800)
    }

    @Test func noRoomAndTooLittleLeaveTheDayAlone() {
        let full = filled(foods()) { $0.extras = [ExtraFood(name: "Feast", macros: Macros(kcal: 1950))] }
        #expect(!full.isChanged)
        // One vegetable can't make 1,200 kcal.
        #expect(!filled(foods([SampleWeek.foods.first { $0.name == "Broccoli" }!])).isChanged)
        #expect(foods(target: Macros(kcal: 1100)).problem != nil && foods([]).problem != nil && foods().problem == nil)
    }

    @Test func saysWhenItOnlyCameClose() {
        let m = foods([SampleWeek.foods[0], SampleWeek.foods[3], SampleWeek.foods[8]])
        let d = filled(m)
        guard case .closest(let got) = m.fit(d.now, open: d.slots) else { Issue.record("Expected a near miss"); return }
        #expect(got == d.now.planned)
    }

    @Test func foodsWithoutUsableNumbersStayOut() {
        let odd = [Food(name: "Water", quantity: 100, unit: "ml", macros: .zero), Food(name: "Typo", quantity: 1, unit: "g", macros: Macros(kcal: 380)),
                   Food(name: "Nothing", quantity: 0, unit: "g", macros: Macros(kcal: 10)), Food(name: "Broken", quantity: 1, unit: "pc", macros: Macros(kcal: .nan))]
        #expect(foods(odd).foods.isEmpty)
    }

    @Test func modelAnswersAreCheckedDayByDay() throws {
        let m = foods(), tasks = (0..<4).map { MealTask(day: monday.adding($0), slots: [.breakfast, .dinner], goal: target) }
        let good = #""breakfast":[{"n":0,"amount":60}],"dinner":[{"n":5,"amount":1500},{"n":9,"amount":200.4}]"#
        let reply = """
        {"days":[{"day":0,\(good)},{"day":1,"breakfast":[{"n":99,"amount":60}],"dinner":[{"n":5,"amount":150}]},
        {"day":2,"breakfast":[{"n":0,"amount":-5}],"dinner":[{"n":5,"amount":150}]},{"day":3,"breakfast":[{"n":0,"amount":60}]},{"day":9,\(good)},"odd"]}
        """
        let parsed = try AI.parseWeekMeals(reply, tasks: tasks, foods: m.foods)
        #expect(parsed.keys.sorted() == [monday])
        #expect(throws: AI.Failure.self) { try AI.parseWeekMeals(#"{"days":[{"day":0,"breakfast":[{"n":-1,"amount":1}]}]}"#, tasks: tasks, foods: m.foods) }
        // A kilo and a half of chicken is brought back to a plate.
        let meals = m.meals(for: tasks[0], choice: parsed[monday], turn: 0)
        #expect(meals.flatMap(\.items).allSatisfy { i in let f = m.foods.first { $0.name == i.name }!; return i.quantity <= Portion(f).most && i.macros == f.macros(for: i.quantity) })
    }

    @Test func avoidedFoodsAreNeverSent() {
        let m = foods(avoids: ["fish", "Nuts", "dairy"])
        let names = m.foods.map(\.name)
        #expect(!names.contains("Salmon") && !names.contains("Almonds") && !names.contains("Milk") && !names.contains("Greek Yogurt") && names.contains("Eggs"))
        let prompt = AI.weekMealsPrompt([MealTask(day: monday, slots: [.lunch], goal: target)], foods: m.foods, avoids: ["fish"])
        #expect(!prompt.user.contains("Salmon") && !prompt.user.contains("2027"))
    }
}

@Suite struct HomeFoodTests {
    private let json = Data("""
    [{"name":"Oats","quantity":100,"unit":"g","macros":{"kcal":380,"protein":13,"carbs":67,"fat":7}},{"name":"Odd"},7,
     {"name":" oats ","quantity":50,"unit":"g","macros":{"kcal":1,"protein":0,"carbs":0,"fat":0}},
     {"name":"Bad","quantity":0,"unit":"g","macros":{"kcal":1,"protein":0,"carbs":0,"fat":0}},
     {"name":"Rice","quantity":100,"unit":"g","macros":{"kcal":360,"protein":7,"carbs":79,"fat":1}}]
    """.utf8)

    @Test func oneOddRowDoesNotHideTheRest() {
        #expect(HomeFoodList.decode(json).map(\.name) == ["Oats", "Rice"])
        #expect(HomeFoodList.decode(json).map(\.id) == HomeFoodList.decode(json).map(\.id))
        #expect(HomeFoodList.decode(Data("nope".utf8)).isEmpty)
    }

    @Test func thePersonsVersionWinsAndDeletedOnesStayAway() {
        let home = HomeFoodList.decode(json)
        let own = Food(name: "OATS", quantity: 100, unit: "g", macros: Macros(kcal: 400))
        #expect(HomeFoodList.merged(home: home, own: [own], hidden: []).map(\.name) == ["OATS", "Rice"])
        var renamed = home[0]
        renamed.name = "Porridge"
        #expect(HomeFoodList.merged(home: home, own: [renamed], hidden: []).map(\.name) == ["Porridge", "Rice"])
        // Deleting either version hides the built-in one too.
        for f in [home[0], own, renamed] {
            let hidden = HomeFoodList.hiding(f, home: home, hidden: [])
            #expect(hidden == ["Oats"])
            #expect(HomeFoodList.merged(home: home, own: [], hidden: hidden ?? []).map(\.name) == ["Rice"])
        }
        #expect(HomeFoodList.hiding(own, home: home, hidden: ["oats"]) == nil)
    }

    @Test func avoidedWords() {
        #expect(FoodAvoidance.list("No peanuts, dairy and pork.") == ["No peanuts", "dairy", "pork"])
        #expect(FoodAvoidance.list("nothing").isEmpty && FoodAvoidance.list("").isEmpty)
        #expect(FoodAvoidance.avoids("Crunchy Peanut Butter", ["No peanuts"]) && FoodAvoidance.avoids("Tomato soup", ["tomatoes"]))
        #expect(FoodAvoidance.avoids("Chicken breast", ["vegetarian"]) && !FoodAvoidance.avoids("Chicken breast", ["red meat"]))
        #expect(!FoodAvoidance.avoids("Eggplant", ["eggs"]) && !FoodAvoidance.avoids("Coconut", ["nuts"]) && !FoodAvoidance.avoids("Cheddar", ["almond milk"]))
    }

    @Test(arguments: ["Tree nuts", "Nut allergy", "allergic to nuts", "no nuts please", "nut-free", "severely allergic to tree nuts", "My wife is allergic to nuts", "Can't have nuts", "nuts (allergy)"])
    func aNutAllergyInAnyWords(_ typed: String) {
        for food in ["Walnuts", "Peanut Butter", "Cashews"] { #expect(FoodAvoidance.avoids(food, FoodAvoidance.list(typed)), "\(typed): \(food)") }
        #expect(!FoodAvoidance.avoids("Rice", FoodAvoidance.list(typed)) && !FoodAvoidance.avoids("Coconut", FoodAvoidance.list(typed)))
    }

    @Test func otherWaysToSayIt() {
        func avoids(_ food: String, _ typed: String) -> Bool { FoodAvoidance.avoids(food, FoodAvoidance.list(typed)) }
        #expect(avoids("Peanut Butter", "Peanut allergy") && avoids("Peanuts", "allergic to peanuts") && avoids("Kiwi", "she has a kiwi allergy"))
        #expect(avoids("Cheddar", "lactose intolerant") && avoids("Paneer", "dairy-free") && avoids("Pasta", "coeliac") && avoids("Bread", "gluten free please"))
        #expect(avoids("Lamb curry", "any red meat") && !avoids("Chicken breast", "any red meat") && !avoids("Chicken breast", "goat meat"))
        #expect(avoids("Almond milk", "almond milk") && !avoids("Cheddar", "oat milk") && avoids("Peanut Butter", "peanut butter") && !avoids("Butter", "peanut butter"))
    }
}

@Suite struct FoodFinderTests {
    @Test func localMatchesComeBestFirst() {
        let list = ["Chicken Soup", "Soup", "Brown Rice", "Rice", "Licorice"].map { Food(name: $0, quantity: 1, unit: "pc", macros: Macros(kcal: 1)) }
        #expect(FoodFinder.local("rice", in: list).map(\.name) == ["Rice", "Brown Rice", "Licorice"])
        #expect(FoodFinder.local("200g chick", in: list).map(\.name) == ["Chicken Soup"])
        #expect(FoodFinder.local("two soup and bread", in: list).map(\.name) == ["Chicken Soup", "Soup"])
        #expect(FoodFinder.local(" ", in: list).count == 5 && FoodFinder.local("zzz", in: list).isEmpty)
    }

    @Test func anAnswerToOlderTextIsDropped() {
        var s = FoodSuggestions()
        let asks = ["yo", "12345", "yog", "yogh"].map { s.typed($0) }
        #expect(asks == [false, false, true, true])
        let late = s.accept([pantry[0]], for: "yog")
        #expect(!late && s.foods.isEmpty)
        let fresh = s.accept([pantry[1]], for: "Yogh ")
        #expect(fresh && s.foods == [pantry[1]])
        s.typed("yo")
        #expect(s.foods.isEmpty)
    }

    @Test func onlyKnownFoodsComeBack() throws {
        #expect(try AI.parseFoodMatches(#"{"matches":[1,99,-1,1,"x",0]}"#, foods: pantry) == [pantry[1], pantry[0]])
        #expect(try AI.parseFoodMatches(#"{"matches":[]}"#, foods: pantry).isEmpty)
        #expect(throws: AI.Failure.self) { try AI.parseFoodMatches("  ", foods: pantry) }
    }
}
