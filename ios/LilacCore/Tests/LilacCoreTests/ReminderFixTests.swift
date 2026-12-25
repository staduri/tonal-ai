import Foundation
import Testing
@testable import LilacCore

private let monday = DayKey(year: 2026, month: 3, day: 2)
private let thursday = monday.adding(3)
private let sunday = monday.adding(6)
private let noon = 720

@Suite struct ReminderFixTests {
    private let rice = Meal(slot: .dinner, items: [MealItem(name: "Rice", quantity: 100, macros: .zero)])

    private func days(_ from: DayKey, _ n: Int = 7, meals: [Meal] = [], _ activities: [PlannedActivity] = []) -> [DayRecord] {
        (0..<n).map { DayRecord(day: from.adding($0), meals: meals, activities: activities.map { $0.freshCopy() }) }
    }

    private func bare(_ change: (inout Schedule) -> Void = { _ in }) -> Schedule {
        var s = Schedule(remindMeals: false, remindActivities: false, remindWeekly: false, remindCloseOut: false)
        s.options.measure = false
        s.options.summary = false
        change(&s)
        return s
    }

    private func plan(_ days: [DayRecord], _ s: Schedule, _ now: DayKey, _ minute: Int, _ facts: ReminderFacts) -> ReminderPlan {
        ReminderPlanner.plan(days: days, schedule: s, now: now, minute: minute, facts: facts) { _ in true }
    }

    private func watch(_ last: DayKey, _ sent: SentReminders = SentReminders()) -> ReminderFacts {
        var f = ReminderFacts(received: [.watch: .on(last)])
        f.sent = sent
        return f
    }

    // MARK: Gone quiet

    @Test func aStandInDateNeverLosesTheAlert() throws {
        let s = bare()
        let first = plan(days(monday), s, monday, noon, watch(monday))
        #expect(first.reminders.map(\.day) == [thursday] && first.reminders.first?.minute == 630)
        // Locked phone at 07:00 on the due day: today stands in and the alert moves to Sunday.
        let locked = plan(days(thursday), s, thursday, 420, watch(thursday, first.sent))
        #expect(locked.reminders.map(\.day) == [sunday])
        // Opened at noon: the real date is back, its time has passed, and nothing was shown.
        let opened = plan(days(thursday), s, thursday, noon, watch(monday, locked.sent))
        let r = try #require(opened.reminders.first)
        #expect(opened.reminders.count == 1 && r.day == thursday && r.minute == 730 && r.body.contains("3 days"))
        // Planning again while it waits doesn't push it back, and once it came it doesn't return.
        #expect(plan(days(thursday), s, thursday, 725, watch(monday, opened.sent)).reminders.map(\.minute) == [730])
        let shown = plan(days(thursday), s, thursday, 731, watch(monday, opened.sent))
        #expect(shown.reminders.isEmpty && shown.leavesAlone(r.id))
        #expect(plan(days(sunday), s, sunday, noon, watch(monday, shown.sent)).reminders.isEmpty)
    }

    @Test func anAlertShownForTheStandInCounts() {
        let s = bare()
        let locked = plan(days(thursday), s, thursday, 420, watch(thursday))
        // Never opened until after Sunday's alert: that one already said it.
        #expect(plan(days(sunday), s, sunday, noon, watch(monday, locked.sent)).reminders.isEmpty)
    }

    @Test func overdueSourcesGetOneAndOnlyIfTheyEverSent() {
        let late = plan(days(monday), bare(), monday, 1300, watch(monday.adding(-40)))
        #expect(late.reminders.map(\.day) == [monday.adding(1)] && late.reminders.first?.minute == 630)
        #expect(plan(days(monday), bare(), monday, noon, ReminderFacts(received: [.watch: .never])).reminders.isEmpty)
        // A shorter limit that has already passed.
        var s = bare { $0.options[.watch].days = 14 }
        let long = plan(days(monday), s, monday, noon, watch(monday.adding(-5)))
        s.options[.watch].days = 3
        let short = plan(days(monday), s, monday, noon, watch(monday.adding(-5), long.sent))
        #expect(short.reminders.map(\.day) == [monday])
        // New data starts over.
        let after = plan(days(thursday), s, thursday, noon, watch(thursday, short.sent))
        #expect(after.reminders.map(\.day) == [sunday])
    }

    @Test func switchedOffOrNotAllowedIsNotSent() {
        let s = bare()
        let first = plan(days(monday), s, monday, noon, watch(monday))
        let off = plan(days(monday), bare { $0.options[.watch].on = false }, monday, 800, watch(monday, first.sent))
        #expect(off.sent.entries.isEmpty)
        #expect(first.sent.withoutWaiting(now: monday, minute: 800).entries.isEmpty)
        #expect(!first.sent.withoutWaiting(now: thursday, minute: 700).entries.isEmpty)
    }

    @Test func whatWasSentSurvivesARestart() throws {
        let sent = plan(days(monday), bare(), monday, noon, watch(monday)).sent
        #expect(try JSONDecoder().decode(SentReminders.self, from: JSONEncoder().encode(sent)) == sent && !sent.entries.isEmpty)
    }

    // MARK: Tonal's sign-in

    @Test func anExpiredSignInIsSaidOnce() throws {
        var f = ReminderFacts(received: [.tonal: .never])
        f.tonalSignedOut = monday
        let p = plan(days(monday), bare(), monday, noon, f)
        let r = try #require(p.reminders.first)
        #expect(p.reminders.count == 1 && r.kind == .signIn && r.day == monday && r.minute == 730)
        #expect(ReminderPlace(kind: r.kind.rawValue, target: r.target) == .tonalSignIn)
        f.sent = p.sent
        #expect(plan(days(thursday), bare(), thursday, noon, f).reminders.isEmpty)
        // Signed in again, then out: that's a new one.
        f.tonalSignedOut = nil
        f.sent = plan(days(thursday), bare(), thursday, noon, f).sent
        f.tonalSignedOut = thursday
        #expect(plan(days(thursday), bare(), thursday, noon, f).reminders.count == 1)
    }

