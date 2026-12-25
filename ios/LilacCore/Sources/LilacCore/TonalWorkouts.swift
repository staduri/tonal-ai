import Foundation

public struct TonalMovement: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var muscleGroups: [String]
    public var onMachine: Bool
    public var countReps: Bool
    public var skillLevel: Int
    public var active: Bool

    public init(id: String, name: String, muscleGroups: [String], onMachine: Bool = true, countReps: Bool = true,
                skillLevel: Int = 1, active: Bool = true) {
        self.id = id
        self.name = name
        self.muscleGroups = muscleGroups
        self.onMachine = onMachine
        self.countReps = countReps
        self.skillLevel = skillLevel
        self.active = active
    }

    enum CodingKeys: String, CodingKey { case id, name, muscleGroups, onMachine, countReps, skillLevel, active }

    // Unofficial API: only id and name are required, the rest degrade to safe defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        muscleGroups = (try? c.decodeIfPresent([String].self, forKey: .muscleGroups)) ?? []
        onMachine = (try? c.decodeIfPresent(Bool.self, forKey: .onMachine)) ?? false
        countReps = (try? c.decodeIfPresent(Bool.self, forKey: .countReps)) ?? true
        skillLevel = (try? c.decodeIfPresent(Int.self, forKey: .skillLevel)) ?? 1
        active = (try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? true
    }
}

public struct ExercisePick: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var movementID: String
    public var name: String
    public var muscles: [String]
    public var sets: Int
    /// Reps, or seconds for timed movements.
    public var amount: Int
    public var countReps: Bool
    /// Exercises sharing a block alternate as a superset.
    public var block: Int
    public var mode: SetMode?

    public init(id: UUID = UUID(), movement: TonalMovement, sets: Int, amount: Int, block: Int) {
        self.id = id
        self.movementID = movement.id
        self.name = movement.name
        self.muscles = movement.muscleGroups
        self.sets = sets
        self.amount = amount
        self.countReps = movement.countReps
        self.block = block
    }
}

public struct TonalDraft: Codable, Hashable, Sendable {
    public var title: String
    public var exercises: [ExercisePick]
    public var estimatedMinutes: Int?
    /// Set once the workout exists on Tonal.
    public var tonalID: String?
    /// Set before asking Tonal to create it and cleared by the answer. Still set means the answer was lost.
    public var sending: Bool?
    /// Put together by hand, so no automatic draft may replace it.
    public var custom: Bool?
    /// The Tonal workout this one was copied from.
    public var sourceID: String?

    public init(title: String, exercises: [ExercisePick], estimatedMinutes: Int? = nil, tonalID: String? = nil) {
        self.title = title
        self.exercises = exercises
        self.estimatedMinutes = estimatedMinutes
        self.tonalID = tonalID
    }

    public var totalSets: Int { exercises.map(\.sets).reduce(0, +) }

    /// One of Tonal's own workouts, placed as it is. Its link never changes and it is never sent.
    public var isTonals: Bool { tonalID != nil && tonalID == sourceID }

    /// The same workout without its link to Tonal. Tonal's own workouts keep theirs: the link is the workout.
    public var unsent: TonalDraft {
        if isTonals { return self }
        var copy = self
        (copy.tonalID, copy.sending) = (nil, nil)
        return copy
    }
}

/// Wire format for `/user-workouts` and `/user-workouts/estimate`.
public struct TonalSet: Codable, Hashable, Sendable {
    public var movementId: String
    public var blockNumber: Int
    public var setGroup: Int
    public var blockStart: Bool
    public var repetition: Int
    public var repetitionTotal: Int
    public var round: Int
    public var prescribedReps: Int?
    public var prescribedDuration: Int?
    public var warmUp = false
    public var weightPercentage = 0
    public var dropSet = false
    public var burnout = false
    public var spotter = false
    public var eccentric = false
    public var chains = false
    public var flex = false
    public var description = ""
}

