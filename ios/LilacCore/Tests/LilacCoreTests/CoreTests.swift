import Foundation
import Testing
@testable import LilacCore

private let wednesday = DayKey(year: 2026, month: 12, day: 30)
private let sunday = DayKey(year: 2027, month: 1, day: 3)
private func at(_ h: Int, _ m: Int = 0) -> Int { h * 60 + m }

@Suite struct DayKeyTests {
    @Test func weekStartsMonday() {
        #expect(wednesday.weekday == .wednesday)
        #expect(sunday.weekday == .sunday)
        #expect(sunday.weekStart == DayKey(year: 2026, month: 12, day: 28))
        #expect(wednesday.week.last == sunday)
    }

    @Test func arithmeticCrossesMonthsAndClockChanges() {
        #expect(DayKey(year: 2026, month: 2, day: 28).adding(1) == DayKey(year: 2026, month: 3, day: 1))
        var day = DayKey(year: 2026, month: 1, day: 1)
        for _ in 0..<365 { day = day.adding(1) }
        #expect(day == DayKey(year: 2027, month: 1, day: 1))
    }

    @Test func codesAsPlainString() throws {
        let data = try JSONEncoder().encode([wednesday])
        #expect(String(decoding: data, as: UTF8.self) == "[\"2026-12-30\"]")
        #expect(try JSONDecoder().decode([DayKey].self, from: data) == [wednesday])
        #expect(DayKey("2026-13-01") == nil)
    }
}

@Suite struct PlanTests {
    // Expected values worked out by hand from the sample foods, not by this code.
    @Test func planAddsUpEveryIngredient() {
        let day = SampleWeek.usualWeek.makeDay(wednesday)
        #expect(abs(day.planned.kcal - 2092.000) < 0.01)
        #expect(abs(day.planned.protein - 119.350) < 0.01)
        #expect(abs(day.planned.carbs - 271.900) < 0.01)
        #expect(abs(day.planned.fat - 62.370) < 0.01)
    }

    @Test func navyFormula() throws {
        let one = BodyMeasurement(day: wednesday, neck: 40, stomach: 90)
        #expect(abs(try #require(one.navyBodyFat(sex: .male, heightCm: 180)) - 18.367495) < 0.0001)
        let two = BodyMeasurement(day: wednesday, neck: 40, stomach: 90.5)
        #expect(abs(try #require(two.navyBodyFat(sex: .male, heightCm: 180)) - 18.733123) < 0.0001)
        #expect(one.navyBodyFat(sex: .female, heightCm: 165) == nil)
        let female = BodyMeasurement(day: wednesday, neck: 32, stomach: 75, hip: 98)
        #expect((20...35).contains(try #require(female.navyBodyFat(sex: .female, heightCm: 165))))
    }

    @Test func checkingOffCountsOnlyWhatWasEaten() {
        var day = SampleWeek.usualWeek.makeDay(wednesday)
        #expect(day.eaten == .zero)
        day.eatAll(.lunch)
        #expect(abs(day.eaten.kcal - 637.50) < 0.1)
        day.update(.lunch) { $0.items[0].eaten = 25 }
        #expect(abs(day.eaten.kcal - (637.50 - 230.75)) < 0.1)
        day.update(.lunch) { $0.items[0].eaten = nil }
        #expect(day.meal(.lunch)?.isComplete == false)
    }

    @Test func daysAreCopiesOfTheUsualWeek() {
        let usual = SampleWeek.usualWeek
        let a = usual.makeDay(wednesday), b = usual.makeDay(wednesday.adding(7))
        #expect(Set(a.meals.flatMap(\.items).map(\.id)).isDisjoint(with: b.meals.flatMap(\.items).map(\.id)))
        #expect(a.activities.map(\.kind) == [.strength, .bike])
    }
}

@Suite struct NextUpTests {
    let schedule = Schedule()

    private func context(_ day: DayKey) -> NextUpContext {
        NextUpContext(today: SampleWeek.usualWeek.makeDay(day), schedule: schedule, lastWeighIn: day.adding(-1), lastMeasured: day.adding(-1))
    }

