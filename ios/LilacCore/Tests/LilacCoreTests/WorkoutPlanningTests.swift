import Foundation
import Testing
@testable import LilacCore

private let wednesday = DayKey(year: 2026, month: 12, day: 30)
private func move(_ name: String, _ muscles: [String] = ["Chest"], onMachine: Bool = true, countReps: Bool = true, active: Bool = true) -> TonalMovement {
    TonalMovement(id: name, name: name, muscleGroups: muscles, onMachine: onMachine, countReps: countReps, active: active)
}
private func picks(_ blocks: [Int]) -> [ExercisePick] {
    blocks.enumerated().map { ExercisePick(movement: move("m\($0.offset)"), sets: 3, amount: 10, block: $0.element) }
}
private func layout(_ p: [ExercisePick]) -> [String] { p.map { "\($0.name):\($0.block)" } }

@Suite struct WorkoutTargetTests {
    @Test func anyMixGetsASensibleTitle() {
        #expect(WorkoutTarget(muscles: ["Calves", "Chest"]).title == "Chest + Calves")
        #expect(WorkoutTarget(muscles: ["Chest", "Back", "Shoulders", "Biceps"]).title == "Upper body")
        #expect(WorkoutTarget(muscles: ["Quads", "Glutes", "Calves", "Abs"]).title == "Lower + Core")
        #expect(WorkoutTarget(muscles: ["Abs", "Obliques", "Chest", "Quads"]).title == "Chest, Abs + 2 more")
        #expect(WorkoutTarget(muscles: Muscle.all).title == "Full body")
    }

    @Test func presetsAndCustomMixesMeet() {
        #expect(WorkoutTarget(muscles: ["Biceps", "Back"]).focus == .backBiceps)
        #expect(WorkoutTarget(muscles: []).focus == .fullBody)
        var t = WorkoutTarget(.backBiceps)
        t.toggle("Biceps")
        #expect(t.focus == nil && t.muscles == ["Back"])
        t.toggle("Back")
        #expect(t.muscles == ["Back"])
        var a = PlannedActivity(kind: .strength, minutes: 40)
        #expect(a.title == "Strength" && a.target.focus == .fullBody)
        a.target = t
        #expect(a.title == "Back" && a.focus == nil && a.muscles == ["Back"] && a.style == nil)
        a.target = WorkoutTarget(.lowerCore, style: .circuit)
        #expect(a.muscles == nil && a.focus == .lowerCore && a.target.style == .circuit)
    }

    @Test func stylesShapeTheDraft() throws {
        let pool = (0..<20).map { move("c\($0)", ["Chest"]) }
        let strength = try #require(TonalWorkoutBuilder.build(WorkoutTarget(muscles: ["Chest"], style: .strength), minutes: 40, movements: pool, seed: 1))
        #expect(strength.exercises.count == 5 && strength.exercises.allSatisfy { $0.sets == 4 && $0.amount == 6 })
        #expect(strength.exercises.groupNames.isEmpty)
        let circuit = try #require(TonalWorkoutBuilder.build(WorkoutTarget(muscles: ["Chest"], style: .circuit), minutes: 32, movements: pool, seed: 1))
        #expect(circuit.exercises.map(\.block) == [0, 0, 0, 0, 1, 1, 1, 1])
    }
}

@Suite struct WorkoutEditingTests {
    @Test func movingJoinsAndLeavesGroups() {
        var list = picks([0, 0, 1, 2])
        list.move(list[3].id, to: 1)
        #expect(layout(list) == ["m0:0", "m3:0", "m1:0", "m2:1"])
        list.move(list[0].id, to: 3)
        #expect(layout(list) == ["m3:0", "m1:0", "m2:1", "m0:2"])
        // Swapping places inside a pair keeps the pair.
        list.move(list[0].id, to: 1)
        #expect(layout(list) == ["m1:0", "m3:0", "m2:1", "m0:2"])
    }

    @Test func groupingAndUngrouping() {
        var list = picks([0, 1, 2])
        list.joinAbove(list[0].id)
        #expect(list.map(\.block) == [0, 1, 2])
        list.joinAbove(list[1].id)
        #expect(list.groupNames.values.sorted() == ["Superset A", "Superset A"])
        list.joinAbove(list[2].id)
        #expect(Set(list.groupNames.values) == ["Circuit A"] && list.startsGroup(list[0].id) && !list.startsGroup(list[1].id))
        list.leaveGroup(list[1].id)
        #expect(layout(list) == ["m0:0", "m2:0", "m1:1"])
        list.leaveGroup(list[0].id)
        #expect(layout(list) == ["m0:0", "m2:1", "m1:2"])
    }

    @Test func scatteredBlocksComeTogetherWithoutChangingTheSets() {
        let list = picks([7, 3, 7, 100])
        #expect(layout(list.regrouped()) == ["m0:0", "m2:0", "m1:1", "m3:2"])
        #expect(TonalWorkoutBuilder.sets(for: list) == TonalWorkoutBuilder.sets(for: list.regrouped()))
    }

