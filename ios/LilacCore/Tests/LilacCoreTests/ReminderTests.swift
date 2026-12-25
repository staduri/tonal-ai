import Foundation
import Testing
@testable import LilacCore

private let monday = DayKey(year: 2026, month: 3, day: 2)
private let sunday = DayKey(year: 2026, month: 3, day: 8)

@Suite struct ReminderTests {
    private func blank(_ from: DayKey = monday, _ n: Int = 7, _ activities: [PlannedActivity] = []) -> [DayRecord] {
        (0..<n).map { DayRecord(day: from.adding($0), meals: [], activities: activities.map { $0.freshCopy() }) }
    }

    /// Only the new reminders, unless a test turns more on.
    private func quietSchedule(_ change: (inout ReminderOptions) -> Void = { _ in }) -> Schedule {
        var s = Schedule(remindMeals: false, remindActivities: false, remindWeekly: false, remindCloseOut: false)
        s.options.measure = false
        s.options.summary = false
        change(&s.options)
        return s
    }

    private func plan(_ days: [DayRecord], _ s: Schedule, now: DayKey = monday, minute: Int = 600, _ facts: ReminderFacts = ReminderFacts()) -> ReminderPlan {
        ReminderPlanner.plan(days: days, schedule: s, now: now, minute: minute, facts: facts) { _ in true }
    }

    // MARK: Saved data

    @Test func oldSchedulesStillOpen() throws {
        let data = try JSONEncoder().encode(Schedule())
        #expect(!String(decoding: data, as: UTF8.self).contains("more"))
        let s = try JSONDecoder().decode(Schedule.self, from: data)
        #expect(s.options == ReminderOptions())
        #expect(s.options.measure && s.options[.weighIn].on)
    }

    @Test func choicesSurviveAndUnknownValuesFallBack() throws {
        var s = Schedule()
        s.options.measureEvery = .month
        s.options[.watch] = QuietRule(on: false, days: 5)
        #expect(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(s)) == s)

        let odd = #"{"measureEvery":99,"measureWeekday":12,"measureMinute":9000,"activityLead":"soon","quiet":{"ring":{"on":true,"days":2}}}"#
        let o = try JSONDecoder().decode(ReminderOptions.self, from: Data(odd.utf8))
        #expect(o.measureEvery == .twoWeeks && o.measureWeekday == .sunday && o.measureMinute == 1439 && o.activityLead == 0)
        #expect(String(decoding: try JSONEncoder().encode(o), as: UTF8.self).contains("ring"))
    }

    // MARK: Activities and logging

    @Test func activitiesRemindWhenTheyStartOrAhead() throws {
        let walk = PlannedActivity(kind: .walk, minutes: 30, startMinute: 1050)
        var s = quietSchedule()
        s.remindActivities = true
        let now = try #require(plan(blank(monday, 1, [walk]), s).reminders.first)
        #expect(now.minute == 1050 && now.title == "Dog walk starts now")
        s.options.activityLead = 15
        let ahead = try #require(plan(blank(monday, 1, [walk]), s).reminders.first)
        #expect(ahead.minute == 1035 && ahead.title == "Dog walk at 5:30 PM")
    }

    @Test func theDailyLogNamesWhatIsOpen() {
        var s = quietSchedule()
        s.remindCloseOut = true
        var days = blank(monday, 1, [PlannedActivity(kind: .run, minutes: 20)])
        #expect(plan(days, s).reminders.map(\.body) == ["Still to log: Run."])
        days[0].activities[0].status = .done
        #expect(plan(days, s).reminders.isEmpty)
        // Nothing planned: only for someone who logged food lately. An extra or a closed day needs nothing.
        var eats = ReminderFacts()
        eats.lastFood = monday.adding(-7)
        #expect(plan(blank(monday, 1), s, eats).reminders.map(\.body) == ["Add anything you ate or did today."])
        eats.lastFood = monday.adding(-8)
        #expect(plan(blank(monday, 1), s, eats).reminders.isEmpty && plan(blank(monday, 1), s).reminders.isEmpty)
        eats.lastFood = monday
        days = blank(monday, 1)
        days[0].extras = [ExtraFood(name: "Chai", macros: .zero)]
        #expect(plan(days, s, eats).reminders.isEmpty)
        days = blank(monday, 1)
        days[0].closed = true
        #expect(plan(days, s, eats).reminders.isEmpty)
    }