    // MARK: An ignored stretch

    private var daily: Schedule { bare { $0.remindMeals = true; $0.remindActivities = true; $0.remindCloseOut = true } }
    private let run = PlannedActivity(kind: .run, minutes: 20, startMinute: 600)

    @Test func threeIgnoredDaysPauseMealsAndTheLog() throws {
        var f = ReminderFacts()
        f.lastLogged = monday
        let quiet = monday.adding(4)
        // Decided ahead, so it holds even if nothing wakes Lilac.
        let ahead = plan(days(monday, meals: [rice], [run]), daily, monday, noon, f)
        #expect(ahead.reminders.filter { [.meal, .closeOut].contains($0.kind) }.map(\.day).max() == thursday)
        let note = try #require(ahead.reminders.first { $0.kind == .pickUp })
        #expect(note.day == quiet && note.body == "Meal and evening reminders are paused until you log something.")
        #expect(ahead.reminders.contains { $0.kind == .activity && $0.day == sunday } && ahead.warnsWhenOut)
        // Woken by Apple Health every day after: still paused, still one note, activities stay.
        f.sent = ahead.sent
        for n in 4..<9 {
            let now = monday.adding(n)
            f.past = days(monday, n, meals: [rice], [run])
            let p = plan(days(now, meals: [rice], [run]), daily, now, noon, f)
            f.sent = p.sent
            #expect(Set(p.reminders.map(\.kind)) == [.activity])
        }
        // With no activities there is nothing left to run out.
        #expect(!plan(days(sunday, meals: [rice]), daily, sunday, noon, f).warnsWhenOut)
        // The first tick brings them back.
        f.lastLogged = monday.adding(8)
        #expect(plan(days(monday.adding(8), meals: [rice]), daily, monday.adding(8), noon, f).reminders.contains { $0.kind == .meal && $0.day == monday.adding(8) })
    }

    @Test func daysThatAskedNothingAreNotIgnored() {
        var f = ReminderFacts()
        f.lastLogged = monday
        // The Watch ticked every run off.
        f.past = days(monday, 7, meals: [], [run]).map { d in
            var d = d
            d.activities[0].status = .done
            d.activities[0].completion = Completion(source: .health, externalID: "w")
            return d
        }
        #expect(plan(days(sunday.adding(1), meals: [], [run]), daily, sunday.adding(1), noon, f).reminders.contains { $0.kind == .closeOut })
        #expect(f.past.allSatisfy { $0.handLog.isEmpty })
    }

    @Test func onlyWhatAPersonEnteredCounts() {
        let base = days(monday, 1, meals: [rice], [run])[0]
        #expect(base.handLog.isEmpty && !base.hasFoodLog)
        var d = base
        d.setStatus(.done, activity: d.activities[0].id)
        #expect(!d.handLog.isEmpty)
        d = base
        d.eatAll(.dinner)
        #expect(!d.handLog.isEmpty && d.hasFoodLog)
        d = base
        d.update(.dinner) { $0.skipped = true }
        #expect(!d.handLog.isEmpty && !d.hasFoodLog)
        // Unticking a synced session is a person's doing.
        d = base
        d.activities[0].status = .done
        d.activities[0].completion = Completion(source: .tonal, externalID: "t")
        #expect(d.handLog.isEmpty)
        d.setStatus(.planned, activity: d.activities[0].id)
        #expect(!d.handLog.isEmpty)
    }

    // MARK: Limits

    @Test func limitsHoldWithEverythingOn() {
        let meals = MealSlot.allCases.map { Meal(slot: $0, items: rice.items) }
        for count in 0...6 {
            let acts = (0..<count).map { PlannedActivity(kind: .strength, minutes: 10, startMinute: 640 + $0 * 45) }
            for start in 0..<7 {
                let now = monday.adding(start)
                for logged in [nil, now, now.adding(-9)] as [DayKey?] {
                    var f = ReminderFacts(received: [.weighIn: .on(now.adding(-20)), .watch: .on(now), .tonal: .on(now.adding(-5))])
                    f.tonalSignedOut = now
                    f.summary = SummaryNote(day: sunday, body: "Fact.")
                    f.lastLogged = logged
                    f.past = days(now.adding(-8), 8, meals: meals)
                    let p = ReminderPlanner.plan(days: days(now, 14, meals: meals, acts), schedule: Schedule(), now: now, minute: 0, facts: f) { _ in false }
                    #expect(p.reminders.count <= ReminderPlanner.cap)
                    #expect(p.reminders.contains { $0.kind == .summary })
                    #expect(Set(p.reminders.map(\.id)).count == p.reminders.count)
                    // Six scheduled activities already fill a day; below that nothing of Lilac's own may go over.
                    if count < 6 { #expect(Dictionary(grouping: p.reminders, by: \.day).values.allSatisfy { $0.count <= ReminderPlanner.perDay }) }
                    // Snoozes and kept notes take places; the rare ones stay and the total never passes 64.
                    let fitted = p.fitting(beside: 20)
                    #expect(fitted.count + 20 <= 64)
                    #expect(fitted.filter(ReminderPlanner.isRare) == p.reminders.filter(ReminderPlanner.isRare))
                }
            }
        }
    }
}
