import Foundation
import Testing
@testable import LilacCore

private let monday = DayKey(year: 2026, month: 3, day: 2)

/// Made-up data. Target: 2000 kcal, 200 g protein.
@Suite struct EverydayFixTests {
    private let profile = Profile(kcalTarget: 2000, proteinShare: 0.4, carbsShare: 0.3, fatShare: 0.3)

    private func act(_ kind: ActivityKind, _ status: ActivityStatus = .planned) -> PlannedActivity { PlannedActivity(kind: kind, minutes: 30, status: status) }

    private func day(_ key: DayKey, protein: Double? = nil, _ activities: [PlannedActivity] = [], extras: [ExtraFood] = []) -> DayRecord {
        let item = MealItem(name: "Rice bowl", quantity: 100, macros: Macros(kcal: 2000, protein: 200), eaten: protein.map { $0 / 2 })
        return DayRecord(day: key, meals: [Meal(slot: .lunch, items: [item])], activities: activities, extras: extras)
    }

    private func input(_ days: [DayRecord], today: DayKey) -> TrendInput {
        TrendInput(today: today, profile: profile, days: Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0) }))
    }

    /// One review per week of the log, looked back on after all of it.
    private func reviews(_ protein: [Double?], _ activities: [PlannedActivity] = []) -> [WeekReview] {
        let days = protein.indices.flatMap { w in (0..<7).map { day(monday.adding(7 * w + $0), protein: protein[w], activities) } }
        let all = input(days, today: monday.adding(7 * protein.count))
        return protein.indices.map { WeeklyCheck.review(monday.adding(7 * $0), all) }
    }

    // MARK: Sessions nobody logged

    @Test func daysNobodyLoggedDontCountAsMissedSessions() {
        let today = monday.adding(7 * 16)
        let days = (0..<112).map { n in day(monday.adding(n), n < 84 ? [act(.strength, .done)] : [act(.strength)]) }
        let quiet = input(days, today: today).findings().first { $0.id == "sessionsDone" }
        #expect(quiet?.points.count == 84)
        #expect(quiet?.outcome == .notEnough(.recent))
        // On a day that was logged, a session left open wasn't done.
        let logged = input([day(monday, protein: 100, [act(.strength)]), day(monday.adding(1), [act(.walk, .skipped), act(.run, .done)])], today: today)
        #expect(logged.findings().first { $0.id == "sessionsDone" }?.points.map(\.value) == [0, 0, 100])
    }

    // MARK: A problem that stays

    @Test func aProblemThatStaysComesBackEveryFourthWeek() {
        let r = reviews(Array(repeating: 82, count: 9))
        #expect(r.indices.filter { !r[$0].warnings.isEmpty } == [0, 4, 8])
        #expect(r[0].warnings.map(\.text) == ["Protein was under your target on all 7 logged days"])
        #expect(r[4].warnings.map(\.text) == ["Protein has been under your target for 5 weeks, about 82 of 200 g a day"])
        #expect(r[8].warnings.map(\.text) == ["Protein has been under your target for 9 weeks, about 82 of 200 g a day"])
        // In between, the page says it quietly. A week that warns doesn't say it twice.
        #expect(r.map(\.still) == [0, 1, 1, 1, 0, 1, 1, 1, 0].map { $0 == 1 ? ["Protein is still under your target"] : [] })
    }

    @Test func theNotificationHasTheRunButNotTheQuietLine() {
        func body(_ weeks: Int) -> String? {
            let sunday = monday.adding(7 * weeks - 1)
            let days = (0..<7 * weeks).map { day(monday.adding($0), protein: 82) }
            return WeeklyCheck.note(for: sunday, options: ReminderOptions(), input(days, today: sunday)).body
        }
        #expect(body(4) == SummaryNote.neutral)
        #expect(body(5) == "Protein has been under your target for 5 weeks, about 82 of 200 g a day.")
    }

    @Test func clearlyWorseWarnsAtOnceAndStartsTheCountAgain() {
        let r = reviews([120, 120, 60, 60, 60, 60, 60])
        #expect(r.indices.filter { !r[$0].warnings.isEmpty } == [0, 2, 6])
        #expect(r[2].warnings.first?.text == "Protein was under your target on all 7 logged days")
        // The average is over the whole run.
        #expect(r[6].warnings.first?.text == "Protein has been under your target for 7 weeks, about 77 of 200 g a day")
    }

    @Test func aRunNeverIncludesAWeekNobodyLogged() {
        let r = reviews([82, nil, 82, 82, 82, 82])
        #expect(r[1].warnings.isEmpty && r[1].still.isEmpty)
        #expect(r[4].warnings.first?.text == "Protein has been under your target for 3 weeks, about 82 of 200 g a day")
        #expect(reviews([82, 200, 82])[2].warnings.first?.text == "Protein was under your target on all 7 logged days")
    }

    @Test func missedSessionsAreWordedWithTheRunToo() {
        let r = reviews(Array(repeating: 200, count: 5), [act(.walk, .skipped)])
        #expect(r.map { $0.warnings.map(\.text) } == [["No dog walks logged, 7 planned"], [], [], [], ["You've logged half or fewer of your planned dog walks for 5 weeks"]])
        #expect(r[1].still == ["You're still logging half or fewer of your planned dog walks"])
        #expect(r[4].warnings[0].detail == "No dog walks logged, 7 planned.")
    }

    // MARK: Days with food

    @Test func foodDaysCountExtrasAndLeaveTodayOutUntilLogged() {
        let snack = ExtraFood(name: "Banana", macros: Macros(kcal: 100))
        let today = monday.adding(3)
        let past = [day(monday, protein: 200), DayRecord(day: monday.adding(1), meals: [], activities: [], extras: [snack]), day(monday.adding(2))]
        func summary(_ days: [DayRecord], _ on: DayKey = today) -> WeekSummary { WeeklyCheck.summary(days: days, today: on) }
        #expect(summary(past + [day(today)]).foodDaysText == "2 of 3")
        #expect(summary(past + [day(today, extras: [snack])]).foodDaysText == "3 of 4")
        #expect(WeeklyCheck.review(monday, input(past + [day(today)], today: today)).summary.foodDaysText == "2 of 3")
        // A finished week has no day left out, and an unlogged first day has nothing to count.
        #expect(WeeklyCheck.review(monday, input((0..<7).map { day(monday.adding($0), protein: $0 == 0 ? 200 : nil) }, today: monday.adding(7))).summary.foodDaysText == "1 of 7")
        #expect(summary([day(monday)], monday).foodDaysText == nil)
        // Someone who only trains isn't told about food.
        #expect(summary([DayRecord(day: monday, meals: [Meal(slot: .lunch, items: [])], activities: [act(.run, .done)])]).foodDaysText == nil)
    }

    @Test func aWeekOfOnlyYogaCanBeShared() {
        func summary(_ s: ActivityStatus) -> WeekSummary { WeekSummary(days: [DayRecord(day: monday, meals: [], activities: [act(.yoga, s)])], today: monday) }
        #expect(summary(.done).isWorthSharing && !summary(.planned).isWorthSharing)
    }

    // MARK: Pace

    @Test func aTinyPaceIsSteadyAndHasNoGoalDate() {
        func pace(_ v: Double, goal: Double? = 65) -> String { Trend.pace(v, current: 70, goal: goal, from: monday) }
        for v in [0, 0.04, -0.04, 0.09, -0.09] { #expect(pace(v) == "About steady over the last 4 weeks.") }
        #expect(pace(0.3) == "Up 0.3 kg a week.")
        #expect(pace(-0.5, goal: nil) == "Down 0.5 kg a week.")
        #expect(pace(-0.5).hasPrefix("Down 0.5 kg a week. At this pace you reach 65 kg around "))
    }

    // MARK: The whole plan

    @Test func aMissedYogaSessionIsNotTheWholePlan() {
        func week(_ yoga: ActivityStatus) -> [DayRecord] {
            (0..<7).map { day(monday.adding($0), $0 < 3 ? [act(.strength, .done)] : $0 == 3 ? [act(.yoga, yoga)] : []) }
        }
        let after = monday.adding(7)
        #expect(WeeklyCheck.review(monday, input(week(.skipped), today: after)).rewards.map(\.text) == ["You did all 3 strength sessions"])
        let all = WeeklyCheck.review(monday, input(week(.done), today: after)).rewards
        #expect(all.map(\.text) == ["You did everything on your plan"])
        #expect(all.first?.detail == "3 strength sessions, 1 other activity.")
    }
}
