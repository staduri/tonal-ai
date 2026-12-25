import Foundation

// Tonal's calendar, library and programs. The shapes come from other people's notes, not from Tonal, so everything
// but an id may be missing and one odd row never hides the rest.

private extension KeyedDecodingContainer {
    func text(_ key: Key) -> String? {
        let t = (try? decodeIfPresent(String.self, forKey: key))??.trimmingCharacters(in: .whitespacesAndNewlines)
        return t?.isEmpty == false ? t : nil
    }
    func id(_ key: Key) throws -> String {
        guard let t = text(key) else { throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "No id") }
        return t
    }
    func number(_ key: Key) -> Double? {
        let n = (try? decodeIfPresent(Double.self, forKey: key)) ?? text(key).flatMap(Double.init)
        return n.flatMap { $0.isFinite && abs($0) < 1_000_000 ? $0 : nil }
    }
    func whole(_ key: Key) -> Int? { number(key).map { Int($0) } }
    func flag(_ key: Key) -> Bool { ((try? decodeIfPresent(Bool.self, forKey: key)) ?? nil) ?? false }
    func rows<T: Decodable>(_ key: Key) -> [T] { ((try? decodeIfPresent(LooseList<T>.self, forKey: key)) ?? nil)?.rows ?? [] }
}

/// A list read row by row. `isUnreadable` when there were rows and not one made sense.
public struct LooseList<T: Decodable>: Decodable {
    public var rows: [T]
    public var isUnreadable: Bool
    private struct Row: Decodable { var value: T?; init(from d: Decoder) throws { value = try? T(from: d) } }
    public init(from decoder: Decoder) throws {
        let all = try decoder.singleValueContainer().decode([Row].self)
        rows = all.compactMap(\.value)
        isUnreadable = rows.isEmpty && !all.isEmpty
    }
}

/// Tonal gives seconds.
private func minutes(_ seconds: Double?) -> Int? { seconds.flatMap { $0 > 0 && $0 < 86_400 ? max(1, Int(($0 / 60).rounded())) : nil } }

// MARK: - Calendar and library

public struct TonalTile: Decodable, Hashable, Sendable {
    public var workoutID: String
    public var type: String?
    public var title: String?
    public var minutes: Int?
    public var completed: Bool
    public var level: String?
    enum CodingKeys: String, CodingKey { case workoutId, type, title, duration, completed, level }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workoutID = try c.id(.workoutId)
        (type, title, level) = (c.text(.type), c.text(.title), c.text(.level))
        minutes = LilacCore.minutes(c.number(.duration))
        completed = c.flag(.completed)
    }
}

public struct TonalCalendarDay: Decodable, Hashable, Sendable {
    public var day: DayKey
    public var recommendation: String?
    public var tiles: [TonalTile]
    enum CodingKeys: String, CodingKey { case date, recommendationType, tiles }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let day = DayKey(String(try c.id(.date).prefix(10))) else { throw DecodingError.dataCorruptedError(forKey: .date, in: c, debugDescription: "Bad day") }
        self.day = day
        recommendation = c.text(.recommendationType)
        tiles = c.rows(.tiles)
    }
}

public struct TonalCalendar: Decodable, Sendable {
    public var days: [TonalCalendarDay]
    enum CodingKeys: String, CodingKey { case dailySchedules }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let list = try c.decode(LooseList<TonalCalendarDay>.self, forKey: .dailySchedules)
        guard !list.isUnreadable else { throw DecodingError.dataCorruptedError(forKey: .dailySchedules, in: c, debugDescription: "No readable days") }
        days = list.rows.sorted { $0.day < $1.day }
    }

    /// What Tonal still has lined up, each workout once.
    public func ahead(of today: DayKey) -> [(day: DayKey, tile: TonalTile)] {
        var seen = Set<String>()
        return days.filter { $0.day >= today }.flatMap { d in d.tiles.filter { !$0.completed }.map { (d.day, $0) } }.filter { seen.insert($0.1.workoutID).inserted }
    }

    /// The tiles most likely to belong to a program, best first.
    public func programTiles(today: DayKey) -> [(day: DayKey, tile: TonalTile)] {
        let all = days.flatMap { d in d.tiles.map { (d.day, $0, "\(d.recommendation ?? "") \($0.type ?? "")".localizedCaseInsensitiveContains("program")) } }
        return all.sorted { a, b in
            if a.2 != b.2 { return a.2 }
            return abs(today.days(until: a.0)) < abs(today.days(until: b.0))
        }.map { ($0.0, $0.1) }
    }
}