    @Test func setOptionsReachTonalsFormatOneAtATime() {
        for mode in SetMode.allCases {
            var e = picks([0])[0]
            e.mode = mode
            let s = TonalWorkoutBuilder.sets(for: [e])[0]
            #expect([s.warmUp, s.eccentric, s.chains, s.burnout, s.spotter] == [mode == .warmUp, mode == .eccentric, mode == .chains, mode == .burnout, mode == .spotter])
            #expect(!s.dropSet && !s.flex && s.weightPercentage == 0)
        }
        var timed = picks([0])[0]
        timed.setCountsReps(false)
        let s = TonalWorkoutBuilder.sets(for: [timed])[0]
        #expect(s.prescribedReps == nil && s.prescribedDuration == 30)
    }

    @Test func searchFindsByNameAndMuscle() {
        let all = [move("Goblet Squat", ["Quads", "Glutes"]), move("Bench Press"), move("Push Up", onMachine: false), move("Old Squat", ["Quads"], active: false)]
        #expect(all.matching("squat").map(\.name) == ["Goblet Squat"])
        #expect(all.matching("press chest").map(\.name) == ["Bench Press"])
        #expect(all.matching("", muscle: "chest").map(\.name) == ["Bench Press", "Push Up"])
        #expect(all.matching("", muscle: "Chest", cablesOnly: true).map(\.name) == ["Bench Press"])
        #expect(all.matching("  ").count == 3)
    }
}

@Suite struct WorkoutSendingTests {
    let edit = WorkoutEdit(name: " Leg day ", target: WorkoutTarget(muscles: ["Quads"]), minutes: 50, exercises: picks([0, 0]))

    @Test func anUnsettledSendCantBeEdited() {
        var a = PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40, workout: TonalDraft(title: "T", exercises: picks([0])))
        a.workout?.sending = true
        let before = a
        let applied = a.apply(edit)
        #expect(!applied && a == before)
    }

    @Test func onlyChangedExercisesCutTheLinkToTonal() {
        var a = PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40)
        let applied = a.apply(edit)
        #expect(applied && a.title == "Leg day" && a.minutes == 50 && a.workout?.custom == true)
        a.workout?.tonalID = "t1"
        var renamed = edit
        renamed.name = ""
        a.apply(renamed)
        #expect(a.title == "Quads" && a.workout?.tonalID == "t1")
        renamed.exercises[0].sets = 5
        a.apply(renamed)
        #expect(a.workout?.tonalID == nil && a.workout?.sending == nil)
        let emptied = a.apply(WorkoutEdit(target: edit.target, minutes: 40, exercises: []))
        #expect(!emptied)
    }

    @Test func planChangesNeverWipeHandMadeWorkouts() {
        var a = PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40, workout: TonalDraft(title: "T", exercises: picks([0])))
        var longer = a
        longer.minutes = 60
        #expect(a.changed(to: longer).workout == nil)
        a.apply(edit)
        longer = a
        longer.minutes = 60
        #expect(a.changed(to: longer).workout == a.workout)
    }

    @Test func titlesOnTonalStayUnique() {
        #expect(FreeName.pick("Full body, Dec 30", taken: ["Back"]) == "Full body, Dec 30")
        #expect(FreeName.pick("Full body, Dec 30", taken: ["full body, Dec 30", "Full body, Dec 30 (2)"]) == "Full body, Dec 30 (3)")
        let saved = SavedWorkout(name: "Legs", minutes: 30, exercises: picks([0]))
        #expect(saved.copy(among: [saved]).name == "Legs (2)" && saved.copy(among: [saved]).id != saved.id)
    }

    @Test func handMadeWorkoutsRepeatWithTheUsualWeek() {
        var a = PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40)
        a.apply(edit)
        a.workout?.tonalID = "t1"
        let old = UsualWeek(meals: [], days: [ActivityTemplate(weekday: .wednesday, activities: [a.freshCopy()])])
        let day = old.makeDay(wednesday)
        #expect(day.activities[0].title == "Leg day" && day.activities[0].workout?.exercises.count == 2 && day.activities[0].workout?.tonalID == nil)
        let new = UsualWeek(meals: [], days: [ActivityTemplate(weekday: .wednesday, activities: [PlannedActivity(kind: .yoga, minutes: 30)])])
        #expect(day.following(new, insteadOf: old).activities.map(\.kind) == [.yoga])
        var sent = day
        sent.activities[0].workout?.tonalID = "t2"
        #expect(sent.following(new, insteadOf: old) == sent)
    }
}

@Suite struct WorkoutStorageTests {
    @Test func oldActivitiesStillDecode() throws {
        let json = #"{"id":"6E1C1B0E-0B0B-4B0B-8B0B-0B0B0B0B0B0B","kind":"strength","focus":"fullBody","minutes":40,"status":"planned","workout":{"title":"Full body","exercises":[{"id":"6E1C1B0E-0B0B-4B0B-8B0B-0B0B0B0B0B0C","movementID":"m","name":"Row","muscles":["Back"],"sets":3,"amount":10,"countReps":true,"block":0}]}}"#
        let a = try JSONDecoder().decode(PlannedActivity.self, from: Data(json.utf8))
        #expect(a.title == "Full body" && a.muscles == nil && a.workout?.custom == nil && a.workout?.exercises[0].setMode == .standard)
        #expect(try JSONDecoder().decode(PlannedActivity.self, from: JSONEncoder().encode(a)) == a)
    }

