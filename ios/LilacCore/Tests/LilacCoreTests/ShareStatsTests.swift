import Foundation
import Testing
@testable import LilacCore

private let thursday = DayKey(year: 2026, month: 12, day: 24)

private func done(_ kind: ActivityKind, _ minutes: Double? = nil, km: Double? = nil, kcal: Double? = nil, id: String? = nil) -> PlannedActivity {
    PlannedActivity(kind: kind, minutes: 30, status: .done,
                    completion: Completion(source: id == nil && minutes == nil ? .manual : .health, externalID: id ?? minutes.map { _ in UUID().uuidString }, minutes: minutes, kcal: kcal, km: km))
}
private func rec(_ day: DayKey, _ activities: [PlannedActivity] = []) -> DayRecord { DayRecord(day: day, meals: [], activities: activities) }
/// Every day saved, with activities on some, counted back from Thursday.
private func history(_ some: [Int: [PlannedActivity]], length: Int = 60) -> [DayRecord] { (0..<length).map { rec(thursday.adding(-$0), some[$0] ?? []) } }
private func recording(_ id: String, _ kind: ActivityKind, _ day: DayKey, minutes: Double, km: Double? = nil, tonal: Bool = false) -> RecordedWorkout {
    let start = day.date(minute: 600)
    return RecordedWorkout(id: id, kind: kind, start: start, end: start.addingTimeInterval(minutes * 60), km: km, fromTonal: tonal)
}
private extension ShareStats {
    subscript(_ id: String) -> ShareStat? { stats.first { $0.id == id } }
}

@Suite struct ShareStatsTests {
    private func card(_ a: PlannedActivity, _ days: [DayRecord], ago: Int = 0, recordings: [RecordedWorkout] = []) -> ShareStats {
        ShareStats.activity(a, on: thursday.adding(-ago), days: days, recordings: recordings, today: thursday)
    }

    @Test func aTickedActivityClaimsNothingItDoesNotKnow() {
        let a = done(.walk)
        let s = card(a, history([0: [a]]))
        #expect(s.stats.isEmpty)
        #expect(s.title == "Dog walk")
    }

    @Test func addsUpTheWeekAndMonth() {
        let a = done(.run, 30, km: 5)
        let s = card(a, history([0: [a], 1: [done(.strength, 40)], 2: [done(.walk, 20)], 7: [done(.run, 25, km: 4.5)], 24: [done(.run, 99, km: 50)]]))
        #expect(s["distance"]?.value == "5")
        #expect(s["minutes"]?.value == "30")
        #expect(s["weekCount"]?.text == "2 workouts this week")
        #expect(s["weekMinutes"]?.value == "90")
        #expect(s["minutesChange"]?.text == "+65 min vs Mon to Thu last week")
        // The run 24 days ago was in November.
        #expect(s["monthCount"]?.value == "2")
        #expect(s["monthDistance"]?.value == "9.5")
    }

    @Test func fewerMinutesThanLastWeekStartsOff() {
        let a = done(.run, 20)
        let s = card(a, history([0: [a], 1: [done(.walk, 10)], 7: [done(.run, 45)]]))
        #expect(s["minutesChange"]?.value == "\u{2212}15")
        #expect(!s.startingChoice.contains("minutesChange"))
    }

    @Test func handTickedSessionsBlockTheComparisonAndMarkTheTotal() {
        let a = done(.run, 30)
        let s = card(a, history([0: [a, done(.walk)], 7: [done(.run, 20)]]))
        #expect(s["weekMinutes"]?.text == "30 min recorded this week")
        #expect(s["minutesChange"] == nil)
    }

