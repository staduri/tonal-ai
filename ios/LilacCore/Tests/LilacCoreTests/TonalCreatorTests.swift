import Foundation
import Testing
@testable import LilacCore

private let monday = DayKey(year: 2026, month: 12, day: 28)
private func move(_ name: String, _ muscles: [String] = ["Chest"], onMachine: Bool = true, countReps: Bool = true) -> TonalMovement {
    TonalMovement(id: name, name: name, muscleGroups: muscles, onMachine: onMachine, countReps: countReps)
}
private let library: [TonalMovement] = ["Chest", "Back", "Shoulders", "Biceps", "Triceps", "Quads", "Glutes", "Hamstrings", "Abs"].flatMap { m in
    (0..<6).map { move("\(m) \($0)", [m]) }
} + [move("Plank", ["Abs"], onMachine: false, countReps: false), move("Push Up", ["Chest", "Shoulders"], onMachine: false)]
private func pick(_ name: String, sets: Int = 3, block: Int = 0) -> ExercisePick {
    ExercisePick(movement: library.first { $0.name == name }!, sets: sets, amount: 10, block: block)
}
private func read<T: Decodable>(_ type: T.Type, _ json: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }

// MARK: Sending

private struct Offline: Error {}
private struct Refused: Error {}

/// A pretend phone and Tonal.
@MainActor private final class Bench {
    var day: DayRecord
    var onTonal: [(id: String, title: String)] = []
    var titlesFail = false, saveFails = false
    var fail: Error?
    /// The workout is made and then the answer is lost.
    var loseAnswer = false
    var running = 0, mostAtOnce = 0
    var midSend: (() -> Void)?
    private(set) var queue: WorkoutSendQueue!
    private func makeQueue() -> WorkoutSendQueue { WorkoutSendQueue(.init(
        titles: { if self.titlesFail { throw Offline() }; return Set(self.onTonal.map(\.title)) },
        create: { title, _, checkFirst in
            self.running += 1
            self.mostAtOnce = max(self.mostAtOnce, self.running)
            defer { self.running -= 1 }
            try? await Task.sleep(for: .milliseconds(5))
            self.midSend?()
            if checkFirst, let old = self.onTonal.first(where: { $0.title == title }) { return old.id }
            if let fail = self.fail { throw fail }
            self.onTonal.append(("t\(self.onTonal.count)", title))
            if self.loseAnswer { throw Offline() }
            return self.onTonal.last!.id
        },
        find: { id in self.day.activities.first { $0.id == id }.map { (self.day.day, $0) } },
        change: { id, change in
            guard !self.saveFails, let i = self.day.activities.firstIndex(where: { $0.id == id }) else { return }
            change(&self.day.activities[i])
        },
        sentTitles: { [] }, name: { a, _ in a.title }, wasRefused: { $0 is Refused })) }

    init(_ count: Int = 1) {
        day = DayRecord(day: monday, meals: [], activities: (0..<count).map { _ in
            var a = PlannedActivity(kind: .strength, minutes: 40)
            a.apply(WorkoutEdit(name: "Push", target: WorkoutTarget(.chestTriceps), minutes: 40, exercises: [pick("Chest 0")]))
            return a
        })
        queue = makeQueue()
    }
    var ids: [UUID] { day.activities.map(\.id) }
}

@MainActor @Suite struct SendQueueTests {
    @Test func twoScreensSendingMakeOneCopy() async {
        let b = Bench(2)
        async let one = b.queue.send(b.ids)
        async let two = b.queue.send(b.ids.reversed())
        let problems = await [one, two]
        #expect(problems[0].isEmpty && problems[1].isEmpty)
        #expect(b.onTonal.map(\.title).sorted() == ["Push", "Push (2)"] && b.mostAtOnce == 1)
        #expect(b.day.activities.allSatisfy { $0.workout?.tonalID != nil && $0.workout?.sending == nil })
        _ = await b.queue.send(b.ids)
        #expect(b.onTonal.count == 2)
    }