    @Test func aFullWednesday() {
        var c = context(wednesday)
        c.lastWeighIn = wednesday.adding(-8)
        let tonal = c.today.activities[0], ride = c.today.activities[1]

        #expect(NextUpEngine.next(c, minute: at(6)) == .weighIn)
        c.lastWeighIn = wednesday
        #expect(NextUpEngine.next(c, minute: at(6)) == .upcomingActivity(tonal, minute: at(6, 45)))
        #expect(NextUpEngine.next(c, minute: at(6, 20)) == .activity(tonal, late: false))
        c.today.activities[0].status = .done
        #expect(NextUpEngine.next(c, minute: at(7, 35)) == .meal(.breakfast))
        c.today.eatAll(.breakfast)
        #expect(NextUpEngine.next(c, minute: at(8, 45)) == .activity(ride, late: false))
        c.today.activities[1].status = .done
        #expect(NextUpEngine.next(c, minute: at(10)) == .upcomingMeal(.lunch, minute: at(12, 30)))
        #expect(NextUpEngine.next(c, minute: at(12, 30)) == .meal(.lunch))
        #expect(NextUpEngine.next(c, minute: at(15)) == .meal(.lunch))
        // Lunch was never logged: it stops asking once the snack window opens.
        #expect(NextUpEngine.next(c, minute: at(15, 45)) == .meal(.snack))
        c.today.eatAll(.snack)
        #expect(NextUpEngine.next(c, minute: at(17)) == .upcomingMeal(.dinner, minute: at(19)))
        c.today.eatAll(.dinner)
        #expect(NextUpEngine.next(c, minute: at(21)) == .closeDay)
        c.today.eatAll(.lunch)
        #expect(NextUpEngine.next(c, minute: at(21)) == .allDone)
    }

    @Test func aFullSunday() {
        var c = context(sunday)
        c.lastMeasured = sunday.adding(-20)
        let run = c.today.activities[0]
        #expect(NextUpEngine.next(c, minute: at(8, 40)) == .activity(run, late: false))
        c.today.activities[0].status = .done
        c.today.eatAll(.breakfast)
        #expect(NextUpEngine.next(c, minute: at(11)) == .measure)
        #expect(NextUpEngine.next(c, minute: at(16, 30)) == .planNextWeek)
        #expect(NextUpEngine.next(c, minute: at(18, 45)) == .meal(.dinner))
        c.today.eatAll(.dinner)
        #expect(NextUpEngine.next(c, minute: at(19, 30)) == .planNextWeek)
        c.nextWeekPlanned = true
        #expect(NextUpEngine.next(c, minute: at(21, 5)) == .closeDay)
    }

    @Test func anEveningWorkoutDoesNotHideDinner() {
        var c = context(wednesday)
        c.today.activities[0].startMinute = at(18)
        c.today.activities[1].status = .done
        #expect(NextUpEngine.next(c, minute: at(18, 15)) == .activity(c.today.activities[0], late: false))
        #expect(NextUpEngine.next(c, minute: at(18, 45)) == .meal(.dinner))
        c.today.eatAll(.dinner)
        #expect(NextUpEngine.next(c, minute: at(19, 15)) == .activity(c.today.activities[0], late: false))
    }

    @Test func laterMovesOnButNeverClaimsTheDayIsDone() {
        var c = context(wednesday)
        c.today.activities = []
        c.later = ["meal-lunch"]
        #expect(NextUpEngine.next(c, minute: at(12, 30)) == .upcomingMeal(.snack, minute: at(16)))
        c.today.eatAll(.breakfast); c.today.eatAll(.snack); c.today.eatAll(.dinner)
        #expect(NextUpEngine.next(c, minute: at(12, 30)) == .meal(.lunch))
    }

    @Test func aBlankPhoneAsksForAPlan() {
        let c = NextUpContext(today: DayRecord(day: wednesday, meals: [], activities: []), schedule: schedule, lastWeighIn: wednesday)
        #expect(NextUpEngine.next(c, minute: at(10)) == .emptyPlan)
    }

    @Test func blankDaysNeverClaimEverythingWasLogged() {
        var c = NextUpContext(today: DayRecord(day: wednesday, meals: [], activities: []), schedule: schedule)
        c.today.extras = [ExtraFood(name: "Chai", macros: .zero)]
        #expect(NextUpEngine.next(c, minute: at(10)) == .emptyPlan)
        // "Later" on the weigh-in moves on instead of showing it again.
        #expect(NextUpEngine.next(c, minute: at(6)) == .weighIn)
        c.later = ["weighIn"]
        #expect(NextUpEngine.next(c, minute: at(6)) == .emptyPlan)
        // With a usual week it's a day off, not a new phone.
        c.hasUsual = true
        #expect(NextUpEngine.next(c, minute: at(10)) == .allDone)
        #expect(NextUpEngine.isEmpty(c.today))
    }