    @Test func aRecordingThatIsNotLoadedHidesTotals() {
        let a = done(.run, 30, km: 5), lost = done(.run, id: "old")
        let days = history([0: [a], 1: [done(.run, 28, km: 4)], 2: [lost]])
        #expect(card(a, days)["weekMinutes"] == nil)
        #expect(card(a, days)["monthDistance"] == nil)
        #expect(card(a, days)["monthCount"]?.value == "3")
        let found = card(a, days, recordings: [recording("old", .run, thursday.adding(-2), minutes: 26, km: 3)])
        #expect(found["weekMinutes"]?.value == "84")
        #expect(found["monthDistance"]?.value == "12")
    }

    @Test func tonalMinutesWinOverTheWatchCopy() {
        var a = done(.strength, id: "t")
        a.completion?.recordIDs = ["t", "w"]
        let s = card(a, [rec(thursday, [a])], recordings: [recording("t", .strength, thursday, minutes: 40, tonal: true), recording("w", .strength, thursday, minutes: 47)])
        #expect(s["minutes"]?.value == "40")
    }

    @Test func countsSinceLilacWasFirstUsedSaySo() {
        let a = done(.run, 30, km: 5)
        let s = card(a, history([0: [a], 1: [done(.run, 30, km: 4)]], length: 3))
        #expect(s["weekCount"]?.label.contains("since") == true)
        #expect(s["monthCount"]?.label.contains("since") == true)
        #expect(s["best"] == nil)
        #expect(s["minutesChange"] == nil)
    }

    @Test func bestHasToBeReal() {
        let a = done(.run, 30, km: 6)
        func best(_ some: [Int: [PlannedActivity]], length: Int = 60, _ r: [RecordedWorkout] = []) -> ShareStat? { card(a, history(some, length: length), recordings: r)["best"] }
        let two = [0: [a], 5: [done(.run, 40, km: 5)], 9: [done(.run, 30, km: 5.5)]]
        #expect(best(two)?.text == "Longest run in 30 days")
        #expect(best(two, length: 29) == nil, "too little history")
        #expect(best([0: [a], 5: [done(.run, 30, km: 5)]]) == nil, "only one other")
        #expect(best(two.merging([12: [done(.run, 30, km: 6)]]) { a, _ in a }) == nil, "a tie")
        #expect(best(two.merging([12: [done(.run)]]) { a, _ in a }) == nil, "one is unknown")
        #expect(best(two.merging([40: [done(.run, 30, km: 20)]]) { a, _ in a }) != nil, "older than the window")
        #expect(best(two, [recording("x", .run, thursday.adding(-3), minutes: 60, km: 10)]) == nil, "a recording outside the plan was longer")
    }

    @Test func anOlderCardDoesNotSayThisWeek() {
        let a = done(.run, 30)
        let s = card(a, history([10: [a], 9: [done(.run, 20)], 0: [done(.run, 90)]]), ago: 10)
        #expect(s["weekCount"]?.text == "2 workouts that week")
        #expect(s["weekMinutes"]?.value == "50")
    }

    @Test func exercisesOnlyOnceTheWorkoutIsOnTonal() {
        var a = done(.strength, 40)
        let picks = [ExercisePick(movement: TonalMovement(id: "a", name: "Goblet Squat", muscleGroups: []), sets: 3, amount: 10, block: 0),
                     ExercisePick(movement: TonalMovement(id: "b", name: "Plank", muscleGroups: [], countReps: false), sets: 2, amount: 45, block: 1)]
        a.workout = TonalDraft(title: "x", exercises: picks)
        #expect(card(a, [rec(thursday, [a])]).exercises.isEmpty)
        a.workout?.tonalID = "1"
        let s = card(a, [rec(thursday, [a])])
        #expect(s.exercises.map(\.detail) == ["3 × 10", "2 × 45 s"])
        #expect(s.sets == 5)
    }

    @Test func weekCardLeavesOutWhatDidNotHappen() {
        let s = ShareStats.week(thursday.weekStart, days: history([0: [done(.walk, 20), done(.swim, 30, km: 1)], 1: [done(.strength, 40)]]), recordings: [], today: thursday)
        #expect(s["strength"]?.text == "1 strength session")
        #expect(s["cardio"]?.text == "1 cardio session")
        #expect(s["walks"]?.text == "1 dog walk")
        #expect(s["daysLogged"] == nil)
        #expect(s["food"] == nil)
        #expect(s.week.count == 7)
        #expect(s.week[3].done == [.swim, .walk])
        #expect(s.week[4].done.isEmpty)
    }