    // MARK: Measurements

    @Test func measuringKeepsItsIntervalAndMovesWhenSaved() {
        let s = quietSchedule { $0.measure = true; $0.measureSince = monday }
        #expect(plan(blank(), s).reminders.map(\.day) == [sunday])
        // Ignored: the next one waits the chosen interval instead of asking every week.
        #expect(plan(blank(sunday), s, now: sunday, minute: 600).reminders.map(\.day) == [sunday.adding(14)])
        // Saved the day before: that Sunday is dropped.
        #expect(plan(blank(), s, ReminderFacts(lastMeasured: sunday.adding(-1))).reminders.map(\.day) == [sunday.adding(14)])
        // Two days early the time before doesn't skip this one.
        #expect(plan(blank(), s, ReminderFacts(lastMeasured: sunday.adding(-12))).reminders.map(\.day) == [sunday])
    }

    @Test func untouchedAndMonthlyMeasuringNeverAskTwiceInOneInterval() {
        for every in MeasureEvery.allCases {
            var o = ReminderOptions()
            o.measureEvery = every
            let seen = Set((0..<84).map { o.nextMeasure(last: nil, from: monday.adding($0)) }).sorted()
            #expect(seen.allSatisfy { $0.weekday == .sunday })
            #expect(zip(seen, seen.dropFirst()).allSatisfy { $0.days(until: $1) == every.rawValue })
        }
    }

    @Test func theCardFollowsTheChosenDay() {
        var s = Schedule()
        s.options.measureWeekday = .wednesday
        s.options.measureMinute = 19 * 60
        let wednesday = monday.adding(2)
        func card(_ day: DayKey, _ minute: Int) -> NextUp {
            NextUpEngine.next(NextUpContext(today: DayRecord(day: day, meals: [], activities: []), schedule: s, lastWeighIn: day, nextWeekPlanned: true), minute: minute)
        }
        #expect(card(wednesday, 1140) == .measure)
        #expect(card(wednesday, 600) != .measure)
        #expect(card(sunday, 600) != .measure)
    }

    // MARK: Silent sources

    @Test func eachSourceWaitsForItsOwnThreshold() {
        let facts = ReminderFacts(received: [.weighIn: .on(monday), .watch: .on(monday), .tonal: .on(monday)], fromHume: true)
        let lift = [PlannedActivity(kind: .strength, minutes: 40)]
        let p = plan(blank(monday, 7, lift), quietSchedule(), facts)
        #expect(p.reminders.map(\.target) == ["watch", "weighIn", "tonal"])
        #expect(p.reminders.map { monday.days(until: $0.day) } == [3, 7, 7])
        #expect(p.reminders[1].body.contains("Hume scale for 7 days"))
        #expect(p.reminders.allSatisfy { (7 * 60...20 * 60 + 30).contains($0.minute) })
        // No strength in the week: nothing about Tonal.
        #expect(!plan(blank(), quietSchedule(), facts).reminders.contains { $0.target == "tonal" })
        // Off means off.
        #expect(!plan(blank(), quietSchedule { $0[.watch].on = false }, facts).reminders.contains { $0.target == "watch" })
    }

    @Test func neverAndUnknownAreDifferent() {
        let id = "\(monday.adding(5))-stale-weighIn"
        let never = plan(blank(), quietSchedule(), ReminderFacts(received: [.weighIn: .never]))
        #expect(never.reminders.isEmpty && !never.leavesAlone(id))
        let locked = plan(blank(), quietSchedule(), ReminderFacts(received: [.weighIn: .unknown]))
        #expect(locked.reminders.isEmpty && locked.leavesAlone(id))
        #expect(!locked.leavesAlone("\(monday)-meal-lunch"))
        let off = plan(blank(), quietSchedule { $0[.weighIn].on = false }, ReminderFacts(received: [.weighIn: .unknown]))
        #expect(!off.leavesAlone(id))
    }

