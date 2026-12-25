import Foundation
import Testing
@testable import LilacCore

private let wednesday = DayKey(year: 2026, month: 12, day: 23)
private let noon = wednesday.date(minute: 720)

private func day(_ a: [PlannedActivity]) -> DayRecord { DayRecord(day: wednesday, meals: [], activities: a) }
private func recording(_ id: String, _ kind: ActivityKind, from: Double = 0, to: Double, kcal: Double? = nil, tonal: Bool = false) -> RecordedWorkout {
    RecordedWorkout(id: id, kind: kind, start: noon + from * 60, end: noon + to * 60, kcal: kcal, fromTonal: tonal)
}

@Suite struct OneSessionCountsOnceTests {
    let lift = PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40)
    let watch = recording("w", .hiit, to: 43, kcal: 300)
    let tonal = recording("t", .strength, from: 1, to: 41, tonal: true)

    @Test func watchCallsItSomethingElse() {
        let out = WorkoutMatcher.apply([watch, tonal], to: day([lift]))
        #expect(out.activities.map(\.kind) == [.strength])
        #expect(out.activities[0].completion?.externalID == "t" && out.activities[0].completion?.minutes == 40 && out.activities[0].completion?.kcal == 300)
        #expect(WorkoutMatcher.apply([watch, tonal], to: out) == out)
        // Tonal can't be reached later: the Watch's copy is still known.
        #expect(WorkoutMatcher.apply([watch], to: out.withoutHealthData()).activities.count == 1)
    }

    @Test func watchArrivesBeforeTonal() {
        let early = WorkoutMatcher.apply([watch], to: day([lift]))
        #expect(early.activities.map(\.status) == [.planned, .done])
        let out = WorkoutMatcher.apply([watch, tonal], to: early.withoutHealthData())
        #expect(out.activities.map(\.kind) == [.strength] && out.activities[0].id == lift.id && out.activities[0].status == .done)
    }

    @Test func aDayAlreadyCountedTwiceIsPutRight() {
        var twice = day([lift, PlannedActivity(kind: .hiit, minutes: 43, status: .done, completion: Completion(source: .health, externalID: "w"))])
        twice.activities[0].status = .done
        twice.activities[0].completion = Completion(source: .tonal, externalID: "t")
        #expect(WorkoutMatcher.apply([watch, tonal], to: twice).activities.map(\.kind) == [.strength])
    }

    @Test func removingTheExtraByHandKeepsTheTonalSession() {
        var early = WorkoutMatcher.apply([watch], to: day([lift]))
        if let extra = early.activities.last?.id { early.remove(activity: extra) }
        let out = WorkoutMatcher.apply([watch, tonal], to: early)
        #expect(out.activities.map(\.status) == [.done])
        var gone = out
        gone.setStatus(.planned, activity: lift.id)
        #expect(WorkoutMatcher.apply([watch, tonal], to: gone) == gone)
        #expect(WorkoutMatcher.apply([watch], to: gone) == gone)
    }

    @Test func aPlannedSessionIsNeverTakenAway() {
        var hiit = PlannedActivity(kind: .hiit, minutes: 30, status: .done, completion: Completion(source: .health, externalID: "w"))
        hiit.startMinute = 720
        #expect(WorkoutMatcher.apply([watch, tonal], to: day([hiit])).activities.map(\.id) == [hiit.id])
    }

    @Test func separateSessionsStaySeparate() {
        let second = recording("t2", .strength, from: 50, to: 90, tonal: true)
        let out = WorkoutMatcher.apply([recording("w", .hiit, to: 90), tonal, second, recording("r", .run, from: 100, to: 130)], to: day([]))
        #expect(out.activities.map(\.kind) == [.strength, .strength, .run])
        // Without Tonal, overlapping recordings of two kinds are still two things.
        #expect(WorkoutMatcher.apply([watch, recording("y", .yoga, to: 40)], to: day([])).activities.count == 2)
    }

    @Test func aPieceBeforeTonalBelongsToTheSameSession() {
        let pieces = [recording("a", .strength, to: 30), recording("b", .strength, from: 10, to: 60), recording("t", .strength, from: 25, to: 60, tonal: true)]
        let out = WorkoutMatcher.apply(pieces, to: day([lift]))
        #expect(out.activities.count == 1 && out.activities[0].completion?.allIDs == ["a", "b", "t"])
    }

    @Test func trendMinutesCountOnceToo() {
        var readings = TrendReadings()
        readings.workouts = [watch, tonal]
        let found = TrendInput(today: wednesday, readings: readings).findings()
        #expect(found.first { $0.metric == .workout(.strength) }?.points.map(\.value) == [280])
        #expect(found.first { $0.metric == .workout(.hiit) }?.points.isEmpty ?? true)
    }
}