    @Test func valuesFromNewerDataDegrade() throws {
        let json = #"{"id":"6E1C1B0E-0B0B-4B0B-8B0B-0B0B0B0B0B0B","kind":"curling","focus":"neck","style":"zen","minutes":40,"status":"planned","workout":{"title":"T","exercises":[{"id":"6E1C1B0E-0B0B-4B0B-8B0B-0B0B0B0B0B0C","movementID":"m","name":"Row","muscles":[],"sets":3,"amount":10,"countReps":true,"block":0,"mode":"hover"}]}}"#
        let a = try JSONDecoder().decode(PlannedActivity.self, from: Data(json.utf8))
        #expect(a.kind == .other && a.title == "Other activity" && a.focus == nil && a.style == .balanced)
        #expect(a.workout?.exercises[0].setMode == .standard)
    }

    @Test func everyNewFieldSurvivesSaving() throws {
        var a = PlannedActivity(kind: .strength, minutes: 45, startMinute: 600)
        var exercises = picks([0, 0])
        exercises[0].mode = .chains
        a.apply(WorkoutEdit(name: "Mix", target: WorkoutTarget(muscles: ["Chest", "Calves"], style: .endurance), minutes: 45, exercises: exercises))
        #expect(try JSONDecoder().decode(PlannedActivity.self, from: JSONEncoder().encode(a)) == a)
    }

    @Test func backupsCarrySavedWorkoutsAndOldOnesOpen() throws {
        let saved = SavedWorkout(name: "Legs", minutes: 30, exercises: picks([0]))
        var archive = Archive(createdAt: Date(timeIntervalSince1970: 0), profile: Profile(), schedule: Schedule(), usualWeek: SampleWeek.usualWeek,
                              foods: [], days: [], measurements: [], plannedWeeks: [], savedWorkouts: [saved])
        let key = RecoveryKey()
        #expect(try BackupFile.open(BackupFile.seal(archive, key: key), key: key).savedWorkouts == [saved])
        archive.savedWorkouts = nil
        #expect(!String(decoding: try BackupFile.encoder.encode(archive), as: UTF8.self).contains("savedWorkouts"))
        #expect(try BackupFile.open(BackupFile.seal(archive, key: key), key: key).savedWorkouts == nil)
    }
}

@Suite struct OtherActivityTests {
    let noon = wednesday.date(minute: 720)
    private func day(_ a: [PlannedActivity]) -> DayRecord { DayRecord(day: wednesday, meals: [], activities: a) }

    @Test func newKindsMatchAppleHealth() {
        let plan = day([PlannedActivity(kind: .walk, minutes: 30), PlannedActivity(kind: .yoga, minutes: 30), PlannedActivity(kind: .other, minutes: 60, name: "tennis ")])
        let out = WorkoutMatcher.apply([RecordedWorkout(id: "y", kind: .yoga, start: noon, end: noon + 1800),
                                        RecordedWorkout(id: "t", kind: .other, start: noon + 4000, end: noon + 7000, name: "Tennis"),
                                        RecordedWorkout(id: "h", kind: .hike, start: noon + 8000, end: noon + 10_000)], to: plan)
        #expect(out.activities.count == 3 && out.activities.allSatisfy { $0.status == .done })
        #expect(out.activities[0].completion?.externalID == "h")
    }

    @Test func otherOnlyMatchesItsOwnName() {
        let golf = RecordedWorkout(id: "g", kind: .other, start: noon, end: noon + 1800, name: "Golf")
        let out = WorkoutMatcher.apply([golf], to: day([PlannedActivity(kind: .other, minutes: 60, name: "Tennis")]))
        #expect(out.activities.map(\.title) == ["Tennis", "Golf"] && out.activities[0].status == .planned)
        #expect(WorkoutMatcher.apply([golf], to: out) == out)
    }

    @Test func twoOfAKindTickTheCloserOne() {
        let plan = day([PlannedActivity(kind: .strength, minutes: 30, startMinute: 420), PlannedActivity(kind: .strength, minutes: 30, startMinute: 1080)])
        let evening = wednesday.date(minute: 1090)
        let out = WorkoutMatcher.apply([RecordedWorkout(id: "e", kind: .strength, start: evening, end: evening + 1800)], to: plan)
        #expect(out.activities.map(\.status) == [.planned, .done])
    }

    @Test func summaryKeepsYogaApartFromCardio() {
        let s = WeekSummary(days: [day([PlannedActivity(kind: .yoga, minutes: 30, status: .done), PlannedActivity(kind: .row, minutes: 30)])], today: wednesday)
        #expect((s.otherDone, s.otherPlanned, s.cardioPlanned, s.cardioDone) == (1, 1, 1, 0))
    }
}