    @Test func widgetFilesFromBeforeHasUsualStillOpen() throws {
        let old = NextUpContext(today: DayRecord(day: wednesday, meals: [], activities: []), schedule: schedule)
        let data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains("hasUsual"))
        #expect(try JSONDecoder().decode(NextUpContext.self, from: data) == old)
    }

    @Test func remindersStayUnderTheSystemCapAndSkipDoneThings() {
        var days = (0..<14).map { SampleWeek.usualWeek.makeDay(wednesday.adding($0)) }
        days[0].eatAll(.lunch)
        let all = ReminderPlanner.reminders(days: days, schedule: schedule, now: wednesday, minute: at(10)) { _ in false }
        #expect(all.count <= ReminderPlanner.cap)
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(!all.contains { $0.id == "\(wednesday)-meal-lunch" })
        #expect(all.allSatisfy { $0.day > wednesday || $0.minute > at(10) })
        #expect(Dictionary(grouping: all, by: \.day).values.allSatisfy { $0.count <= 6 })
        #expect(all.contains { $0.kind == .planWeek && $0.day == sunday })
    }
}

@Suite struct TonalTests {
    let movements: [TonalMovement] = ["Chest", "Triceps", "Shoulders", "Back", "Biceps", "Quads", "Glutes"].flatMap { g in
        (0..<6).map { TonalMovement(id: "\(g)-\($0)", name: "\(g) move \($0)", muscleGroups: [g]) }
    } + [TonalMovement(id: "floor", name: "Push up", muscleGroups: ["Chest"], onMachine: false),
         TonalMovement(id: "old", name: "Old press", muscleGroups: ["Chest"], active: false)]

    @Test func setsAlternateWithinABlock() {
        let a = ExercisePick(movement: movements[0], sets: 3, amount: 10, block: 5)
        let b = ExercisePick(movement: movements[6], sets: 2, amount: 12, block: 5)
        var timed = movements[7]; timed.countReps = false
        let c = ExercisePick(movement: timed, sets: 1, amount: 30, block: 9)
        let sets = TonalWorkoutBuilder.sets(for: [a, b, c])
        let uneven = TonalWorkoutBuilder.sets(for: [b, a])
        #expect(uneven.filter { $0.round == 3 }.map(\.blockStart) == [true])
        #expect(sets.map(\.movementId) == ["Chest-0", "Triceps-0", "Chest-0", "Triceps-0", "Chest-0", "Triceps-1"])
        #expect(sets.map(\.blockNumber) == [0, 0, 0, 0, 0, 1])
        #expect(sets.map(\.blockStart) == [true, false, true, false, true, true])
        #expect(sets.map(\.round) == [1, 1, 2, 2, 3, 1])
        #expect(sets[5].prescribedDuration == 30 && sets[5].prescribedReps == nil)
    }

    @Test func builderStaysOnFocusAndVariesByWeek() throws {
        let one = try #require(TonalWorkoutBuilder.build(WorkoutTarget(.chestTriceps), minutes: 40, movements: movements, seed: 1))
        #expect(one.exercises.count == 8)
        #expect(Set(one.exercises.map(\.movementID)).count == 8)
        #expect(one.exercises.allSatisfy { ["Chest", "Triceps", "Shoulders"].contains($0.muscles[0]) })
        #expect(!one.exercises.contains { ["floor", "old"].contains($0.movementID) })
        #expect(one.exercises.map(\.movementID) == TonalWorkoutBuilder.build(WorkoutTarget(.chestTriceps), minutes: 40, movements: movements, seed: 1)?.exercises.map(\.movementID))
        #expect((2...9).contains { TonalWorkoutBuilder.build(WorkoutTarget(.chestTriceps), minutes: 40, movements: movements, seed: $0)?.exercises.map(\.movementID) != one.exercises.map(\.movementID) })
        let light = try #require(TonalWorkoutBuilder.build(WorkoutTarget(.chestTriceps), minutes: 40, movements: movements, seed: 1, light: true))
        #expect(light.totalSets < one.totalSets)
        #expect(TonalWorkoutBuilder.build(WorkoutTarget(.lowerCore), minutes: 40, movements: [], seed: 1) == nil)
    }