    @Test func nothingPrivateStartsOnAndTheRestFits() {
        let a = done(.run, 30, km: 6, kcal: 300)
        let days = history([0: [a], 1: [done(.run, 20, km: 4)], 2: [done(.strength, 40)], 7: [done(.run, 20, km: 5)]])
        let weights = (0..<30).map { BodyPoint(day: thursday.adding(-$0), value: 70 + Double($0) * 0.1) }
        let tape = [BodyMeasurement(day: thursday.adding(-40), stomach: 80), BodyMeasurement(day: thursday, stomach: 78.5)]
        let body = ShareStats.body(weights: weights, bodyFat: weights, measurements: tape, sex: .male, heightCm: 170, asOf: thursday)
        #expect(body.map(\.id) == ["weightChange", "weight", "bodyFat", "tape.Stomach"])
        #expect(body.allSatisfy { $0.isPrivate })
        for card in [card(a, days), ShareStats.week(thursday.weekStart, days: days, recordings: [], today: thursday)] {
            var s = card
            s.stats += body
            let on = s.stats.filter { s.startingChoice.contains($0.id) }
            #expect(!on.contains { $0.isPrivate })
            #expect(on.count { $0.place == .tile } <= ShareStats.tileLimit)
            #expect(Set(s.stats.map(\.id)).count == s.stats.count)
        }
        #expect(card(a, days)["energy"]?.isPrivate == true)
    }

    @Test func foodAverageIsPrivate() {
        var d = rec(thursday)
        d.meals = [Meal(slot: .lunch, items: [MealItem(name: "Rice", quantity: 100, unit: "g", macros: Macros(kcal: 500))])]
        d.eatAll(.lunch)
        let s = ShareStats.week(thursday.weekStart, days: [d], recordings: [], today: thursday)
        #expect(s["daysLogged"]?.text == "1 day of meals logged")
        #expect(s["food"]?.isPrivate == true)
    }

    @Test func bodyChangeNeedsRecentReadingsAWeekApart() {
        func body(_ p: [BodyPoint]) -> [ShareStat] { ShareStats.body(weights: p, bodyFat: [], measurements: [], sex: .male, heightCm: 170, asOf: thursday) }
        #expect(body([]).isEmpty)
        #expect(body([BodyPoint(day: thursday, value: 70)]).map(\.id) == ["weight"])
        #expect(body([BodyPoint(day: thursday.adding(-30), value: 71), BodyPoint(day: thursday.adding(-20), value: 70)]).isEmpty)
        let down = body([BodyPoint(day: thursday.adding(-10), value: 71), BodyPoint(day: thursday, value: 70)])
        #expect(down.first?.value == "\u{2212}1")
        #expect(ShareStats.signed(0.04, 1) == "0")
    }

    @Test func pictureFileKeepsPixelsOnly() {
        func chunk(_ type: String, _ body: [UInt8]) -> Data { Data([0, 0, 0, UInt8(body.count)]) + Data(type.utf8) + Data(body) + Data([9, 9, 9, 9]) }
        let head = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let made = head + chunk("IHDR", [1, 2]) + chunk("eXIf", [3, 4, 5]) + chunk("tEXt", [6]) + chunk("IDAT", [7]) + chunk("IEND", [])
        #expect(SharePicture.withoutMetadata(made) == head + chunk("IHDR", [1, 2]) + chunk("IDAT", [7]) + chunk("IEND", []))
        #expect(SharePicture.withoutMetadata(Data("not a picture".utf8)) == nil)
        #expect(SharePicture.withoutMetadata(made.prefix(made.count - 6)) == nil)
    }
}
