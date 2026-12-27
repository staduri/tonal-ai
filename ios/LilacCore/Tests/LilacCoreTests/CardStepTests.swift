import Foundation
import Testing
@testable import LilacCore

/// Made-up data.
@Suite struct CardStepTests {
    private let monday = DayKey(year: 2026, month: 3, day: 2)
    private let run = PlannedActivity(kind: .run, minutes: 30)

    private var day: DayRecord {
        let items = [MealItem(name: "Oats", quantity: 50, macros: Macros(kcal: 190, protein: 7), eaten: 30),
                     MealItem(name: "Milk", quantity: 200, macros: Macros(kcal: 90, protein: 6))]
        return DayRecord(day: monday, meals: [Meal(slot: .breakfast, items: items)], activities: [run])
    }

    @Test func undoingAMealKeepsWhatWasTickedBefore() throws {
        let old = day
        var record = old
        record.eatAll(.breakfast)
        let step = try #require(CardStep(meal: .breakfast, from: old, to: record))
        #expect(step.text == "Breakfast logged")
        // Something else on the day changed meanwhile, and stays.
        record.extras = [ExtraFood(name: "Tea", macros: Macros(kcal: 20))]
        step.undo(in: &record)
        #expect(record.meals == old.meals)
        #expect(record.extras.count == 1)
    }

    @Test func undoingASkip() throws {
        let old = day
        var record = old
        record.update(.breakfast) { $0.skipped = true }
        let step = try #require(CardStep(meal: .breakfast, from: old, to: record))
        #expect(step.text == "Breakfast skipped")
        step.undo(in: &record)
        #expect(record == old)
    }

    @Test func undoingAnActivityRejectsNoRecording() throws {
        let old = day
        var record = old
        record.setStatus(.done, activity: run.id)
        let step = try #require(CardStep(activity: run.id, from: old, to: record))
        step.undo(in: &record)
        #expect(record == old)
        #expect(record.rejectedWorkouts == nil)
    }

    @Test func aRecordingThatArrivedMeanwhileIsKept() throws {
        let old = day
        var record = old
        record.setStatus(.done, activity: run.id)
        let step = try #require(CardStep(activity: run.id, from: old, to: record))
        record.activities[0].completion = Completion(source: .health, externalID: "watch", minutes: 31)
        let synced = record
        #expect(!step.canUndo(in: record))
        step.undo(in: &record)
        #expect(record == synced)
    }

    @Test func aTapThatChangedNothingOrAnotherDayHasNoUndo() throws {
        let old = day
        #expect(CardStep(meal: .breakfast, from: old, to: old) == nil)
        #expect(CardStep(activity: UUID(), from: old, to: old) == nil)
        var record = old
        record.eatAll(.breakfast)
        let step = try #require(CardStep(meal: .breakfast, from: old, to: record))
        record.day = monday.adding(1)
        #expect(!step.canUndo(in: record))
    }
}