public struct TonalShelf: Decodable, Hashable, Sendable, Identifiable {
    public var title: String
    public var workoutIDs: [String]
    public var id: String { "\(title)|\(workoutIDs.first ?? "")" }
    private struct Tile: Decodable {
        var workoutID: String
        enum CodingKeys: String, CodingKey { case workoutId }
        init(from decoder: Decoder) throws { workoutID = try decoder.container(keyedBy: CodingKeys.self).id(.workoutId) }
    }
    enum CodingKeys: String, CodingKey { case title, tiles }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.text(.title) ?? "More workouts"
        var seen = Set<String>()
        workoutIDs = (c.rows(.tiles) as [Tile]).map(\.workoutID).filter { seen.insert($0).inserted }
        guard !workoutIDs.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .tiles, in: c, debugDescription: "Empty shelf") }
    }
}

// MARK: - One workout

public struct TonalSourceSet: Decodable, Hashable, Sendable {
    public var movementID: String
    public var block: Int, group: Int?, round: Int?
    public var reps: Int?, seconds: Int?
    public var warmUp: Bool, dropSet: Bool, weightPercentage: Double?
    public var eccentric: Bool, chains: Bool, burnout: Bool, spotter: Bool
    enum CodingKeys: String, CodingKey {
        case movementId, blockNumber, setGroup, round, repetition, prescribedReps, prescribedDuration, weightPercentage, warmUp, dropSet, eccentric, chains, burnout, spotter
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        movementID = try c.id(.movementId)
        block = c.whole(.blockNumber) ?? 0
        group = c.whole(.setGroup)
        round = c.whole(.round) ?? c.whole(.repetition)
        (reps, seconds) = (c.whole(.prescribedReps), c.whole(.prescribedDuration))
        weightPercentage = c.number(.weightPercentage)
        (warmUp, dropSet) = (c.flag(.warmUp), c.flag(.dropSet))
        (eccentric, chains, burnout, spotter) = (c.flag(.eccentric), c.flag(.chains), c.flag(.burnout), c.flag(.spotter))
    }
    var mode: SetMode {
        warmUp ? .warmUp : eccentric ? .eccentric : chains ? .chains : burnout ? .burnout : spotter ? .spotter : .standard
    }
}

public struct TonalWorkoutDetail: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var minutes: Int?
    public var level: String?
    public var targetArea: String?
    public var programID: String?
    public var sets: [TonalSourceSet]
    enum CodingKeys: String, CodingKey { case id, title, duration, level, targetArea, programId, sets }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.id(.id)
        title = c.text(.title) ?? "Tonal workout"
        minutes = LilacCore.minutes(c.number(.duration))
        (level, targetArea, programID) = (c.text(.level), c.text(.targetArea), c.text(.programId))
        sets = c.rows(.sets)
    }

    /// The workout in Lilac's simpler form: one number of sets and reps for each exercise.
    public struct Copy: Hashable, Sendable {
        public var exercises: [ExercisePick]
        /// Movements that aren't in the list Tonal gives Lilac, so they had to be left out.
        public var unknown: Int
        /// Timed exercises whose length Tonal didn't give.
        public var guessedTimes: Bool
    }

    /// Nil when there is nothing to copy: a class without sets, or only movements Lilac doesn't know.
    public func copy(movements: [TonalMovement]) -> Copy? {
        struct Key: Hashable { var block: Int, warm: Bool, group: Int?, movement: String }
        let known = Dictionary(movements.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var order: [Key] = [], rows: [Key: [TonalSourceSet]] = [:]
        // A drop set follows straight on from the set above it, so it isn't one more set.
        for s in sets where !s.dropSet {
            let key = Key(block: s.block, warm: s.warmUp, group: s.group, movement: s.movementID)
            if rows[key] == nil { order.append(key) }
            rows[key, default: []].append(s)
        }
        // Warm-ups become a group of their own ahead of the working sets.
        var blocks: [String: Int] = [:], picks: [ExercisePick] = []
        var guessed = false
        let blockOrder = order.map(\.block).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
        for block in blockOrder {
            for warm in [true, false] {
                for key in order where key.block == block && key.warm == warm {
                    guard let m = known[key.movement], let mine = rows[key] else { continue }
                    let amounts = mine.compactMap { m.countReps ? $0.reps : $0.seconds }.filter { $0 > 0 }
                    if !m.countReps, amounts.isEmpty { guessed = true }
                    let counts = Dictionary(grouping: amounts, by: { $0 }).mapValues(\.count)
                    let usual = amounts.max { a, b in counts[a]! == counts[b]! ? a > b : counts[a]! < counts[b]! }
                    let limits = m.countReps ? ExerciseLimits.reps : ExerciseLimits.seconds
                    let name = "\(block)|\(warm)"
                    let number = blocks[name] ?? blocks.count
                    blocks[name] = number
                    var pick = ExercisePick(movement: m, sets: min(ExerciseLimits.sets.upperBound, mine.count),
                                            amount: min(limits.upperBound, max(limits.lowerBound, usual ?? (m.countReps ? 10 : 30))), block: number)
                    let modes = Set(mine.map(\.mode))
                    if modes.count == 1, let mode = modes.first, mode != .standard { pick.mode = mode }
                    picks.append(pick)
                }
            }
        }
        guard !picks.isEmpty else { return nil }
        return Copy(exercises: picks.regrouped(), unknown: Set(sets.map(\.movementID)).count { known[$0] == nil }, guessedTimes: guessed)
    }

    /// A session with this workout exactly as it is on Tonal.
    public func activity(movements: [TonalMovement], programID: String? = nil) -> PlannedActivity {
        let exercises = copy(movements: movements)?.exercises ?? []
        return .tonals(id: id, title: title, minutes: minutes, exercises: exercises, area: targetArea, programID: programID)
    }
}

