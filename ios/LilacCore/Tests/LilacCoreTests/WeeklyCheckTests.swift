import Foundation
import Testing
@testable import LilacCore

private let monday = DayKey(year: 2026, month: 3, day: 2)
private let sunday = DayKey(year: 2026, month: 3, day: 8)
private let after = DayKey(year: 2026, month: 3, day: 9)

/// Made-up weeks. Target: 2000 kcal, 150 g protein.
@Suite struct WeeklyCheckTests {
    private let profile = Profile(goalWeightKg: 65, kcalTarget: 2000, proteinShare: 0.3, carbsShare: 0.4, fatShare: 0.3)

    private func act(_ kind: ActivityKind, _ status: ActivityStatus = .planned, minutes: Double? = nil, auto: Bool = false) -> PlannedActivity {
        PlannedActivity(kind: kind, minutes: 30, status: status, completion: status == .done ? Completion(source: auto ? .health : .manual, minutes: minutes) : nil)
    }

    /// One meal a day with this much protein eaten; nil leaves the day unlogged.
    private func day(_ key: DayKey, protein: Double? = nil, planned: Double = 150, kcal: Double = 2000, _ activities: [PlannedActivity] = []) -> DayRecord {
        let item = MealItem(name: "Rice bowl", quantity: 100, macros: Macros(kcal: kcal, protein: planned), eaten: protein.map { planned > 0 ? 100 * $0 / planned : 100 })
        return DayRecord(day: key, meals: [Meal(slot: .lunch, items: [item])], activities: activities)
    }