    @Test func movementsDecodeWithMissingFields() throws {
        let m = try JSONDecoder().decode(TonalMovement.self, from: Data(#"{"id":"x","name":"Row","muscleGroups":null,"skillLevel":"?"}"#.utf8))
        #expect(m.muscleGroups.isEmpty && !m.onMachine)
    }
}

@Suite struct AITests {
    @Test func extrasAreValidated() throws {
        let items = try AI.parseExtras("""
        ```json
        {"items":[{"name":"Samosa","amount":"2","kcal":520,"protein":9,"carbs":58,"fat":28},
        {"name":"Chai","kcal":5,"protein":4,"carbs":12,"fat":4},{"name":"","kcal":10},{"name":"Bad","kcal":-5}]}
        ```
        """)
        #expect(items.map(\.name) == ["Samosa", "Chai"])
        #expect(items[1].macros.kcal == 100)
        #expect(items.allSatisfy { $0.estimated })
        #expect(throws: AI.Failure.unusable) { try AI.parseExtras("        ") }
    }

    @Test func workoutsCannotInventMovements() throws {
        let pool = (0..<5).map { TonalMovement(id: "m\($0)", name: "Move \($0)", muscleGroups: ["Chest"]) }
        let draft = try AI.parseWorkout(#"{"exercises":[{"n":0,"sets":9,"amount":100,"block":0},{"n":0,"sets":3,"amount":10},{"n":99,"sets":3,"amount":10},{"n":1,"sets":3,"amount":10,"block":0},{"n":2,"sets":3,"amount":10}]}"#, target: WorkoutTarget(.chestTriceps), candidates: pool)
        #expect(draft.exercises.map(\.movementID) == ["m0", "m1", "m2"])
        #expect(draft.exercises[0].sets == 5 && draft.exercises[0].amount == 20)
        #expect(throws: AI.Failure.unusable) { try AI.parseWorkout(#"{"exercises":[{"n":50,"sets":3,"amount":10}]}"#, target: WorkoutTarget(.chestTriceps), candidates: pool) }
    }
}

@Suite struct MatchingTests {
    let noon = Date(timeIntervalSince1970: 1_798_000_000)

    @Test func watchAndTonalRecordsOfOneSessionCountOnce() {
        let day = SampleWeek.usualWeek.makeDay(wednesday)
        let watch = RecordedWorkout(id: "watch", kind: .strength, start: noon, end: noon + 2700, kcal: 300)
        let tonal = RecordedWorkout(id: "tonal", kind: .strength, start: noon + 60, end: noon + 2500, fromTonal: true)
        let first = WorkoutMatcher.apply([watch], to: day)
        #expect(first.activities[0].status == .done && first.activities.count == 2)
        // Tonal's record arrives later: still one session, now with Tonal's id.
        let second = WorkoutMatcher.apply([watch, tonal], to: first)
        #expect(second.activities.count == 2 && second.activities[0].completion?.externalID == "tonal")
        #expect(WorkoutMatcher.apply([watch, tonal], to: second) == second)
        let both = WorkoutMatcher.apply([watch, tonal], to: day)
        #expect(both.activities[0].completion?.source == .tonal)
        #expect(both.activities[0].completion?.kcal == 300)
    }

    @Test func offPlanTrainingIsAddedButStrollsAreNot() {
        let day = SampleWeek.usualWeek.makeDay(sunday)
        let swim = RecordedWorkout(id: "s", kind: .swim, start: noon, end: noon + 1800)
        let stroll = RecordedWorkout(id: "w", kind: .walk, start: noon + 9000, end: noon + 10_800)
        let out = WorkoutMatcher.apply([swim, stroll], to: day)
        #expect(out.activities.map(\.kind) == [.run, .swim])
        #expect(out.activities.map(\.status) == [.planned, .done])
        #expect(WorkoutMatcher.apply([swim, stroll], to: out) == out)
    }

    @Test func untickingASyncedWorkoutSticks() {
        let ride = RecordedWorkout(id: "r", kind: .bike, start: noon, end: noon + 1700)
        var day = WorkoutMatcher.apply([ride], to: SampleWeek.usualWeek.makeDay(wednesday))
        day.setStatus(.planned, activity: day.activities[1].id)
        #expect(WorkoutMatcher.apply([ride], to: day) == day)
        #expect(day.activities[1].status == .planned)
    }

    @Test func numbersComeBackAfterAReload() {
        let ride = RecordedWorkout(id: "r", kind: .bike, start: noon, end: noon + 1700, km: 5)
        let day = WorkoutMatcher.apply([ride], to: SampleWeek.usualWeek.makeDay(wednesday))
        let reloaded = day.withoutHealthData()
        #expect(reloaded.activities[1].status == .done && reloaded.activities[1].completion?.km == nil)
        #expect(WorkoutMatcher.apply([ride], to: reloaded) == day)
    }

    @Test func aManualTickPicksUpItsRecordingInsteadOfDuplicating() {
        var day = SampleWeek.usualWeek.makeDay(wednesday)
        day.activities[1].status = .done
        day.activities[1].completion = Completion(source: .manual)
        let ride = RecordedWorkout(id: "r", kind: .bike, start: noon, end: noon + 1700, km: 5)
        let out = WorkoutMatcher.apply([ride], to: day)
        #expect(out.activities.count == 2 && out.activities[1].completion?.km == 5)
    }
}

@Suite struct InsightTests {
    @Test func unloggedDaysDoNotDragDownAverages() {
        var days = wednesday.week.map { SampleWeek.usualWeek.makeDay($0) }
        for slot in MealSlot.allCases { days[0].eatAll(slot) }
        days[1].eatAll(.breakfast)
        let s = WeekSummary(days: days, today: wednesday)
        #expect(s.loggedDays == 1 && s.elapsedDays == 3)
        #expect(abs((s.averageKcal ?? 0) - 2092.000) < 0.1)
        #expect(s.sessionsPlanned == 3 && s.cardioPlanned == 3 && s.walksPlanned == 2)
    }

    @Test func paceAndArrival() throws {
        let points = (0..<4).map { BodyPoint(day: wednesday.adding(-21 + $0 * 7), value: 70 - Double($0) * 0.5) }
        let pace = try #require(Trend.perWeek(points, asOf: wednesday))
        #expect(abs(pace + 0.5) < 0.0001)
        #expect(Trend.arrival(current: 68.5, goal: 64, perWeek: pace, from: wednesday) == wednesday.adding(63))
        #expect(Trend.arrival(current: 68.5, goal: 64, perWeek: 0.2, from: wednesday) == nil)
        #expect(Trend.perWeek(Array(points.prefix(2)), asOf: wednesday) == nil)
    }
}

@Suite struct BackupTests {
    private func archive() -> Archive {
        var day = SampleWeek.usualWeek.makeDay(wednesday)
        day.activities[1].status = .done
        day.activities[1].completion = Completion(source: .health, externalID: "h", minutes: 30, kcal: 250, km: 5)
        return Archive(createdAt: Date(timeIntervalSince1970: 1_800_000_000), profile: Profile(name: "T"), schedule: Schedule(),
                       usualWeek: SampleWeek.usualWeek, foods: SampleWeek.foods, days: [day],
                       measurements: [BodyMeasurement(day: wednesday, neck: 40)], plannedWeeks: [wednesday.weekStart])
    }

    @Test func roundTripsWithoutHealthNumbers() throws {
        let key = RecoveryKey(), original = archive()
        let sealed = try BackupFile.seal(original, key: key)
        #expect(sealed.range(of: Data("Oats".utf8)) == nil)
        let typed = try #require(RecoveryKey(key.description.lowercased().replacingOccurrences(of: "-", with: " ")))
        let back = try BackupFile.open(sealed, key: typed)
        #expect(back == original.withoutHealthData())
        #expect(back.days[0].activities[1].status == .done)
        #expect(back.days[0].activities[1].completion?.kcal == nil)
    }

    @Test func wrongKeyAndDamageAreToldApart() throws {
        var sealed = try BackupFile.seal(archive(), key: RecoveryKey())
        #expect(throws: BackupError.wrongKey) { try BackupFile.open(sealed, key: RecoveryKey()) }
        #expect(throws: BackupError.notABackup) { try BackupFile.open(Data("hello".utf8), key: RecoveryKey()) }
        sealed[sealed.count - 20] ^= 1
        #expect(throws: BackupError.self) { try BackupFile.open(sealed, key: RecoveryKey()) }
        #expect(RecoveryKey("short") == nil)
    }

    @Test func onlyOldBackupsExpire() {
        let names = (0..<20).map { BackupFile.name(for: wednesday.adding($0), phone: "A1") } + ["holiday.jpg", "Lilac B2 2020-01-01.lilacbackup"]
        let gone = BackupFile.expired(names.shuffled(), phone: "A1")
        #expect(gone.count == 6 && gone.first == BackupFile.name(for: wednesday, phone: "A1") && gone.allSatisfy { $0.hasPrefix("Lilac A1") })
    }
}

@Suite struct RecipeTests {
    let json = #"{"name":"Palak paneer","servings":"4","macros":{"calories":"400 kcal","protein":"20","carbs":12,"fat":30},"ingredients":[{"name":"Paneer","amount":"400","unit":"g"},{"name":"Spinach","amount":1,"unit":"lb"},{"name":"Onion","amount":2,"unit":null},{"name":"Salt","notes":"to taste"}]}"#

    @Test func amountsBecomeOnePortion() throws {
        let r = try JSONDecoder().decode(ImportedRecipe.self, from: Data(json.utf8))
        #expect(r.servings == 4 && r.macros?.kcal == 400 && r.macros?.protein == 20)
        let rows = r.portion(of: 4)
        #expect(rows.map(\.quantity) == [100, 113, 0.5, 1])
        #expect(rows.map(\.unit) == ["g", "g", "pc", "portion"])
        #expect(rows.allSatisfy { $0.macrosUnknown == true })
    }

    @Test func estimatesScaleToTheRecipeTotal() throws {
        let rows = try JSONDecoder().decode(ImportedRecipe.self, from: Data(json.utf8)).portion(of: 4)
        let filled = try AI.applyIngredients(#"{"items":[{"n":0,"grams":100,"kcal":280,"protein":18,"carbs":4,"fat":22},{"n":1,"grams":113,"kcal":26},{"n":2,"grams":55,"kcal":14},{"n":3,"grams":1,"kcal":0},{"n":9,"kcal":99}]}"#, to: rows, total: Macros(kcal: 400))
        #expect(abs(filled.map(\.macros).total.kcal - 400) < 0.01)
        #expect(filled[2].unit == "g" && filled[2].quantity == 55)
        let partial = try AI.applyIngredients(#"{"items":[{"n":0,"kcal":280}]}"#, to: rows, total: Macros(kcal: 400))
        #expect(partial[0].macros.kcal == 280 && partial[1].macrosUnknown == true)
    }

    @Test func zeroNutritionMeansUnknown() throws {
        let r = try JSONDecoder().decode(ImportedRecipe.self, from: Data(#"{"name":"X","servings":null,"macros":{"calories":"0"}}"#.utf8))
        #expect(r.macros == nil && r.servings == nil && r.ingredients.isEmpty)
    }
}

@Suite struct ResearchIdeasTests {
    @Test func shoppingListAddsUpDaysAndSkipsWhatIsEaten() throws {
        var days = [0, 1, 2].map { SampleWeek.usualWeek.makeDay(wednesday.adding($0)) }
        let broccoli = { (d: [DayRecord]) in ShoppingItem.list(for: d).first { $0.name.lowercased().contains("broccoli") }?.quantity }
        #expect(try #require(broccoli(days)) == 900)
        days[0].eatAll(.lunch)
        days[1].update(.dinner) { $0.skipped = true }
        #expect(try #require(broccoli(days)) == 600)
        #expect(ShoppingItem(name: "Broccoli", unit: "g", quantity: 1200).amount.hasSuffix("kg"))
    }

    @Test func energyCheckReadsBurnFromFoodAndWeight() throws {
        var p = Profile(goalWeightKg: 64, kcalTarget: 2000)
        let days = (1...20).map { back in
            var d = SampleWeek.usualWeek.makeDay(wednesday.adding(-back))
            for s in MealSlot.allCases { d.eatAll(s) }
            return d
        }
        // Losing 0.35 kg a week on 2092 kcal means burning about 385 kcal more than that.
        let weights = (0...20).map { BodyPoint(day: wednesday.adding(-$0), value: 70 + 0.05 * Double($0)) }
        let e = try #require(EnergyCheck(days: days, weights: weights, profile: p, today: wednesday))
        #expect(abs(e.burn - (2092.000 + 385)) < 1)
        #expect((2080...2100).contains(e.suggested) && e.suggested <= p.kcalTarget + 200)
        p.sex = .female
        p.kcalTarget = 1000
        #expect(try #require(EnergyCheck(days: days, weights: weights, profile: p, today: wednesday)).suggested >= 1200)
        #expect(EnergyCheck(days: Array(days.prefix(10)), weights: weights, profile: p, today: wednesday) == nil)
    }

    @Test func restDaysCountAsOnPlan() {
        let rest = DayRecord(day: wednesday.adding(-1), meals: [], activities: [])
        let missed = DayRecord(day: wednesday, meals: [], activities: [PlannedActivity(kind: .walk, minutes: 30)])
        #expect(WeekSummary(days: [rest, missed], today: wednesday).daysOnPlan == 1)
    }
}

@Suite struct UsualWeekChangeTests {
    @Test func aNewUsualMealReachesDaysWithABuiltWorkoutButNotOneOffs() throws {
        let old = SampleWeek.usualWeek
        var new = old
        let i = try #require(new.meals.firstIndex { $0.slot == .lunch })
        new.meals[i].items[0].setQuantity(80)

        var built = old.makeDay(wednesday)
        built.activities[0].workout = TonalDraft(title: "Chest + Triceps", exercises: [])
        built.activities[0].workout?.tonalID = "abc"
        let moved = built.following(new, insteadOf: old)
        #expect(moved.meal(.lunch)?.items[0].quantity == 80)
        #expect(moved.activities == built.activities)

        var oneOff = old.makeDay(wednesday)
        oneOff.update(.lunch) { $0.items.removeLast() }
        #expect(oneOff.following(new, insteadOf: old).meal(.lunch) == oneOff.meal(.lunch))
        var eaten = old.makeDay(wednesday)
        eaten.eatAll(.lunch)
        #expect(eaten.following(new, insteadOf: old) == eaten)
    }

    @Test func aNewUsualDayLeavesDoneAndBuiltSessionsAlone() {
        let old = SampleWeek.usualWeek
        var new = old
        let swim = PlannedActivity(kind: .swim, minutes: 30)
        new.days = new.days.map { $0.weekday == .wednesday ? ActivityTemplate(weekday: .wednesday, activities: [$0.activities[0], swim]) : $0 }
        var day = old.makeDay(wednesday)
        day.update(.lunch) { $0.items.removeLast() }
        #expect(day.following(new, insteadOf: old).activities.map(\.kind) == [.strength, .swim])
        day.setStatus(.done, activity: day.activities[1].id)
        #expect(day.following(new, insteadOf: old).activities == day.activities)
    }

    @Test func anUnsavedDayHasTheSameIdsEveryTime() {
        #expect(SampleWeek.usualWeek.makeDay(wednesday) == SampleWeek.usualWeek.makeDay(wednesday))
        #expect(SampleWeek.usualWeek.makeDay(wednesday).activities[0].id != SampleWeek.usualWeek.makeDay(sunday).activities[0].id)
    }
}

@Suite struct ReviewRegressionTests {
    let noon = Date(timeIntervalSince1970: 1_798_000_000)
    var watch: RecordedWorkout { RecordedWorkout(id: "watch", kind: .strength, start: noon, end: noon + 2700, kcal: 300) }
    var tonal: RecordedWorkout { RecordedWorkout(id: "tonal", kind: .strength, start: noon + 60, end: noon + 2500, fromTonal: true) }

    @Test func tonalBeingOfflineAddsNoSecondSession() {
        let both = WorkoutMatcher.apply([watch, tonal], to: SampleWeek.usualWeek.makeDay(wednesday))
        let offline = WorkoutMatcher.apply([watch], to: both.withoutHealthData())
        #expect(offline.activities.count == 2 && offline.activities[0].completion?.externalID == "tonal")
        #expect(offline.activities[0].completion?.source == .tonal)
    }

    @Test func untickedOrRemovedSessionsStayGone() {
        var day = WorkoutMatcher.apply([watch, tonal], to: SampleWeek.usualWeek.makeDay(wednesday))
        day.setStatus(.planned, activity: day.activities[0].id)
        #expect(WorkoutMatcher.apply([watch], to: day) == day)
        let swim = RecordedWorkout(id: "s", kind: .swim, start: noon, end: noon + 1800)
        var off = WorkoutMatcher.apply([swim], to: SampleWeek.usualWeek.makeDay(wednesday))
        off.remove(activity: off.activities[2].id)
        #expect(WorkoutMatcher.apply([swim], to: off).activities.count == 2)
    }
}

@Suite struct ProductTests {
    @Test func barcodesAreCheckedAndPadded() {
        #expect(Barcode.normalize("016000275287") == "0016000275287")
        #expect(Barcode.normalize("0016000275287") == "0016000275287")
        #expect(Barcode.normalize("3017624010701") == "3017624010701")
        #expect(Barcode.normalize("3017624010702") == nil)
        #expect(Barcode.normalize("0000000000000") == nil)
        #expect(Barcode.normalize("hello") == nil)
        #expect(Barcode.normalize("96385074") == "96385074")
        // UPC-E 0 425261 4 is the short form of 0 42100 00526 4.
        #expect(Barcode.normalize("04252614") == "0042100005264")
    }

    @Test func aProductBecomesOneServing() {
        let json = #"{"status":1,"product":{"product_name":"Cheerios","brands":"Cheerios","serving_quantity":39,"serving_quantity_unit":"g","nutrition_data_per":"100g","nutriments":{"energy-kcal_100g":358.97,"proteins_100g":"12.82","carbohydrates_100g":74.36,"fat_100g":6.41}}}"#
        let d = OpenFoodFacts.parse(Data(json.utf8), barcode: "0016000275287")
        #expect(d == FoodDraft(name: "Cheerios", quantity: 39, unit: "g", kcal: 140, protein: 5, carbs: 29, fat: 2.5, barcode: "0016000275287"))
        #expect(d?.isComplete == true)
    }

    @Test func missingProductsAndNumbersAreNotInvented() {
        #expect(OpenFoodFacts.parse(Data(#"{"status":0}"#.utf8), barcode: "1") == nil)
        let d = OpenFoodFacts.parse(Data(#"{"status":1,"product":{"product_name":"Lentils","brands":"Tata, X","nutriments":{"energy_100g":1464}}}"#.utf8), barcode: "1")
        #expect(d?.name == "Lentils (Tata)" && d?.kcal == 350 && d?.quantity == 100)
        #expect(d?.missing == ["protein", "carbs", "fat"] && d?.isComplete == false)
    }

    @Test func aClearLabelNeedsNoMorePhotos() throws {
        let r = try AI.parseLabel(#"{"name":"Cottage Cheese (Acme)","amount":170,"unit":"g","kcal":90,"protein":18,"carbs":5,"fat":0,"unclear":[],"photo_needed":""}"#)
        #expect(r.ask == nil && r.draft.kcal == 90 && r.draft.quantity == 170)
    }

    @Test func anUnclearLabelAsksForAnotherPhoto() throws {
        let r = try AI.parseLabel(#"{"name":null,"amount":30,"unit":"g","kcal":120,"protein":24,"carbs":3,"fat":1,"unclear":["fat"],"photo_needed":"Photograph the top of the label without glare."}"#)
        #expect(r.draft.fat == nil && r.draft.kcal == 120)
        #expect(r.ask == "Couldn't read the fat. Photograph the top of the label without glare.")
        #expect(try AI.parseLabel(#"{"unclear":[]}"#).ask?.hasPrefix("No nutrition label") == true)
        // 900 kcal misread for 90.
        #expect(try AI.parseLabel(#"{"amount":170,"unit":"g","kcal":900,"protein":18,"carbs":5,"fat":0}"#).ask?.contains("don't match") == true)
    }

    @Test func fibreAndSmallNumbersPass() {
        #expect(!FoodDraft(quantity: 28, kcal: 25, protein: 1, carbs: 6, fat: 0).looksWrong)
        #expect(!FoodDraft(quantity: 30, kcal: 70, protein: 4, carbs: 20, fat: 1).looksWrong)
        #expect(FoodDraft(quantity: 10, kcal: 90, protein: 0, carbs: 0, fat: 10).isComplete)
    }

    @Test func foodsSavedBeforeBarcodesStillOpen() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"Egg","quantity":1,"unit":"pc","macros":{"kcal":78,"protein":6,"carbs":1,"fat":5}}"#
        #expect(try JSONDecoder().decode(Food.self, from: Data(old.utf8)).barcode == nil)
    }
}