    @Test func oneReminderPerSilence() throws {
        var facts = ReminderFacts(received: [.weighIn: .on(monday.adding(-7))])
        let first = plan(blank(), quietSchedule(), minute: 300, facts)
        let early = try #require(first.reminders.first)
        facts.sent = first.sent
        // Once its time has come it is never added again, only left alone if it's still waiting.
        let after = plan(blank(), quietSchedule(), minute: early.minute, facts)
        #expect(after.reminders.isEmpty && after.leavesAlone(early.id))
        #expect(plan(blank(monday.adding(3)), quietSchedule(), now: monday.adding(3), minute: 300, facts).reminders.isEmpty)
        // A new reading makes a new one and lets go of the old.
        let fresh = plan(blank(), quietSchedule(), minute: 300, ReminderFacts(received: [.weighIn: .on(monday)]))
        #expect(fresh.reminders.map(\.day) == [monday.adding(7)] && !fresh.leavesAlone(early.id))
    }

    @Test func nudgesNeverShareAMinute() throws {
        var s = quietSchedule()
        s.remindActivities = true
        let base = s.breakfast - 15
        let days = blank(monday, 7, [PlannedActivity(kind: .run, minutes: 20, startMinute: base), PlannedActivity(kind: .walk, minutes: 20, startMinute: base + 10)])
        let p = plan(days, s, ReminderFacts(received: [.weighIn: .on(monday.adding(-4))]))
        let nudge = try #require(p.reminders.first { $0.kind == .stale })
        #expect(p.reminders.filter { $0.day == nudge.day && $0 != nudge }.allSatisfy { abs($0.minute - nudge.minute) >= 10 })
    }

    // MARK: Limits

    @Test func busyDaysLoseMealsFirstAndFarRemindersFit() {
        let many = (0..<5).map { PlannedActivity(kind: .walk, minutes: 10, startMinute: 660 + $0 * 60) }
        let meals = MealSlot.allCases.map { Meal(slot: $0, items: [MealItem(name: "Rice", quantity: 100, macros: .zero)]) }
        let days = (0..<14).map { DayRecord(day: monday.adding($0), meals: meals, activities: many.map { $0.freshCopy() }) }
        let facts = ReminderFacts(received: [.weighIn: .on(monday), .watch: .on(monday.adding(-1))])
        var s = Schedule()
        s.options[.weighIn].days = 60
        let p = plan(days, s, minute: 0, facts).reminders
        #expect(p.count <= ReminderPlanner.cap)
        #expect(p.contains { $0.target == "weighIn" && $0.day == monday.adding(60) })
        let first = p.filter { $0.day == monday }
        #expect(first.count == 6 && !first.contains { $0.kind == .meal })
        #expect(p.contains { $0.kind == .stale && $0.target == "watch" })
    }

    // MARK: Taps and snoozes

    @Test func everyKindOpensItsPlace() {
        #expect(ReminderPlace(kind: "meal", target: "dinner") == .meal(.dinner))
        #expect(ReminderPlace(kind: "measure", target: nil) == .measure)
        #expect(ReminderPlace(kind: "closeOut", target: nil) == .closeOut)
        #expect(ReminderPlace(kind: "planWeek", target: nil) == .planWeek)
        #expect(ReminderPlace(kind: "stale", target: "weighIn") == .progress)
        #expect(ReminderPlace(kind: "stale", target: "watch") == .sources)
        #expect(ReminderPlace(kind: "stale", target: "tonal") == .week)
        #expect(ReminderPlace(kind: "somethingNew", target: "x") == .today)
    }

    @Test func snoozesLastUntilTheThingIsDone() {
        var days = blank(monday, 1, [PlannedActivity(kind: .run, minutes: 20)])
        #expect(ReminderPlanner.isOpen("\(monday)-close", days: days, lastMeasured: nil))
        days[0].closed = true
        #expect(!ReminderPlanner.isOpen("\(monday)-close", days: days, lastMeasured: nil))
        #expect(ReminderPlanner.isOpen("\(monday)-measure", days: [], lastMeasured: monday.adding(-1)))
        #expect(!ReminderPlanner.isOpen("\(monday)-measure", days: [], lastMeasured: monday))
    }
}