    private func input(_ days: [DayRecord], today: DayKey = after) -> TrendInput {
        TrendInput(today: today, profile: profile, days: Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0) }))
    }

    private func week(_ from: DayKey = monday, protein: Double? = 150, _ activities: (Int) -> [PlannedActivity] = { _ in [] }) -> [DayRecord] {
        (0..<7).map { day(from.adding($0), protein: protein, activities($0)) }
    }

    // MARK: Rewards

    @Test func doingThePlanIsRewarded() {
        let r = WeeklyCheck.review(monday, input(week { [1, 3, 5].contains($0) ? [self.act(.strength, .done)] : [] }))
        #expect(r.rewards.first?.text == "You did all 3 strength sessions")
        #expect(r.rewards.contains { $0.text == "Protein reached your target on all 7 logged days" })
        #expect(r.warnings.isEmpty && r.isOver && !r.isEmpty)
        let both = WeeklyCheck.review(monday, input(week { [self.act($0 < 3 ? .strength : .walk, .done)] }))
        #expect(both.rewards.first?.text == "You did everything on your plan")
        #expect(both.rewards.first?.detail == "3 strength sessions, 4 dog walks.")
    }

    @Test func doingMoreThanTheWeekBeforeIsRewarded() {
        let before = week(monday.adding(-7)) { [self.act(.run, $0 < 2 ? .done : .skipped)] }
        let r = WeeklyCheck.review(monday, input(before + week { [self.act(.run, $0 < 5 ? .done : .skipped)] }))
        #expect(r.rewards.first?.text == "You did 5 sessions, up from 2 the week before")
        #expect(r.changes.first == WeekChange(name: "Sessions done", before: "2", now: "5"))
    }

    // MARK: Warnings

    @Test func missedWalksAreNamedWithTheirNumbers() {
        let r = WeeklyCheck.review(monday, input(week { $0 < 4 ? [self.act(.walk)] : [] }))
        #expect(r.warnings.map(\.text) == ["No dog walks logged, 4 planned"])
        #expect(r.warnings[0].tip == nil)
        // One missed session is an ordinary week.
        #expect(WeeklyCheck.review(monday, input(week { $0 < 4 ? [self.act(.walk, $0 == 0 ? .skipped : .done)] : [] })).warnings.isEmpty)
    }

    @Test func lowProteinSaysWhatFollowsFromThePlan() {
        let days = (0..<7).map { day(monday.adding($0), protein: $0 == 6 ? nil : $0 == 0 ? 160 : 100) }
        let r = WeeklyCheck.review(monday, input(days))
        #expect(r.warnings.map(\.text) == ["Protein was under your target on 5 of 6 logged days"])
        #expect(r.warnings[0].detail == "110 g a day on average. Your target is 150 g.")
        // The plan had enough, so there is nothing to conclude about it.
        #expect(r.warnings[0].tip == nil)
        let short = (0..<7).map { day(monday.adding($0), protein: 90, planned: 100) }
        #expect(WeeklyCheck.review(monday, input(short)).warnings.first?.tip?.contains("about 100 g a day") == true)
        // Just under isn't worth a warning.
        #expect(WeeklyCheck.review(monday, input(week(protein: 145))).warnings.isEmpty)
    }

    @Test func missingDataIsNeverAFailure() {
        // Nothing logged all week, sessions left open.
        let silent = WeeklyCheck.review(monday, input(week(protein: nil) { _ in [self.act(.strength), self.act(.walk)] }))
        #expect(silent.warnings.isEmpty && silent.rewards.isEmpty && !silent.isUsed)
        // Some days logged, but the walks sit on the others.
        let partly = (0..<7).map { day(monday.adding($0), protein: $0 < 3 ? 150 : nil, $0 >= 3 ? [act(.walk)] : []) }
        #expect(WeeklyCheck.review(monday, input(partly)).warnings.isEmpty)
        // Three logged days are too few to speak of a week.
        #expect(WeeklyCheck.review(monday, input((0..<7).map { day(monday.adding($0), protein: $0 < 3 ? 40 : nil) })).warnings.isEmpty)
        // Food with unknown calories has no true total.
        var unknown = week(protein: 40)
        for i in unknown.indices { unknown[i].meals[0].items[0].macrosUnknown = true }
        let r = WeeklyCheck.review(monday, input(unknown))
        #expect(r.food == nil && r.warnings.isEmpty && r.summary.averageKcal == nil)
        #expect(WeeklyCheck.review(monday, input([])).isEmpty)
    }

    @Test func aSyncedKindCountsAsMissedOnQuietDays() {
        let days = (0..<7).map { day(monday.adding($0), $0 == 0 ? [act(.run, .done, auto: true)] : $0 < 5 ? [act(.run)] : []) }
        #expect(WeeklyCheck.review(monday, input(days)).warnings.map(\.text) == ["1 of 5 planned runs logged"])
    }

    @Test func theSameWarningNeedsSomethingNew() {
        func low(_ n: Int, _ protein: Double) -> [DayRecord] { week(monday.adding(7 * n), protein: protein) }
        func warns(_ weeks: [[DayRecord]]) -> [Bool] {
            let all = input(weeks.flatMap { $0 }, today: monday.adding(7 * weeks.count))
            return weeks.indices.map { !WeeklyCheck.review(monday.adding(7 * $0), all).warnings.isEmpty }
        }
        #expect(warns([low(0, 120), low(1, 120), low(2, 118)]) == [true, false, false])
        // Clearly worse, or back after a good week.
        #expect(warns([low(0, 120), low(1, 120), low(2, 90)]) == [true, false, true])
        #expect(warns([low(0, 120), low(1, 150), low(2, 120)]) == [true, false, true])
        // A week without data isn't a good week.
        #expect(warns([low(0, 120), week(monday.adding(7), protein: nil), low(2, 120)]) == [true, false, false])
        // One that stays comes back every fourth week, however long it lasts.
        #expect(warns((0..<14).map { low($0, 120) }).enumerated().filter(\.element).map(\.offset) == [0, 4, 8, 12])
    }

    @Test func neverMoreThanAFew() {
        let days = (0..<7).map { day(monday.adding($0), protein: 60, [act(.strength, .skipped), act(.run, .skipped), act(.walk, .skipped)]) }
        #expect(WeeklyCheck.review(monday, input(days)).warnings.count == 2)
    }

    // MARK: The running week

    @Test func warningsWaitForTheLastDayAndTodayIsStillOpen() {
        let days = week { $0 >= 3 ? [self.act(.walk)] : [] }
        let friday = WeeklyCheck.review(monday, input(days, today: monday.adding(4)))
        #expect(!friday.isOver && friday.warnings.isEmpty)
        let last = WeeklyCheck.review(monday, input(days, today: sunday))
        #expect(!last.isOver && last.warnings.map(\.text) == ["No dog walks logged so far, 4 planned"])
        // Today's session could still change the verdict: two of four either way.
        let close = week { $0 == 1 || $0 == 2 || $0 == 6 ? [self.act(.walk, $0 == 1 ? .done : $0 == 2 ? .skipped : .planned)] : [] }
        #expect(WeeklyCheck.review(monday, input(close, today: sunday)).warnings.isEmpty)
    }

    @Test func theUnfinishedDayStaysOutOfTheAverages() {
        var days = week(protein: 150)
        days[3].meals.append(Meal(slot: .dinner, items: [MealItem(name: "Soup", quantity: 1, macros: Macros(kcal: 500, protein: 20))]))
        let r = WeeklyCheck.review(monday, input(days, today: monday.adding(3)))
        #expect(r.food?.days == 3)
        #expect(r.summary.dayCount == 4)
    }

    @Test func aRunningWeekIsComparedOverTheSameDays() {
        let before = week(monday.adding(-7)) { _ in [self.act(.run, .done, minutes: 30)] }
        let r = WeeklyCheck.review(monday, input(before + week { [self.act(.run, $0 < 3 ? .done : .planned, minutes: 20)] }, today: monday.adding(2)))
        #expect(r.changes.first { $0.name == "Sessions done" } == WeekChange(name: "Sessions done", before: "3", now: "3"))
        #expect(r.changes.first { $0.name == "Active minutes" } == WeekChange(name: "Active minutes", before: "90", now: "60"))
        #expect(WeeklyCheck.review(monday, input(week())).changes.isEmpty)
    }

    @Test func recordedMinutesAreFoundAgainAndNeverGuessed() {
        var days = week { $0 < 2 ? [self.act(.run, .done)] : [] }
        days[0].activities[0].completion = Completion(source: .health, externalID: "a", recordIDs: ["a"])
        var i = input(days)
        let start = monday.date(minute: 600)
        i.readings.workouts = [RecordedWorkout(id: "a", kind: .run, start: start, end: start.addingTimeInterval(1500))]
        #expect(WeeklyCheck.review(monday, i).activities == [WeekActivity(kind: .run, done: 2, planned: 2, minutes: 25, untimed: 1)])
    }

    // MARK: Trends

    @Test func aNewTrendIsSaidOnceInTheWeekItAppears() {
        // Resting heart rate drops for good, twelve weeks into the log.
        let first = monday.adding(-7 * 30)
        var i = input((0..<210).map { day(first.adding($0)) })
        i.readings.restingHeartRate = (0..<217).map { BodyPoint(day: first.adding($0), value: ($0 < 150 ? 62 : 56) + Double($0 % 3) - 1) }
        let said = (0..<30).filter { n in WeeklyCheck.review(first.adding(7 * n), i).rewards.contains { $0.text == "Your resting heart rate is lower than usual" } }
        #expect(said.count == 1 && (said.first ?? 0) >= 21 && (said.first ?? 99) <= 26)
        let shown = said.first.map { WeeklyCheck.review(first.adding(7 * $0 + 7), i) }
        #expect(shown?.trends.contains { $0.metric.id == "restingHeartRate" } == true)
        #expect(shown?.warnings.isEmpty == true)
    }

    @Test func weightIsJudgedOnlyAgainstAGoal() {
        let first = monday.adding(-7 * 16)
        var i = input((0..<119).map { day(first.adding($0)) })
        i.weight = (0..<140).map { BodyPoint(day: first.adding($0), value: ($0 < 91 ? 70 : 72) + Double($0 % 2) * 0.2) }
        let weeks = (0..<17).map { WeeklyCheck.review(first.adding(7 * $0), i) }
        #expect(weeks.flatMap(\.warnings).filter { $0.text == "Your weight is further from your goal than before" }.count == 1)
        #expect(weeks[14].weight?.readings == 7)
        i.profile.goalWeightKg = nil
        #expect((0..<17).allSatisfy { WeeklyCheck.review(first.adding(7 * $0), i).warnings.isEmpty })
    }

    // MARK: The notification

    @Test func theTextClaimsOnlyWhatIsSettled() {
        let o = ReminderOptions()
        let low = (0..<7).map { day(monday.adding($0), protein: $0 < 6 ? 100 : nil, $0 < 3 ? [act(.strength, .done)] : []) }
        func body(_ days: [DayRecord], _ today: DayKey) -> String? { WeeklyCheck.note(for: sunday, options: o, input(days, today: today)).body }
        #expect(body(low, sunday) == "You did all 3 strength sessions. Protein was under your target on all 6 logged days.")
        // Days are still to come: food can change, a finished plan can't.
        #expect(body(low, monday.adding(4)) == "You did all 3 strength sessions. See how your week went.")
        #expect(body(low.map { var d = $0; d.activities = []; return d }, monday.adding(4)) == SummaryNote.neutral)
        #expect(body([], monday.adding(-2)) == SummaryNote.neutral)
        // Nothing recorded, nothing to say.
        #expect(body(week(protein: nil), sunday) == nil)
        // A trend never reaches the lock screen.
        var i = input(week(), today: sunday)
        i.weight = (0..<120).map { BodyPoint(day: sunday.adding(-$0), value: $0 < 28 ? 68 : 71) }
        #expect(WeeklyCheck.note(for: sunday, options: o, i).body?.lowercased().contains("weight") == false)
    }

    // MARK: Scheduling

    private func plan(_ change: (inout Schedule) -> Void = { _ in }, now: DayKey = monday, minute: Int = 600, activities: Int = 0, note: SummaryNote? = nil) -> ReminderPlan {
        var s = Schedule()
        s.options.measure = false
        change(&s)
        var start = 600
        let days = (0..<7).map { n in
            DayRecord(day: now.adding(n), meals: [], activities: (0..<activities).map { _ in start += 45; return PlannedActivity(kind: .walk, minutes: 10, startMinute: 600 + (start % 600)) })
        }
        var facts = ReminderFacts()
        facts.summary = note
        facts.lastFood = now
        return ReminderPlanner.plan(days: days, schedule: s, now: now, minute: minute, facts: facts) { _ in false }
    }
    private func summaries(_ p: ReminderPlan) -> [Reminder] { p.reminders.filter { $0.kind == .summary } }

    @Test func itComesSundayEveningAwayFromTheOthers() throws {
        let p = plan(note: SummaryNote(day: sunday, body: "Fact."))
        let r = try #require(summaries(p).first)
        #expect(r.day == sunday && r.minute == 1200 && r.body == "Fact." && r.target == "2026-03-02")
        #expect(p.reminders.filter { $0.day == sunday && $0.kind != .summary }.count == 2)
        #expect(ReminderPlace(kind: "summary", target: r.target) == .summary(monday))
        // Close-out at the same time: it steps aside.
        #expect(summaries(plan { $0.closeOut = 1200 }).first?.minute == 1210)
        #expect(summaries(plan { $0.options.summary = false }).isEmpty)
        // An older note is not reused, and an empty week stays silent.
        #expect(summaries(plan(note: SummaryNote(day: sunday.adding(-7), body: "Old."))).first?.body == SummaryNote.neutral)
        #expect(summaries(plan(note: SummaryNote(day: sunday, body: nil))).isEmpty)
    }

    @Test func itIsNeverSentTwice() {
        let late = plan({ $0.closeOut = 1200 }, now: sunday, minute: 1201)
        #expect(summaries(late).map(\.day) == [sunday.adding(7)])
        #expect(late.leavesAlone("\(sunday)-summary"))
        #expect(!plan({ $0.options.summary = false }, now: sunday, minute: 1201).leavesAlone("\(sunday)-summary"))
    }

    @Test func aFullDayPassesItOnWithNeutralWords() throws {
        let note = SummaryNote(day: sunday, body: "Fact.")
        // Four walks, planning and the log fill Sunday. Monday has room for one more.
        let r = try #require(summaries(plan(activities: 4, note: note)).first)
        #expect(r.day == after && r.body == SummaryNote.neutral && r.id == "\(sunday)-summary")
        #expect(plan(now: after, minute: 0).leavesAlone(r.id))
    }

    @Test func anyOtherDayLooksAtTheWeekBefore() {
        var o = ReminderOptions()
        o.summaryWeekday = .tuesday
        #expect(o.nextSummary(from: sunday, minute: 0) == sunday.adding(2))
        #expect(o.summaryWeek(for: sunday.adding(2)) == monday)
        #expect(o.nextSummary(from: sunday.adding(2), minute: o.summaryMinute) == sunday.adding(9))
    }

    @Test func choicesAreSavedAndOldOnesOpen() throws {
        var s = Schedule()
        s.options.summary = false
        s.options.summaryWeekday = .friday
        s.options.summaryMinute = 480
        #expect(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(s)) == s)
        let old = try JSONDecoder().decode(ReminderOptions.self, from: Data(#"{"measure":false,"summaryWeekday":9}"#.utf8))
        #expect(old.summary && old.summaryWeekday == .sunday && old.summaryMinute == 1200 && !old.measure)
    }
}