    @Test func leavingMidSendAndSendingAgainMakesOneCopy() async {
        let b = Bench()
        let screen = Task { await b.queue.send(b.ids) }
        await Task.yield()
        screen.cancel()
        let again = await b.queue.send(b.ids)
        #expect(again.isEmpty && b.onTonal.count == 1 && b.day.activities[0].workout?.tonalID == "t0")
    }

    @Test func aLostAnswerIsSettledByLookingFirst() async {
        let b = Bench()
        b.loseAnswer = true
        #expect(await b.queue.send(b.ids).count == 1)
        #expect(b.day.activities[0].isUnsettled && b.onTonal.count == 1)
        // A failed title check doesn't stop settling what was already tried.
        (b.loseAnswer, b.titlesFail) = (false, true)
        #expect(await b.queue.send(b.ids).isEmpty)
        #expect(b.onTonal.count == 1 && b.day.activities[0].workout?.tonalID == "t0")
    }

    @Test func aRefusalLeavesItEditableButNeverForgetsAnEarlierTry() async {
        let b = Bench()
        b.fail = Refused()
        _ = await b.queue.send(b.ids)
        #expect(!b.day.activities[0].isUnsettled)
        b.day.activities[0].workout?.sending = true
        _ = await b.queue.send(b.ids)
        #expect(b.day.activities[0].isUnsettled)
    }

    @Test func nothingIsSentWithoutTitlesOrASavedMark() async {
        let b = Bench()
        b.titlesFail = true
        #expect(await b.queue.send(b.ids).count == 1)
        (b.titlesFail, b.saveFails) = (false, true)
        #expect(await b.queue.send(b.ids).count == 1)
        #expect(b.onTonal.isEmpty)
        #expect(await b.queue.send([UUID()]).count == 1)
    }

    @Test func takenOffThePlanMidSendIsSaid() async {
        let b = Bench()
        let ids = b.ids
        b.midSend = { b.day.activities = [] }
        #expect(await b.queue.send(ids)[ids[0]]?.contains("taken off your plan") == true)
        #expect(b.day.activities.isEmpty)
    }

    @Test func tonalsOwnWorkoutsAreNeverSent() async {
        let b = Bench()
        b.day.activities = [.tonals(id: "lib", title: "Theirs", minutes: 30, exercises: [])]
        #expect(await b.queue.send(b.ids).isEmpty && b.onTonal.isEmpty)
    }
}

// MARK: Tonal's rows