public extension PlannedActivity {
    /// Tonal's own workout: it keeps its id, so it is never sent, and counts as chosen by hand, so no draft replaces it.
    static func tonals(id: String, title: String, minutes: Int?, exercises: [ExercisePick], area: String? = nil, programID: String? = nil) -> PlannedActivity {
        var a = PlannedActivity(kind: .strength, minutes: min(180, max(5, minutes ?? 40)), name: title, programID: programID)
        let muscles = exercises.compactMap(\.muscles.first)
        a.target = muscles.isEmpty ? WorkoutTarget(muscles: WorkoutWish.read(area ?? "").muscles) : WorkoutTarget(muscles: muscles)
        var workout = TonalDraft(title: title, exercises: exercises, estimatedMinutes: minutes, tonalID: id)
        (workout.sourceID, workout.custom) = (id, true)
        a.workout = workout
        return a
    }

    /// A planned strength session nobody has put a workout on yet.
    var isOpenStrength: Bool {
        kind == .strength && status == .planned && workout?.custom != true && workout?.tonalID == nil && workout?.sending != true
    }
}

public extension DayRecord {
    /// Fills the day's open strength session, keeping its time, or adds one. Returns the session's id.
    @discardableResult
    mutating func fill(with new: PlannedActivity) -> UUID {
        guard let i = activities.firstIndex(where: \.isOpenStrength) else {
            activities.append(new)
            return new.id
        }
        var a = new
        (a.id, a.startMinute) = (activities[i].id, activities[i].startMinute)
        activities[i] = a
        return a.id
    }

    /// Puts one of Tonal's workouts on the day. Asking twice adds it once.
    mutating func fill(withTonals new: PlannedActivity) {
        guard !activities.contains(where: { $0.status == .planned && $0.workout?.tonalID == new.workout?.tonalID }) else { return }
        fill(with: new)
    }
}

// MARK: - Programs

