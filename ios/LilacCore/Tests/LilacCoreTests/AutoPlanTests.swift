import Foundation
import Testing
@testable import LilacCore

@Suite struct AutoPlanTests {
    let day = DayKey(Date(timeIntervalSince1970: 1_800_000_000))
    let item = MealItem(name: "Oats", quantity: 50, unit: "g", macros: Macros(kcal: 190))
    var usual: UsualWeek { UsualWeek(meals: [Meal(slot: .lunch, items: [item])], days: []) }

    @Test func usualEmptyAndOwnPlansCanBeReplaced() {
        var d = usual.makeDay(day)
        #expect(d.canReplace(.lunch, usual: usual))
        d.meals[0].items[0].quantity = 80
        #expect(!d.canReplace(.lunch, usual: usual))
        d.autoMeals = d.meals.map { $0.freshCopy() }
        #expect(d.canReplace(.lunch, usual: usual))
        d.meals[0].items[0].eaten = 10
        #expect(!d.canReplace(.lunch, usual: usual))
    }

    @Test func madeSentAndDoneActivitiesStay() {
        var d = DayRecord(day: day, meals: [], activities: [])
        #expect(d.canReplaceActivities(usual: usual))
        d.activities = [PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40)]
        #expect(!d.canReplaceActivities(usual: usual))
        d.autoActivities = d.activities
        #expect(d.canReplaceActivities(usual: usual))
        for change: (inout TonalDraft) -> Void in [{ $0.tonalID = "a" }, { $0.sending = true }, { $0.custom = true }] {
            var draft = TonalDraft(title: "T", exercises: [])
            change(&draft)
            d.activities[0].workout = draft
            #expect(!d.canReplaceActivities(usual: usual))
        }
        d.activities[0].workout = nil
        d.activities[0].status = .done
        #expect(!d.canReplaceActivities(usual: usual))
    }

    @Test func newFieldsSurviveAndOldDataStillReads() throws {
        var a = PlannedActivity(kind: .strength, minutes: 30)
        a.programID = "p"
        #expect(try JSONDecoder().decode(PlannedActivity.self, from: JSONEncoder().encode(a)).programID == "p")
        var p = Profile()
        let old = try JSONEncoder().encode(p)
        #expect(!String(decoding: old, as: UTF8.self).contains("stepTarget"))
        #expect(try JSONDecoder().decode(Profile.self, from: old) == p)
        (p.activity, p.goal, p.stepTarget) = (.light, .lose, 8000)
        #expect(try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(p)) == p)
    }
}