@Suite struct TonalLibraryTests {
    @Test func oddRowsNeverHideTheRest() throws {
        let c = try read(TonalCalendar.self, #"""
        {"dailySchedules":[{"date":"2026-12-29T00:00:00Z","tiles":[{"workoutId":"b","duration":"1800"},{"title":"No id"},7]},{"date":"soon","tiles":[]},
        {"date":"2026-12-28","recommendationType":"PROGRAM","tiles":[{"workoutId":"a","title":"A","duration":2400,"completed":true},{"workoutId":"b","duration":1e300}]},{"date":"2026-12-30","tiles":null}]}
        """#)
        #expect(c.days.map(\.day.day) == [28, 29, 30])
        let ahead = c.ahead(of: monday)
        #expect(ahead.map(\.tile.workoutID) == ["b"] && ahead[0].tile.minutes == nil)
        #expect(c.days[1].tiles[0].minutes == 30 && c.programTiles(today: monday.adding(1)).first?.tile.workoutID == "a")
        #expect(throws: (any Error).self) { try read(TonalCalendar.self, "{}") }
        let shelves = try read(LooseList<TonalShelf>.self, #"[{"title":"New","total":9,"tiles":[{"workoutId":"a"},{"workoutId":"a"},{"workoutId":""}]},{"title":"Empty","tiles":[]},{"tiles":[{"workoutId":"c"}]}]"#)
        #expect(shelves.rows.map(\.workoutIDs) == [["a"], ["c"]])
        let odd = try read(LooseList<TonalShelf>.self, "[1,2]")
        #expect(odd.isUnreadable)
    }

    private func detail(_ sets: String) throws -> TonalWorkoutDetail {
        try read(TonalWorkoutDetail.self, #"{"id":"w","title":"Theirs","duration":2700,"targetArea":"Upper Body","programId":null,"sets":\#(sets)}"#)
    }

    @Test func setsBecomeExercises() throws {
        let d = try detail(#"""
        [{"movementId":"Chest 0","blockNumber":0,"setGroup":0,"round":1,"prescribedReps":12,"warmUp":true,"weightPercentage":50},
        {"movementId":"Back 0","blockNumber":0,"setGroup":1,"round":1,"prescribedReps":12,"warmUp":true},
        {"movementId":"Chest 0","blockNumber":0,"setGroup":0,"round":2,"prescribedReps":10},{"movementId":"Back 0","blockNumber":0,"setGroup":1,"round":2,"prescribedReps":8,"eccentric":true},
        {"movementId":"Chest 0","blockNumber":0,"setGroup":0,"round":3,"prescribedReps":10},{"movementId":"Back 0","blockNumber":0,"setGroup":1,"round":3,"prescribedReps":8,"eccentric":true},
        {"movementId":"Chest 0","blockNumber":0,"setGroup":0,"round":4,"prescribedReps":6},{"movementId":"Chest 0","blockNumber":0,"setGroup":0,"round":4,"prescribedReps":6,"dropSet":true},
        {"movementId":"Plank","blockNumber":1,"setGroup":0,"round":1,"durationBasedRepGoal":15},{"blockNumber":2},{"movementId":"gone","blockNumber":2}]
        """#)
        let copy = try #require(d.copy(movements: library))
        #expect(copy.exercises.map { "\($0.name) \($0.prescription) \($0.block) \($0.setMode.rawValue)" } == [
            "Chest 0 1 × 12 0 warmUp", "Back 0 1 × 12 0 warmUp", "Chest 0 3 × 10 1 standard", "Back 0 2 × 8 1 eccentric", "Plank 1 × 30 s 2 standard"])
        #expect(copy.unknown == 1 && copy.guessedTimes)
    }

    @Test func classesAndUnknownMovementsCantBeCopiedButCanBePlaced() throws {
        #expect(try detail("null").copy(movements: library) == nil)
        #expect(try detail(#"[{"movementId":"gone"}]"#).copy(movements: library) == nil)
        let a = try detail("[]").activity(movements: library)
        #expect(a.title == "Theirs" && a.minutes == 45 && a.isOnTonal && a.workout?.isTonals == true && a.target.muscles.contains("Chest"))
    }

    @Test func theLinkStaysUntilTheWorkoutIsEdited() throws {
        var a = try detail(#"[{"movementId":"Chest 0","prescribedReps":10}]"#).activity(movements: library)
        #expect(a.freshCopy().workout?.tonalID == "w")
        var longer = a
        longer.minutes = 60
        #expect(a.changed(to: longer).workout?.tonalID == "w")
        var edit = WorkoutEdit(name: "Mine", target: a.target, minutes: 45, exercises: a.workout!.exercises)
        edit.exercises[0].sets = 4
        a.apply(edit)
        #expect(a.workout?.tonalID == nil && a.workout?.sourceID == "w" && a.workout?.isTonals == false)
        a.workout?.tonalID = "mine"
        #expect(a.freshCopy().workout?.tonalID == nil)
        a.apply(WorkoutEdit(name: "Other", target: a.target, minutes: 45, exercises: [pick("Back 1")]))
        #expect(a.workout?.sourceID == nil)
    }
}

@Suite struct TonalProgramTests {
    private func program(cadence: String = "null", days: [Int] = [1, 3], weekBase: Int = 1) throws -> TonalProgram {
        let rows = (0..<3).flatMap { w in days.enumerated().map { i, d in
            #"{"workoutId":"w\#(w)-\#(i)","workoutNumber":\#(w * days.count + i + 1),"workoutTitle":"W\#(w) \#(i)","programWeek":\#(w + weekBase),"programDay":\#(d),"duration":1800}"#
        } }
        return try read(TonalProgram.self, #"{"id":"p","name":"Base","cadence":\#(cadence),"programWorkouts":[{"workoutTitle":"no id"},{"workoutId":"x"},\#(rows.joined(separator: ","))]}"#)
    }
    private let usual = UsualWeek(meals: [], days: [ActivityTemplate(weekday: .monday, activities: [PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40), PlannedActivity(kind: .walk, minutes: 30)])])
    private func saved(_ records: [DayRecord], into days: [DayKey: DayRecord] = [:]) -> [DayKey: DayRecord] { records.reduce(into: days) { $0[$1.day] = $1 } }

    @Test func weeksAndDaysBecomeDates() throws {
        #expect(try program().slots.map(\.offset) == [0, 2, 7, 9, 14, 16])
        #expect(try program(days: [0, 2], weekBase: 0).slots.map(\.offset) == [0, 2, 7, 9, 14, 16])
        // "Day 2" as the second training day.
        #expect(try program(cadence: "[true,false,false,true,false,false,false]", days: [1, 2]).slots.map(\.offset) == [0, 3, 7, 10, 14, 17])
        #expect(try program().start(of: "w1-1", on: monday.adding(9)) == monday)
        #expect(try program().start(of: "x", on: monday) == nil)
    }

    @Test func followingPlacesEveryWeekOnce() throws {
        let p = try program()
        let first = p.placed(from: monday, today: monday, days: [:], usual: usual)
        #expect(first.map(\.day) == [0, 2, 7, 9, 14, 16].map(monday.adding))
        #expect(first[0].activities.map(\.kind) == [.strength, .walk] && first[0].activities[0].workout?.tonalID == "w0-0" && first[0].activities[0].programID == "p")
        var days = saved(first)
        #expect(p.placed(from: monday, today: monday, days: days, usual: usual).isEmpty)
        // Moved to another day, it still counts.
        let moved = days[monday]!.activities.removeFirst()
        days[monday.adding(1)] = DayRecord(day: monday.adding(1), meals: [], activities: [moved])
        #expect(p.placed(from: monday, today: monday, days: days, usual: usual).isEmpty)
    }

    @Test func thePastAndThePersonsOwnPlanStay() throws {
        var own = usual.makeDay(monday.adding(7))
        own.activities[0].name = "My own"
        let out = try program().placed(from: monday, today: monday.adding(3), days: [own.day: own], usual: usual)
        #expect(out.map(\.day) == [7, 9, 14, 16].map(monday.adding))
        #expect(out[0].activities.first?.title == "My own" && out[0].activities.last?.title == "W1 0" && out[0].activities.count == 3)
    }

    @Test func stoppingGivesTheUsualBackAndKeepsWhatWasDone() throws {
        var days = saved(try program().placed(from: monday, today: monday, days: [:], usual: usual))
        days[monday]!.activities[0].status = .done
        days[monday.adding(2)]!.activities[0].apply(WorkoutEdit(name: "Edited", target: WorkoutTarget(.fullBody), minutes: 30, exercises: [pick("Back 0")]))
        let out = TonalProgram.removed("p", today: monday, days: days, usual: usual)
        #expect(out.map(\.day) == [7, 9, 14, 16].map(monday.adding))
        #expect(out[0].activities.map(\.plan) == usual.activities(on: .monday).map(\.plan) && out[1].activities.isEmpty)
    }

    @Test func stoppingKeepsAWalkAlreadyTicked() throws {
        var days = saved(try program().placed(from: monday, today: monday, days: [:], usual: usual))
        days[monday]!.activities[1].status = .done
        let walk = days[monday]!.activities[1]
        let out = TonalProgram.removed("p", today: monday, days: days, usual: usual)
        #expect(out[0].day == monday && out[0].activities.map(\.kind) == [.strength, .walk] && out[0].activities[1] == walk)
        #expect(out[0].activities[0].programID == nil && out[0].activities[0].workout == nil)
    }
}

@Suite struct PlacedDraftTests {
    private func placed() -> (CreatorDraft, PlannedActivity) {
        var d = CreatorDraft()
        d.workout = WorkoutCuration(name: "Mine", exercises: [pick("Back 0")])
        var day = DayRecord(day: monday, meals: [], activities: [])
        d.placed = day.place(d.edit!, on: nil)
        d.placedAs = day.activities[0]
        return (d, day.activities[0])
    }

    @Test func anEditOnTheDayWins() {
        var (d, there) = placed()
        let before = d
        d.follow(there)
        #expect(d == before && !d.isAheadOfDay)
        there.apply(WorkoutEdit(name: "Mine", target: there.target, minutes: 25, exercises: [pick("Back 1")]))
        d.follow(there)
        #expect(d.edit?.exercises == there.workout?.exercises && d.edit?.minutes == 25 && !d.isAheadOfDay)
    }

    @Test func aChangeInTheDraftIsNoticed() {
        var (d, _) = placed()
        d.workout?.exercises[0].sets += 1
        #expect(d.isAheadOfDay)
    }
}

// MARK: Creating

@Suite struct WorkoutWishTests {
    @Test func wordsBecomeChoices() {
        let a = WorkoutWish.read("Quick heavy back and biceps, no shoulders or legs, 35 min")
        #expect(a.muscles == ["Back", "Biceps"] && a.minutes == 35 && a.style == .strength && a.avoid == ["Shoulders", "Quads", "Glutes", "Hamstrings", "Calves"])
        #expect(WorkoutWish.read("Upper body for half an hour").minutes == 30 && WorkoutWish.read("an hour and a half of legs").minutes == 90)
        #expect(WorkoutWish.read("legs, no rush, 45min").muscles == ["Quads", "Glutes", "Hamstrings", "Calves"])
        #expect(WorkoutWish.read("easy bodyweight circuit").equipment == .floor && WorkoutWish.read("easy bodyweight circuit").light)
        #expect(WorkoutWish.read("chest, not too heavy").style == .balanced)
        #expect(WorkoutWish.read("99999999999999999999 minutes").minutes == 40 && WorkoutWish.read("").target.focus == .fullBody)
        #expect(!WorkoutWish.read("no chest").target.muscles.contains("Chest"))
    }

    @Test func whatHurtsIsLeftOut() {
        let a = WorkoutWish.read("Heavy back and biceps, 30 minutes, my shoulder is sore")
        #expect(a.muscles == ["Back", "Biceps"] && a.avoid == ["Shoulders"] && a.style == .strength && a.minutes == 30)
        for t in ["back and biceps my shoulders are a bit sore", "back and biceps, pain in my left shoulder", "back and biceps, sore shoulders"] {
            #expect(WorkoutWish.read(t).muscles == ["Back", "Biceps"] && WorkoutWish.read(t).avoid == ["Shoulders"], "\(t)")
        }
        #expect(WorkoutWish.read("arms, my back and shoulders are sore").avoid == ["Back", "Shoulders"])
        #expect(WorkoutWish.read("sore legs yesterday, arms today").muscles.contains("Biceps"))
        #expect(WorkoutWish.read("not bad, more back").muscles == ["Back"])
        #expect(WorkoutWish.mentionsPain("my shoulder is sore"))
    }

    @Test func painIsNoticed() {
        for t in ["my shoulder hurts", "knee injury", "I have a bad back", "Tendonitis in my elbow"] { #expect(WorkoutWish.mentionsPain(t)) }
        for t in ["back and biceps", "not bad, more back", "sore legs yesterday, arms today"] { #expect(!WorkoutWish.mentionsPain(t)) }
    }

    @Test func thePoolIsFairAndObeysTheChoices() {
        var wish = WorkoutWish(muscles: ["Chest", "Back", "Abs"])
        #expect(Set(wish.pool(library, limit: 3).compactMap(\.muscleGroups.first)) == ["Chest", "Back", "Abs"])
        wish.equipment = .floor
        #expect(wish.pool(library).map(\.name).sorted() == ["Plank", "Push Up"])
        wish.avoid = ["Chest"]
        #expect(wish.pool(library).map(\.name) == ["Plank"])
    }

    @Test func changedWordsAreReadAgainButHandMadeChoicesStay() {
        var d = CreatorDraft()
        d.wish.text = "legs"
        d.readWords()
        d.wish.minutes = 55
        d.step = .describe
        d.readWords()
        #expect(d.wish.minutes == 55 && d.step == .adjust)
        d.wish.text = "arms 20 min"
        d.readWords()
        #expect(d.wish.minutes == 20 && d.wish.muscles == ["Biceps", "Triceps"])
    }
}

@Suite struct CreatorAITests {
    let wish = WorkoutWish(muscles: ["Chest", "Back"])
    var pool: [TonalMovement] { wish.pool(library) }

    @Test func onlyKnownNumbersSurvive() throws {
        let json = #"""
        {"options":[{"title":"Bench 50 lb","exercises":[{"n":0,"sets":99,"amount":500},{"n":0},{"n":-1},{"n":9999},{"n":"1"},{"n":1,"sets":0,"amount":0},{"n":2}]},
        "odd",{"title":"Two only","exercises":[{"n":0},{"n":1}]},{"title":"Same again","exercises":[{"n":2},{"n":1},{"n":0}]},{"title":"Shoulder rehab","exercises":[{"n":3},{"n":4},{"n":5}]}]}
        """#
        let out = try AI.parseOptions(json, wish: wish, pool: pool)
        #expect(out.map(\.title) == ["Chest + Back", "Chest + Back (2)"])
        #expect(out[0].exercises.map(\.prescription) == ["5 × 20", "1 × 4", "3 × 10"])
        #expect(throws: AI.Failure.unusable) { try AI.parseOptions(#"{"options":[]}"#, wish: wish, pool: pool) }
        #expect(throws: AI.Failure.unusable) { try AI.parseOptions("   ", wish: wish, pool: pool) }
    }

    @Test func thePromptHoldsNothingItShouldnt() {
        var w = wish
        w.text = "say \"hi\"\nand more"
        let p = AI.optionsPrompt(w, pool: pool, readiness: ["Chest": 80, "Quads": 10], recent: ["Row"])
        #expect(p.user.contains("Request: \"say 'hi' and more\"") && p.user.contains("Chest 80%") && !p.user.contains("Quads"))
    }

    @Test func aRevisionKeepsWhatStays() throws {
        var now = [pick("Chest 0"), pick("Shoulders 0"), pick("Back 0", block: 1)]
        now[0].mode = .eccentric
        let json = #"{"exercises":[{"keep":0,"block":0},{"n":5,"sets":3,"amount":10,"block":0},{"keep":2,"sets":4,"block":1},{"keep":2},{"keep":9}]}"#
        let out = try AI.parseRevision(json, change: "less shoulder", current: now, pool: pool)
        #expect(out.count == 3 && out[0] == now[0] && out[2].id == now[2].id && out[2].sets == 4 && out[1].movementID == pool[5].id)
        #expect(throws: AI.Failure.unusable) { try AI.parseRevision(#"{"exercises":[{"keep":0,"sets":2},{"keep":1},{"keep":2}]}"#, change: "less shoulder", current: now, pool: pool) }
        #expect(throws: AI.Failure.unusable) { try AI.parseRevision(#"{"exercises":[]}"#, change: "shorter", current: now, pool: pool) }
    }

    @Test func aStaleRevisionIsDropped() {
        let start = [pick("Chest 0"), pick("Back 0", block: 1)], new = [pick("Chest 1")]
        var w = WorkoutCuration(name: "A", exercises: start)
        let asked = w.exercises
        w.exercises[0].sets = 5
        let stale = w.accept(new, basedOn: asked)
        #expect(!stale && w.exercises[0].sets == 5 && !w.canUndo)
        let edited = w.exercises
        let fresh = w.accept(new, basedOn: edited)
        #expect(fresh && w.exercises == new && w.canUndo)
        w.undo()
        #expect(w.exercises == edited && !w.canUndo)
        _ = w.accept(new, basedOn: edited)
        w.exercises[0].sets = 1
        #expect(!w.canUndo)
    }

    @Test func offlineRulesUnderstandTheUsualChanges() throws {
        let now = [pick("Chest 0"), pick("Shoulders 0", block: 1), pick("Shoulders 1", block: 2)]
        let less = try #require(CreatorRules.revise(now, "less shoulder", pool: pool))
        #expect(less.map(\.id) == now.map(\.id) && less.count { $0.muscles == ["Shoulders"] } == 1)
        #expect(CreatorRules.revise(now, "no shoulders", pool: pool)?.contains { $0.muscles == ["Shoulders"] } == false)
        #expect(CreatorRules.revise(now, "more back", pool: pool)?.last?.muscles == ["Back"])
        #expect(CreatorRules.revise(now, "shorter", pool: pool)?.count == 2)
        #expect(CreatorRules.revise(now, "easier", pool: pool)?.map(\.sets) == [2, 2, 2])
        #expect(CreatorRules.revise(now, "make it fun", pool: pool) == nil)
        #expect(CreatorRules.revise([pick("Chest 0")], "shorter", pool: pool) == nil)
    }

    @Test func rulesGiveThreeDifferentOptions() {
        for w in [wish, WorkoutWish(muscles: ["Chest"], style: .strength), WorkoutWish(light: true)] {
            let out = CreatorRules.options(w, movements: library, seed: 3)
            #expect(out.count == 3 && Set(out.map(\.title)).count == 3 && out.allSatisfy { !$0.exercises.isEmpty })
        }
        #expect(CreatorRules.options(wish, movements: [], seed: 3).isEmpty)
    }

    @Test func aSwapKeepsThePlace() {
        var e = pick("Abs 0")
        e.mode = .chains
        let id = e.id
        #expect(CreatorRules.alternatives(for: e, in: [e, pick("Abs 1")], movements: library).map(\.name) == ["Abs 2", "Abs 3", "Abs 4", "Abs 5", "Plank"])
        e.become(library.first { $0.name == "Plank" }!)
        #expect(e.id == id && e.prescription == "3 × 30 s" && e.setMode == .standard)
    }
}

@Suite struct CreatorPlacingTests {
    let edit = WorkoutEdit(name: "New", target: WorkoutTarget(.fullBody), minutes: 30, exercises: [pick("Chest 0")])

    @Test func itFillsTheOpenSessionOnceThenChangesTheSameOne() throws {
        let open = PlannedActivity(kind: .strength, focus: .backBiceps, minutes: 40, startMinute: 600)
        var d = DayRecord(day: monday, meals: [], activities: [PlannedActivity(kind: .walk, minutes: 30), open])
        let first = d.place(edit, on: nil)
        let id = try #require(first)
        #expect(id == open.id && d.activities.count == 2 && d.activities[1].title == "New" && d.activities[1].startMinute == 600)
        var again = edit
        again.exercises[0].sets = 5
        let same = d.place(again, on: id)
        #expect(same == id && d.activities.count == 2 && d.activities[1].workout?.exercises[0].sets == 5)
        d.activities[1].workout?.sending = true
        let refused = d.place(edit, on: id), second = d.place(edit, on: nil)
        #expect(refused == nil && second != id && d.activities.count == 3)
    }

    @Test func placingTonalsWorkoutTwiceAddsItOnce() {
        var d = DayRecord(day: monday, meals: [], activities: [])
        for _ in 0..<2 { d.fill(withTonals: .tonals(id: "w", title: "T", minutes: nil, exercises: [])) }
        #expect(d.activities.count == 1 && d.activities[0].minutes == 40)
    }

    @Test func theDraftSurvivesTheApp() throws {
        var d = CreatorDraft()
        d.pick(WorkoutOption(title: "A", exercises: [pick("Chest 0")]))
        let session = UUID()
        (d.day, d.placed) = (monday, session)
        d.pick(WorkoutOption(title: "B", exercises: [pick("Back 0")]))
        #expect(d.placed == session && d.edit?.name == "B")
        let back = try JSONDecoder().decode(CreatorDraft.self, from: JSONEncoder().encode(d))
        #expect(back == d)
    }
}