@Suite struct HikedDogWalkTests {
    let hike = recording("h", .hike, to: 40)

    @Test func aTickedDogWalkTakesItsHikeRecording() {
        let walk = PlannedActivity(kind: .walk, minutes: 30, status: .done, completion: Completion(source: .manual))
        let out = WorkoutMatcher.apply([hike], to: day([walk]))
        #expect(out.activities.map(\.kind) == [.walk] && out.activities[0].completion?.externalID == "h")
        #expect(WorkoutMatcher.apply([hike], to: out) == out)
    }

    @Test func aWalkWithItsOwnRecordingOrSkippedKeepsTheHikeApart() {
        let recorded = PlannedActivity(kind: .walk, minutes: 30, status: .done, completion: Completion(source: .health, externalID: "x"))
        let skipped = PlannedActivity(kind: .walk, minutes: 30, status: .skipped)
        #expect(WorkoutMatcher.apply([hike], to: day([recorded, skipped])).activities.map(\.kind) == [.walk, .walk, .hike])
    }
}

@Suite struct SendTitleTests {
    @Test func aNewWorkoutWaitsUntilTonalsTitlesAreKnown() {
        var draft = TonalDraft(title: "Legs", exercises: [])
        #expect(draft.sendTitle("Legs, Dec 23", taken: nil) == nil)
        #expect(draft.sendTitle("Legs, Dec 23", taken: ["Legs, Dec 23"]) == "Legs, Dec 23 (2)")
        // Unsettled: only its own title can find it again.
        (draft.title, draft.sending) = ("Legs, Dec 23", true)
        #expect(draft.sendTitle("Arms, Dec 23", taken: nil) == "Legs, Dec 23")
    }
}

@Suite struct LateEditTests {
    @Test func anEditKeepsWhatHappenedMeanwhile() {
        let pick = ExercisePick(movement: TonalMovement(id: "m", name: "Row", muscleGroups: ["Back"]), sets: 3, amount: 10, block: 0)
        var shown = TonalDraft(title: "Back", exercises: [pick], estimatedMinutes: 35)
        // Ticked from the notification while the sheet was open.
        var stored = PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40, startMinute: 600, status: .done, completion: Completion(source: .manual))
        let edit = WorkoutEdit(name: "Mine", target: WorkoutTarget(.backBiceps), minutes: 30, exercises: [pick])
        let applied = stored.apply(edit, drafted: shown)
        #expect(applied && stored.status == .done && stored.completion?.source == .manual && stored.startMinute == 600)
        #expect(stored.title == "Mine" && stored.minutes == 30 && stored.workout?.custom == true && stored.workout?.estimatedMinutes == 35)
        // A send that went unanswered is never overwritten.
        shown.sending = true
        stored.workout = shown
        let refused = stored.apply(edit, drafted: nil)
        #expect(!refused && stored.workout == shown)
    }
}

@Suite struct ShareableWeekTests {
    @Test func aWeekNeedsSomethingDone() {
        #expect(!ShareStats.hasWeek([day([PlannedActivity(kind: .yoga, minutes: 30)])], today: wednesday))
        #expect(ShareStats.hasWeek([day([PlannedActivity(kind: .yoga, minutes: 30, status: .done)])], today: wednesday))
        var fed = DayRecord(day: wednesday, meals: [Meal(slot: .lunch, items: [MealItem(name: "Rice", quantity: 100, unit: "g", macros: Macros(kcal: 100))])], activities: [])
        #expect(!ShareStats.hasWeek([fed], today: wednesday))
        fed.eatAll(.lunch)
        #expect(ShareStats.hasWeek([fed], today: wednesday))
    }
}

@Suite struct OlderTonalSessionTests {
    let lift = PlannedActivity(kind: .strength, focus: .fullBody, minutes: 45, status: .done,
                               completion: Completion(source: .tonal, externalID: "t", recordIDs: ["t", "w"]))

    @Test func theSummaryUsesTonalsLengthLikeEverythingElse() {
        var readings = TrendReadings()
        readings.workouts = [recording("w", .strength, to: 47), recording("t", .strength, to: 40, tonal: true)]
        let review = WeeklyCheck.review(wednesday.weekStart, TrendInput(today: wednesday, days: [wednesday: day([lift])], readings: readings))
        #expect(review.activities.first?.minutes == 40)
    }

    @Test func historyFindsTheLengthWithoutAppleHealth() {
        let shown = DayHistory.withNumbers(day([lift]), from: [recording("t", .strength, to: 40, tonal: true)])
        #expect(shown.activities[0].completion?.minutes == 40)
    }
}
