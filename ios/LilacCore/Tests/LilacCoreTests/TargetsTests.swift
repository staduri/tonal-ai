import Foundation
import Testing
@testable import LilacCore

private let year = 2026

/// A made-up person.
private func draft(_ sex: Sex = .male, height: Double = 180, weight: Double = 80, born: Int = 1986, _ activity: ActivityLevel = .light,
                   _ goal: GoalKind = .lose, goalWeight: Double? = nil, pace: Pace = .steady) -> TargetDraft {
    var d = TargetDraft()
    (d.sex, d.heightCm, d.weightKg, d.birthYear, d.activity, d.goal, d.goalWeightKg, d.pace) = (sex, height, weight, born, activity, goal, goalWeight, pace)
    return d
}

private func suggest(_ d: TargetDraft, _ a: ActivityAverages? = nil) throws -> TargetSuggestion { try #require(d.suggestion(averages: a, thisYear: year)) }

@Suite struct TargetSuggestionTests {
    @Test func formulaForBothSexes() throws {
        // 800 + 1125 - 200 = 1725, then +5 or -161, times 1.375.
        #expect(abs(try suggest(draft(.male)).energy.burn - 1730 * 1.375) < 0.001)
        #expect(abs(try suggest(draft(.female)).energy.burn - 1564 * 1.375) < 0.001)
        #expect(ActivityLevel.allCases.map(\.factor) == [1.2, 1.375, 1.55, 1.725])
    }

    @Test func goalsAndPaces() throws {
        #expect(try suggest(draft(.male, .light, .keep)).numbers.kcal == 2380)
        let steady = try suggest(draft(goalWeight: 75))
        #expect(steady.numbers.kcal == 1940 && steady.energy.limits.isEmpty)
        #expect(abs(steady.energy.kgPerWeek + 0.4) < 0.01)
        #expect(try suggest(draft(pace: .slower)).numbers.kcal == 2160)
        // 0.25% of 80 kg is 220 kcal a day, under the 10% cap.
        #expect(try suggest(draft(.male, .light, .gain)).numbers.kcal == 2600)
    }

    @Test func aCutStopsAtAFifthAndSaysTheRealPace() throws {
        let s = try suggest(draft(weight: 110, .sitting, .lose, pace: .faster))
        #expect(s.energy.limits == [.deficit])
        #expect(s.numbers.kcal! >= s.energy.burn * 0.8 && s.numbers.kcal! < s.energy.burn * 0.8 + 10)
        #expect(abs(s.energy.kgPerWeek) < abs(s.energy.wantedKgPerWeek))
        #expect(s.energy.why.contains("instead of"))
    }

    @Test func anIncreaseStopsAtATenth() {
        let e = EnergyPlan(burn: 1800, goal: .gain, pace: .steady, sex: .male, heightCm: 180, weightKg: 100, goalWeightKg: 110, maybeMinor: false)
        #expect(e.kcal == 1980 && e.limits == [.surplus])
    }

    @Test func floorsForBothSexes() throws {
        let man = try suggest(draft(.male, height: 165, weight: 60, born: 1950, .sitting, .lose))
        #expect(man.numbers.kcal == 1500 && man.energy.limits.contains(.floor))
        let woman = try suggest(draft(.female, height: 160, weight: 60, born: 1960, .sitting, .lose))
        #expect(woman.numbers.kcal == 1200 && woman.energy.limits.contains(.floor))
        // Nothing is promised when the floor is about what the body uses.
        #expect(man.energy.why.contains("hold steady"))
        let small = try suggest(draft(.male, height: 150, weight: 50, born: 1940, .sitting, .keep))
        #expect(small.numbers.kcal == 1500 && small.energy.why.contains("slowly go up"))
    }

    @Test func noCutForMinorsOrAGoalBelowTheHealthyRange() throws {
        for born in [2008, 2010] {
            let s = try suggest(draft(weight: 100, born: born))
            #expect(s.energy.limits.contains(.maybeMinor) && s.energy.wantedKgPerWeek == 0 && s.numbers.kcal! >= s.energy.burn - 5)
        }
        #expect(!(try suggest(draft(born: 2007)).energy.limits.contains(.maybeMinor)))
        // BMI 18.5 at 180 cm is 59.9 kg.
        #expect(try suggest(draft(goalWeight: 59)).energy.limits == [.lowWeight])
        #expect(try suggest(draft(goalWeight: 60)).energy.limits.isEmpty)
        #expect(try suggest(draft(weight: 58)).energy.limits == [.lowWeight])
    }

    @Test func aGoalAlreadyReachedHoldsSteady() throws {
        #expect(try suggest(draft(goalWeight: 85)).energy.limits == [.reached])
        #expect(try suggest(draft(.male, .light, .gain, goalWeight: 70)).energy.limits == [.reached])
        #expect(try suggest(draft(goalWeight: 85)).numbers.kcal == 2380)
    }

    @Test func proteinFatAndCarbs() throws {
        let lose = try suggest(draft()).numbers
        #expect(lose.protein == 144 && lose.fat == 65)
        #expect(lose.carbs == 195) // (1940 - 144 x 4 - 65 x 9) / 4
        #expect(try suggest(draft(.male, .light, .keep)).numbers.protein == 128)
        // Past BMI 25 (81 kg here) more weight doesn't ask for more protein.
        #expect(try suggest(draft(weight: 140)).numbers.protein == 146)
    }

    @Test func proteinStopsAtAThirdOrSoAndFatGivesWayToCarbs() throws {
        let s = try suggest(draft(.female, height: 175, weight: 75, born: 1930, .sitting, .lose)).numbers
        let kcal = try #require(s.kcal), protein = try #require(s.protein), fat = try #require(s.fat), carbs = try #require(s.carbs)
        #expect(kcal == 1200 && protein == 105)
        #expect(protein * 4 <= kcal * 0.35)
        #expect(fat == 45 && carbs == 94) // 0.6 g/kg of 75 kg, already above 30%.
        let small = try suggest(draft(.female, height: 155, weight: 50, born: 1960, .sitting, .lose)).numbers
        #expect(small.kcal == 1200 && small.protein == 90 && small.fat == 35 && small.carbs! >= 130) // 30% would be 40 g.
    }

    @Test func everyBodyGetsNumbersThatAddUp() throws {
        for sex in Sex.allCases { for height in stride(from: 90.0, through: 250, by: 20) { for weight in stride(from: 20.0, through: 400, by: 20) {
            for activity in ActivityLevel.allCases { for goal in GoalKind.allCases { for born in [1920, 1980, 2012] {
                let s = try suggest(draft(sex, height: height, weight: weight, born: born, activity, goal))
                let n = s.numbers
                #expect(n.kcal! >= EnergyPlan.floor(sex) && n.splitFits && n.carbs! >= 0)
                #expect(abs(n.protein! * 4 + n.fat! * 9 + n.carbs! * 4 - n.kcal!) <= 2)
                if s.energy.kgPerWeek < 0 { #expect(n.kcal! >= s.energy.burn * 0.8 - 0.001 || goal != .lose) }
            } } }
        } } }
    }

    @Test func missingDataGivesNoSuggestion() {
        #expect(TargetDraft().missing(thisYear: year) == TargetDraft.Gap.allCases)
        let blanks: [(inout TargetDraft) -> Void] = [{ $0.sex = nil }, { $0.heightCm = nil }, { $0.weightKg = nil }, { $0.birthYear = nil }, { $0.activity = nil }, { $0.goal = nil },
                                                     { $0.birthYear = 199 }, { $0.weightKg = 0 }, { $0.heightCm = 5 }, { $0.weightKg = .infinity }]
        for blank in blanks {
            var d = draft()
            blank(&d)
            #expect(d.suggestion(averages: nil, thisYear: year) == nil && d.missing(thisYear: year).count == 1)
        }
    }
}

@Suite struct ActivityAverageTests {
    private func days(_ n: Int, _ v: Double) -> [BodyPoint] { (0..<n).map { BodyPoint(day: DayKey(year: 2026, month: 11, day: 1).adding($0), value: v) } }

    @Test func levels() {
        func level(_ s: Double?, _ m: Double?) -> ActivityLevel? { ActivityAverages(steps: s, exerciseMinutes: m).level }
        #expect(level(nil, nil) == nil)
        #expect(level(4999, 14) == .sitting && level(5000, 0) == .light && level(1000, 15) == .light)
        #expect(level(7999, 34) == .light && level(8000, nil) == .active && level(nil, 35) == .active)
        #expect(level(30_000, 200) == .active)
    }

    @Test func needsAWeekAndCountsWornDaysAsZero() {
        #expect(ActivityAverages(steps: days(6, 9000), exercise: days(6, 60), wornOn: []).level == nil)
        #expect(ActivityAverages(steps: days(7, 9000), exercise: [], wornOn: []).steps == 9000)
        let worn = Set(days(20, 0).map(\.day))
        #expect(ActivityAverages(steps: [], exercise: days(5, 40), wornOn: worn).exerciseMinutes == 10)
        // Exercise that can't be read is unknown, not zero.
        #expect(ActivityAverages(steps: [], exercise: [], wornOn: worn).exerciseMinutes == nil)
    }

    @Test func steps() {
        func steps(_ s: Double?) -> Int { ActivityAverages(steps: s).suggestedSteps }
        #expect(steps(nil) == 7000 && steps(1200) == 4000 && steps(6240) == 7000 && steps(6300) == 7500)
        #expect(steps(9800) == 10_000 && steps(10_000) == 10_000 && steps(12_340) == 12_500 && steps(.greatestFiniteMagnitude) == 100_000)
    }
}

@Suite struct TargetEditingTests {
    @Test func gramsMoveCarbsAndCaloriesKeepTheSplit() {
        var n = TargetNumbers(kcal: 2000, protein: 150, fat: 60, steps: 7000)
        #expect(n.carbs == 215)
        n.protein = 170
        #expect(n.carbs == 195 && n.fat == 60 && n.kcal == 2000)
        // Typed digit by digit, with nothing in the field for a moment.
        for v in [nil, 1, 10, 100, 1000] as [Double?] { n.kcal = v }
        #expect(n.protein == 85 && n.fat == 30)
        n.protein = 240
        #expect(!n.splitFits && n.carbs == 0)
        n.protein = nil
        #expect(n.protein == nil && !n.splitFits)
    }

    @Test func typedCaloriesGoDownToAThousand() {
        #expect(TargetNumbers(kcal: 1000).kcalFits && !TargetNumbers(kcal: 999).kcalFits && !TargetNumbers().kcalFits && !TargetNumbers(kcal: .nan).kcalFits)
    }

    @Test func onlyChangedFieldsAreSaved() {
        // A split from an older build that never added up to 100%.
        var stored = Profile(name: "Sam", heightCm: 170, goalWeightKg: 65, kcalTarget: 2000, proteinShare: 0.4, carbsShare: 0.2, fatShare: 0.3)
        let original = TargetDraft(stored, weightKg: 70)
        original.apply(to: &stored, from: original, thisYear: year)
        #expect(stored.carbsShare == 0.2 && stored.goal == nil && stored.birthYear == nil && stored.paceKgPerWeek == nil && stored.stepTarget == nil)

        var d = original
        d.activity = .active
        stored.name = "Changed elsewhere"
        d.apply(to: &stored, from: original, thisYear: year)
        #expect(stored.activity == .active && stored.name == "Changed elsewhere" && stored.kcalTarget == 2000 && stored.carbsShare == 0.2)

        d.heightCm = 17
        d.birthYear = 19
        d.numbers.kcal = 200
        d.numbers.steps = 5
        d.apply(to: &stored, from: original, thisYear: year)
        #expect(stored.heightCm == 170 && stored.birthYear == nil && stored.kcalTarget == 2000 && stored.stepTarget == nil)

        d.numbers = TargetNumbers(kcal: 1800, protein: 135, fat: 60, steps: 8000)
        d.apply(to: &stored, from: original, thisYear: year)
        #expect(stored.kcalTarget == 1800 && abs(stored.target.protein - 135) < 0.01 && stored.stepTarget == 8000)
        #expect(abs(stored.proteinShare + stored.carbsShare + stored.fatShare - 1) < 0.0001)
    }

    @Test func savedPaceIsRoundedAndStillFindsItsChoice() {
        for weight in stride(from: 35.0, through: 200, by: 1) {
            for pace in Pace.allCases { #expect(Pace.nearest(pace.kg(for: weight), weight: weight) == pace, "\(weight) \(pace)") }
        }
        var p = Profile()
        var d = TargetDraft(p, weightKg: 83.7)
        let original = d
        (d.goal, d.pace) = (.lose, .faster)
        d.apply(to: &p, from: original, thisYear: year)
        #expect(p.paceKgPerWeek == 0.6 && TargetDraft(p, weightKg: 82).pace == .faster)
    }
}

@Suite struct EnergyCheckRulesTests {
    private let today = DayKey(year: 2026, month: 6, day: 17)

    /// Eats 2,092 kcal a day while holding steady at `weight`.
    private func check(_ p: Profile, weight: Double = 90) throws -> EnergyCheck {
        let days = (1...20).map { back in
            var d = SampleWeek.usualWeek.makeDay(today.adding(-back))
            for s in MealSlot.allCases { d.eatAll(s) }
            return d
        }
        return try #require(EnergyCheck(days: days, weights: (0...20).map { BodyPoint(day: today.adding(-$0), value: weight) }, profile: p, today: today))
    }

    @Test func followsTheChosenPaceCapAndFloor() throws {
        var p = Profile(heightCm: 180, goalWeightKg: 80, kcalTarget: 1800)
        (p.goal, p.paceKgPerWeek) = (.lose, Pace.slower.kg(for: 90))
        // 0.25% of 90 kg is about 250 kcal a day.
        #expect(try check(p).suggested == 1840)
        p.paceKgPerWeek = Pace.faster.kg(for: 90)
        // 740 would be a third; a fifth of 2,092 is the most.
        p.kcalTarget = 1700
        #expect(try check(p).suggested == 1680)
        p.kcalTarget = 1200
        #expect(try check(p).suggested == 1680)
    }

    @Test func neverCutsForMinorsOrALowGoal() throws {
        var p = Profile(heightCm: 180, goalWeightKg: 80, kcalTarget: 1600)
        (p.goal, p.birthYear) = (.lose, 2010)
        #expect(try check(p).suggested == 2090)
        (p.birthYear, p.goalWeightKg) = (1980, 55)
        #expect(try check(p).suggested == 2090)
    }

    @Test func keepingIgnoresAnOldGoalWeight() throws {
        var p = Profile(heightCm: 180, goalWeightKg: 80, kcalTarget: 2090)
        p.goal = .keep
        #expect(try check(p).suggested == 2090)
    }
}
