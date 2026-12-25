import Foundation
import Testing
@testable import LilacCore

private let today = DayKey(year: 2026, month: 12, day: 24)
private func food(_ name: String, eaten: Double?, unknown: Bool? = nil) -> MealItem {
    MealItem(name: name, quantity: 100, macros: Macros(kcal: 200), eaten: eaten, macrosUnknown: unknown)
}
private func day(_ key: DayKey, _ items: [MealItem] = [], title: String? = nil, activities: [PlannedActivity] = [], extras: [ExtraFood] = []) -> DayRecord {
    DayRecord(day: key, meals: [Meal(slot: .dinner, title: title, items: items)], activities: activities, extras: extras)
}

@Suite struct DayHistoryTests {
    @Test func monthsLayOutFromMonday() {
        let december = DayHistory.Month(today)
        #expect(december.days.count == 31)
        #expect(december.blanks == 1) // 1 December 2026 is a Tuesday.
        #expect(december.adding(1) == DayHistory.Month(year: 2027, month: 1))
        #expect(december.adding(-12) == DayHistory.Month(year: 2025, month: 12))
        #expect(DayHistory.Month(year: 2028, month: 2).days.count == 29)
        #expect(december.adding(-11) < december)
    }

    @Test func marksOnlyWhatHappened() {
        #expect(DayHistory.marks(nil) == .init())
        #expect(DayHistory.marks(day(today, [food("Rice", eaten: nil)], activities: [PlannedActivity(kind: .run, minutes: 30)])) == .init())
        #expect(DayHistory.marks(day(today, [food("Rice", eaten: 0)])) == .init())
        #expect(DayHistory.marks(day(today, [food("Rice", eaten: 50)])) == .init(activity: false, food: true))
        #expect(DayHistory.marks(day(today, activities: [PlannedActivity(kind: .run, minutes: 30, status: .done)])) == .init(activity: true, food: false))
        #expect(DayHistory.marks(day(today, extras: [ExtraFood(name: "Chai", macros: .zero)])).food)
    }

    @Test func checkInShowsOnlyAnswers() {
        #expect(DayHistory.facts(nil).isEmpty)
        #expect(DayHistory.facts(CheckIn()).isEmpty)
        #expect(DayHistory.facts(CheckIn(waterLiters: 2, feeling: "Good")).map(\.name) == ["Feeling", "Water"])
    }

    @Test func findsWhenAFoodWasLastEaten() {
        let index = DayHistory.Index(days: [
            day(today, [food("Salmon", eaten: nil)]),
            day(today.adding(-3), [food("Grilled Salmón", eaten: 150)]),
            day(today.adding(-40), [food("Salmon", eaten: 100), food("Rice", eaten: 100)]),
            day(today.adding(2), [food("Salmon", eaten: 100)]),
        ], today: today)
        let found = index.search(" salmon ", filter: .food)
        #expect(found.latest == today.adding(-3))
        #expect(found.count == 2)
        #expect(found.months.map(\.month) == [.init(year: 2026, month: 12), .init(year: 2026, month: 11)])
        #expect(found.months.last?.days.first?.line == "Salmon 100 g")
        #expect(index.search("salmon grilled", filter: .everything).count == 1)
        #expect(index.search("tofu", filter: .food).count == 0)
        #expect(DayHistory.ago(today.adding(-3), today: today) == "3 days ago")
        #expect(DayHistory.ago(today.adding(-1), today: today) == "yesterday")
    }

    @Test func filtersByActivityMealTitleAndMeasurement() {
        let press = ExercisePick(movement: TonalMovement(id: "a", name: "Bench Press", muscleGroups: ["Chest"]), sets: 3, amount: 10, block: 0)
        let lift = PlannedActivity(kind: .strength, focus: .chestTriceps, minutes: 40, status: .done, workout: TonalDraft(title: "Chest", exercises: [press]))
        let index = DayHistory.Index(
            days: [day(today, [food("Rice", eaten: 100)], title: "Burrito bowl", activities: [lift, PlannedActivity(kind: .run, minutes: 30, status: .skipped)])],
            measurements: [BodyMeasurement(day: today.adding(-1), neck: 40, weightKg: 80)],
            weight: [BodyPoint(day: today.adding(-2), value: 80.26)], today: today)
        #expect(index.search("", filter: .activity(.strength)).count == 1)
        #expect(index.search("", filter: .activity(.run)).count == 0)
        #expect(index.search("bench", filter: .everything).months.first?.days.first?.line == "Bench Press in Chest + Triceps")
        #expect(index.search("burrito", filter: .food).count == 1)
        #expect(index.search("", filter: .measurement("Neck")).count == 1)
        #expect(index.search("", filter: .measurement("Weight")).count == 2)
        let all = index.search("", filter: .everything)
        #expect(all.months.flatMap(\.days).map(\.line) == ["Chest + Triceps, 200 kcal eaten", "Weight 80 kg, body measurements", "Scale weight 80.3 kg"])
    }

    @Test func totalWithUnknownFoodSaysAtLeast() {
        let index = DayHistory.Index(days: [day(today, [food("Rice", eaten: 100), food("Mystery", eaten: 100, unknown: true)])], today: today)
        #expect(index.search("", filter: .everything).months[0].days[0].line.hasPrefix("at least"))
    }

    @Test func readsNumbersAgainWithoutChangingWhatHappened() {
        let start = today.date(minute: 600)
        let run = RecordedWorkout(id: "r", kind: .run, start: start, end: start.addingTimeInterval(1800), kcal: 300, km: 5)
        let other = RecordedWorkout(id: "b", kind: .bike, start: start.addingTimeInterval(7200), end: start.addingTimeInterval(9000))
        let record = day(today, activities: [
            PlannedActivity(kind: .run, minutes: 30, status: .done, completion: Completion(source: .health, externalID: "r")),
            PlannedActivity(kind: .bike, minutes: 30),
        ])
        #expect(DayHistory.lacksNumbers(record.activities[0]))
        let shown = DayHistory.withNumbers(record, from: [run, other])
        #expect(shown.activities[0].completion?.km == 5)
        #expect(shown.activities[1] == record.activities[1])
        #expect(shown.activities.count == 2)
        #expect(DayHistory.withNumbers(record, from: []) == record)
    }

    @Test func yearsOfDaysStayFast() {
        let days = (0..<3650).map { n in day(today.adding(-n), (0..<20).map { food("Food \($0 + n % 30)", eaten: 100) }) }
        let clock = ContinuousClock()
        var index = DayHistory.Index(today: today)
        let build = clock.measure { index = DayHistory.Index(days: days, today: today) }
        let search = clock.measure { #expect(index.search("food 12", filter: .food).count > 0) }
        print("10 years: index \(build), search \(search)")
        #expect(build < .seconds(5))
        #expect(search < .seconds(1))
    }
}