public enum TonalWorkoutBuilder {
    /// Same expansion as `src/tonal/convert.ts`: blocks in order, one round at a time. Every round has a
    /// block start, even once the first exercise has run out of sets.
    public static func sets(for exercises: [ExercisePick]) -> [TonalSet] {
        var order: [Int] = []
        for e in exercises where !order.contains(e.block) { order.append(e.block) }
        var out: [TonalSet] = []
        for (number, block) in order.enumerated() {
            let group = exercises.filter { $0.block == block }
            for round in 1...max(1, group.map(\.sets).max() ?? 1) {
                var opensRound = true
                for (index, e) in group.enumerated() where round <= e.sets {
                    defer { opensRound = false }
                    var set = TonalSet(
                        movementId: e.movementID, blockNumber: number, setGroup: index, blockStart: opensRound,
                        repetition: round, repetitionTotal: e.sets, round: round,
                        prescribedReps: e.countReps ? e.amount : nil,
                        prescribedDuration: e.countReps ? nil : e.amount)
                    set.warmUp = e.setMode == .warmUp
                    set.eccentric = e.setMode == .eccentric
                    set.chains = e.setMode == .chains
                    set.burnout = e.setMode == .burnout
                    set.spotter = e.setMode == .spotter
                    out.append(set)
                }
            }
        }
        return out
    }

    public static func candidates(for target: WorkoutTarget, movements: [TonalMovement]) -> [TonalMovement] {
        movements.filter { m in
            m.active && m.onMachine && m.skillLevel <= 2 && !m.muscleGroups.isEmpty
                && target.muscles.contains(where: { m.hits($0) })
        }
    }

    /// Exercises that roughly fit in the time, with rest.
    public static func exerciseCount(minutes: Int, style: WorkoutStyle = .balanced) -> Int {
        min(10, max(3, Int((Double(minutes) / style.minutesPerExercise).rounded())))
    }

    /// Rule-based workout, used when DeepSeek can't be reached or when its answer is unusable.
    /// `seed` changes the picks from week to week while staying repeatable. `pool` replaces the usual choice of movements.
    public static func build(_ target: WorkoutTarget, minutes: Int, movements: [TonalMovement], seed: Int,
                             recent: Set<String> = [], light: Bool = false, pool: [TonalMovement]? = nil) -> TonalDraft? {
        let pool = pool ?? candidates(for: target, movements: movements)
        guard !pool.isEmpty else { return nil }
        let wanted = exerciseCount(minutes: light ? minutes * 3 / 4 : minutes, style: target.style)
        var chosen: [TonalMovement] = []
        var turn = 0
        var misses = 0
        while chosen.count < wanted, misses < target.muscles.count {
            let muscle = target.muscles[turn % target.muscles.count]
            turn += 1
            let options = pool
                .filter { m in m.hits(muscle) && !chosen.contains(where: { $0.id == m.id }) }
                .sorted { a, b in
                    let ra = rank(a, muscle, recent, seed), rb = rank(b, muscle, recent, seed)
                    return ra == rb ? a.id < b.id : ra < rb
                }
            if let pick = options.first {
                chosen.append(pick)
                misses = 0
            } else {
                misses += 1
            }
        }
        let style = target.style
        let picks = chosen.enumerated().map { i, m in
            ExercisePick(movement: m, sets: light ? 2 : style.sets, amount: m.countReps ? (light ? max(12, style.reps) : style.reps) : style.seconds,
                         block: i / style.groupSize)
        }
        return TonalDraft(title: light ? "\(target.title) (light)" : target.title, exercises: picks)
    }

    private static func rank(_ m: TonalMovement, _ muscle: String, _ recent: Set<String>, _ seed: Int) -> Int {
        let primary = m.muscleGroups.first.map { $0.lowercased() == muscle.lowercased() } ?? false
        var hash = UInt64(truncatingIfNeeded: seed) &+ 14_695_981_039_346_656_037
        for byte in m.id.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return (primary ? 0 : 10_000) + (recent.contains(m.id) ? 5_000 : 0) + Int(hash % 1_000)
    }
}

extension TonalMovement {
    func hits(_ muscle: String) -> Bool {
        muscleGroups.contains { $0.caseInsensitiveCompare(muscle) == .orderedSame }
    }
}

public extension TonalDraft {
    /// The title to send this with. Nil when Tonal's own titles couldn't be read: a repeated title would later
    /// be taken for the older workout. An unsettled one keeps the title it was first sent with.
    func sendTitle(_ name: String, taken: Set<String>?) -> String? {
        sending == true ? title : taken.map { FreeName.pick(name, taken: $0) }
    }
}