public struct TonalProgram: Decodable, Hashable, Sendable, Identifiable {
    public struct Session: Decodable, Hashable, Sendable {
        public var workoutID: String
        public var number: Int?, week: Int?, day: Int?
        public var title: String?
        public var minutes: Int?
        enum CodingKeys: String, CodingKey { case workoutId, workoutNumber, workoutTitle, programWeek, programDay, duration }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            workoutID = try c.id(.workoutId)
            (number, week, day) = (c.whole(.workoutNumber), c.whole(.programWeek), c.whole(.programDay))
            title = c.text(.workoutTitle)
            minutes = LilacCore.minutes(c.number(.duration))
        }
    }
    /// A session and how many days after the start it falls.
    public struct Slot: Hashable, Sendable {
        public var offset: Int
        public var session: Session
        public var week: Int { offset / 7 + 1 }
    }

    public var id: String
    public var name: String
    public var about: String?
    public var level: String?
    public var weeks: Int?, workoutsPerWeek: Int?
    /// Which days of the week have a workout, when Tonal says so.
    public var cadence: [Bool]
    public var sessions: [Session]
    enum CodingKeys: String, CodingKey { case id, name, description, level, weeks, workoutsPerWeek, cadence, programWorkouts }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.id(.id)
        name = c.text(.name) ?? "Tonal program"
        (about, level) = (c.text(.description), c.text(.level))
        (weeks, workoutsPerWeek) = (c.whole(.weeks), c.whole(.workoutsPerWeek))
        cadence = (try? c.decodeIfPresent([Bool].self, forKey: .cadence)) ?? []
        sessions = c.rows(.programWorkouts)
    }

    /// Every session with its day. Weeks and days count from 1 unless Tonal uses a 0 anywhere. Sessions without a
    /// week or a day can't be placed and are left out, so a half-read program is visibly short, never wrong.
    public var slots: [Slot] {
        let dated = sessions.filter { s in (0...104).contains(s.week ?? -1) && (0...7).contains(s.day ?? -1) }
        let weekBase = dated.contains { $0.week == 0 } ? 0 : 1, dayBase = dated.contains { $0.day == 0 } ? 0 : 1
        // "Day 2" can mean the second training day rather than the second day of the week. The cadence tells.
        let training = cadence.count == 7 ? cadence.indices.filter { cadence[$0] } : []
        let days = Set(dated.map { $0.day! - dayBase })
        let ordinal = !training.isEmpty && !days.isSubset(of: training) && (days.max() ?? 0) < training.count
        return dated.map { s in
            let day = s.day! - dayBase
            return Slot(offset: (s.week! - weekBase) * 7 + min(6, ordinal ? training[day] : day), session: s)
        }
        .sorted { ($0.offset, $0.session.number ?? 0, $0.session.workoutID) < ($1.offset, $1.session.number ?? 0, $1.session.workoutID) }
    }

    /// The day it must have started for this workout to fall on `day`. Nil when it comes up more than once or not at all.
    public func start(of workoutID: String, on day: DayKey) -> DayKey? {
        let hits = slots.filter { $0.session.workoutID == workoutID }
        return hits.count == 1 ? day.adding(-hits[0].offset) : nil
    }

    /// The days that change when the program is followed from `start`. Its workouts take the place of an untouched
    /// strength session; anything the person planned stays beside them. Past days and sessions already placed are
    /// left alone, so following twice changes nothing.
    public func placed(from start: DayKey, today: DayKey, days: [DayKey: DayRecord], usual: UsualWeek,
                       details: [String: TonalWorkoutDetail] = [:], movements: [TonalMovement] = []) -> [DayRecord] {
        // Counted by workout, so one that was moved to another day isn't placed again.
        var already: [String: Int] = [:]
        for d in days.values where d.day >= start {
            for a in d.activities where a.programID == id { if let w = a.workout?.sourceID ?? a.workout?.tonalID { already[w, default: 0] += 1 } }
        }
        var out: [DayKey: DayRecord] = [:]
        for slot in slots {
            let s = slot.session, day = start.adding(slot.offset)
            if let n = already[s.workoutID], n > 0 { already[s.workoutID] = n - 1; continue }
            var record = out[day] ?? days[day] ?? usual.makeDay(day)
            guard day >= today, !record.closed else { continue }
            var a = details[s.workoutID].map { $0.activity(movements: movements, programID: id) }
                ?? .tonals(id: s.workoutID, title: s.title ?? "\(name), workout \(s.number ?? 1)", minutes: s.minutes, exercises: [], programID: id)
            if let title = s.title {
                a.name = title
                a.workout?.title = title
            }
            if let m = s.minutes { a.minutes = min(180, max(5, m)) }
            if record.canReplaceActivities(usual: usual) { record.fill(with: a) } else { record.activities.append(a) }
            out[day] = record
        }
        return out.values.sorted { $0.day < $1.day }
    }

    /// The days that change when it is no longer followed: its sessions still ahead come off, and a day left with
    /// nothing but its other usual activities gets its usual strength session back.
    public static func removed(_ id: String, today: DayKey, days: [DayKey: DayRecord], usual: UsualWeek) -> [DayRecord] {
        days.values.filter { $0.day >= today && !$0.closed }.compactMap { old in
            var d = old
            d.activities.removeAll { $0.programID == id && $0.status == .planned && $0.workout?.isTonals == true }
            guard d != old else { return nil }
            let mine = usual.activities(on: d.day.weekday)
            if d.activities.map(\.plan) == mine.filter({ $0.kind != .strength }).map(\.plan) {
                // Only the strength sessions come back. The rest stays as it is, with what was ticked off.
                var left = d.activities
                d.activities = usual.makeDay(d.day).activities.compactMap { a in
                    guard a.kind == .strength else { return left.removeFirst() }
                    var a = a
                    if old.activities.contains(where: { $0.id == a.id && $0.programID != id }) { a.id = UUID() }
                    return a
                }
            }
            return d
        }
        .sorted { $0.day < $1.day }
    }
}
