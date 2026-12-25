import Foundation

// MARK: - What a session is for

public enum Muscle {
    /// Tonal's own muscle group names, top to bottom.
    public static let all = upper + core + lower
    static let upper = ["Chest", "Back", "Shoulders", "Biceps", "Triceps", "Forearms"]
    static let core = ["Abs", "Obliques"]
    static let lower = ["Quads", "Glutes", "Hamstrings", "Calves"]

    /// "Chest + Back", "Upper body", "Lower + Core" or "Chest, Biceps + 3 more".
    public static func title(_ muscles: [String]) -> String {
        let set = Set(muscles)
        if set.isEmpty { return "Strength" }
        if set.count <= 3 { return muscles.joined(separator: " + ") }
        if set.isSubset(of: upper) { return "Upper body" }
        if set.isSubset(of: lower) { return "Lower body" }
        if set.isSubset(of: lower + core), set.intersection(lower).count >= 2 { return "Lower + Core" }
        if set.isSuperset(of: all) { return "Full body" }
        return "\(muscles[0]), \(muscles[1]) + \(muscles.count - 2) more"
    }
}

/// How an automatic draft is laid out. The numbers follow the intensity table in `src/system-prompt.ts`.
public enum WorkoutStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case balanced, strength, hypertrophy, endurance, circuit
    public var id: String { rawValue }

    /// A style from newer data reads as the usual one.
    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .balanced
    }

    public var name: String {
        switch self {
        case .balanced: "Balanced"
        case .strength: "Strength"
        case .hypertrophy: "Muscle growth"
        case .endurance: "Endurance"
        case .circuit: "Circuit"
        }
    }
    public var sets: Int { self == .strength || self == .hypertrophy ? 4 : 3 }
    public var reps: Int {
        switch self {
        case .strength: 6
        case .balanced, .hypertrophy: 10
        case .endurance, .circuit: 15
        }
    }
    public var seconds: Int { self == .endurance ? 45 : 30 }
    /// Exercises done back to back before the next round.
    public var groupSize: Int {
        switch self {
        case .strength: 1
        case .balanced, .hypertrophy, .endurance: 2
        case .circuit: 4
        }
    }
    /// A rough guide for how many exercises to pick. Tonal's own estimate is what the screen shows.
    var minutesPerExercise: Double {
        switch self {
        case .strength: 8
        case .hypertrophy: 6.5
        case .balanced, .endurance: 5
        case .circuit: 4
        }
    }
    public var detail: String {
        let layout = groupSize == 1 ? "one exercise at a time" : groupSize == 2 ? "in pairs" : "in rounds of up to \(groupSize)"
        return "\(sets) sets of \(reps), \(layout)"
    }
}

/// The muscles and style a strength session is built around: a preset focus or any mix.
public struct WorkoutTarget: Hashable, Sendable {
    public private(set) var focus: Focus?
    public private(set) var muscles: [String]
    public var style: WorkoutStyle

    public init(_ focus: Focus, style: WorkoutStyle = .balanced) {
        self.focus = focus
        muscles = focus.muscles
        self.style = style
    }

    /// A mix that equals a preset becomes that preset. No muscles at all means full body.
    public init(muscles: [String], style: WorkoutStyle = .balanced) {
        let known = Muscle.all.filter(muscles.contains)
        focus = known.isEmpty ? .fullBody : Focus.allCases.first { Set($0.muscles) == Set(known) }
        self.muscles = focus?.muscles ?? known
        self.style = style
    }

    public var title: String { focus?.name ?? Muscle.title(muscles) }

    /// Adds or takes out one muscle. The last one stays.
    public mutating func toggle(_ muscle: String) {
        let next = muscles.contains(muscle) ? muscles.filter { $0 != muscle } : muscles + [muscle]
        if !next.isEmpty { self = WorkoutTarget(muscles: next, style: style) }
    }
}

// MARK: - One exercise

/// How Tonal loads an exercise. One at a time: nothing shows that Tonal takes two together.
/// Drop sets are left out: on Tonal they are a set type of their own, and how to send one isn't known.
public enum SetMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case standard, warmUp, eccentric, chains, burnout, spotter
    public var id: String { rawValue }

    /// A mode from newer data reads as a plain set.
    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .standard
    }

    public var name: String {
        switch self {
        case .standard: "Normal"
        case .warmUp: "Warm-up"
        case .eccentric: "Eccentric"
        case .chains: "Chains"
        case .burnout: "Burnout"
        case .spotter: "Spotter"
        }
    }
    /// Everything but a warm-up changes the cable's weight, so it needs the cables.
    public var needsMachine: Bool { self != .standard && self != .warmUp }
}

public enum ExerciseLimits {
    public static let sets = 1...10
    public static let reps = 1...30
    public static let seconds = 10...300
}

public extension ExercisePick {
    var setMode: SetMode { mode ?? .standard }

    /// "3 × 10" or "3 × 30 s"
    var prescription: String { countReps ? "\(sets) × \(amount)" : "\(sets) × \(amount) s" }

    /// Switches between reps and seconds with a sensible amount for the new unit.
    mutating func setCountsReps(_ reps: Bool) {
        guard reps != countReps else { return }
        countReps = reps
        amount = reps ? 10 : 30
    }
}

// MARK: - Editing the list

/// Exercises sharing a block sit next to each other and alternate: two make a superset, more make a circuit.
public extension [ExercisePick] {
    /// Brings each block's exercises together, in the order Tonal would run them, and renumbers.
    func regrouped() -> [ExercisePick] {
        var order: [Int] = []
        for e in self where !order.contains(e.block) { order.append(e.block) }
        return order.enumerated().flatMap { n, block in
            filter { $0.block == block }.map { var e = $0; e.block = n; return e }
        }
    }

    private var freeBlock: Int { (map(\.block).max() ?? -1) + 1 }

    mutating func add(_ movement: TonalMovement, style: WorkoutStyle = .balanced) {
        append(ExercisePick(movement: movement, sets: style.sets, amount: movement.countReps ? style.reps : style.seconds, block: freeBlock))
    }

    /// Moves one exercise to `index` in the finished list. Landing inside a group joins it, landing clear of its own group leaves it.
    mutating func move(_ id: UUID, to index: Int) {
        guard let from = firstIndex(where: { $0.id == id }) else { return }
        var e = remove(at: from)
        let to = Swift.min(Swift.max(0, index), count)
        let above = to > 0 ? self[to - 1].block : nil, below = to < count ? self[to].block : nil
        if let above, above == below { e.block = above } else if above != e.block, below != e.block { e.block = freeBlock }
        insert(e, at: to)
        self = regrouped()
    }

    /// Joins this exercise's group to the one above it.
    mutating func joinAbove(_ id: UUID) {
        guard let i = firstIndex(where: { $0.id == id }), let start = firstIndex(where: { $0.block == self[i].block }), start > 0 else { return }
        let mine = self[i].block, above = self[start - 1].block
        for j in indices where self[j].block == mine { self[j].block = above }
        self = regrouped()
    }

    /// Takes one exercise out of its group and puts it right after, or before if it was first.
    mutating func leaveGroup(_ id: UUID) {
        guard let i = firstIndex(where: { $0.id == id }), isGrouped(id) else { return }
        let block = self[i].block
        let wasFirst = i == firstIndex(where: { $0.block == block })
        var e = remove(at: i)
        e.block = freeBlock
        let at = wasFirst ? i : (lastIndex(where: { $0.block == block }) ?? i - 1) + 1
        insert(e, at: at)
        self = regrouped()
    }

    func isGrouped(_ id: UUID) -> Bool {
        guard let e = first(where: { $0.id == id }) else { return false }
        return count { $0.block == e.block } > 1
    }

    func startsGroup(_ id: UUID) -> Bool {
        guard let i = firstIndex(where: { $0.id == id }) else { return false }
        return i == firstIndex(where: { $0.block == self[i].block })
    }

    /// "Superset A", "Circuit B" for every exercise in a group. Single exercises have no entry.
    var groupNames: [UUID: String] {
        var out: [UUID: String] = [:]
        var letter = 0
        for e in self where startsGroup(e.id) && isGrouped(e.id) {
            let group = filter { $0.block == e.block }
            let mark = letter < 26 ? String(UnicodeScalar(UInt8(65 + letter))) : "\(letter + 1)"
            for e in group { out[e.id] = "\(group.count == 2 ? "Superset" : "Circuit") \(mark)" }
            letter += 1
        }
        return out
    }
}

// MARK: - Finding movements

public extension [TonalMovement] {
    /// Every word typed must appear in the name or a muscle. Movements Tonal has retired are left out.
    func matching(_ text: String, muscle: String? = nil, cablesOnly: Bool = false) -> [TonalMovement] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        return filter { m in
            m.active && (!cablesOnly || m.onMachine) && (muscle.map(m.hits) ?? true)
                && words.allSatisfy { w in m.name.localizedCaseInsensitiveContains(w) || m.muscleGroups.contains { $0.localizedCaseInsensitiveContains(w) } }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Saved workouts

public struct SavedWorkout: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var minutes: Int
    public var exercises: [ExercisePick]

    public init(id: UUID = UUID(), name: String, minutes: Int, exercises: [ExercisePick]) {
        self.id = id
        self.name = name
        self.minutes = minutes
        self.exercises = exercises
    }

    public var target: WorkoutTarget { WorkoutTarget(muscles: exercises.compactMap(\.muscles.first)) }

    public func copy(among all: [SavedWorkout]) -> SavedWorkout {
        SavedWorkout(name: FreeName.pick(name, taken: Set(all.map(\.name))), minutes: minutes, exercises: exercises)
    }
}

public enum FreeName {
    /// The name itself, or the first of "name (2)", "name (3)" that nothing else uses.
    public static func pick(_ base: String, taken: Set<String>) -> String {
        let used = Set(taken.map { $0.lowercased() })
        guard used.contains(base.lowercased()) else { return base }
        return (2...).lazy.map { "\(base) (\($0))" }.first { !used.contains($0.lowercased()) }!
    }
}

/// What the workout editor hands back.
public struct WorkoutEdit: Hashable, Sendable {
    public var name: String
    public var target: WorkoutTarget
    public var minutes: Int
    public var exercises: [ExercisePick]
    /// The Tonal workout this is a copy of.
    public var sourceID: String?

    public init(name: String = "", target: WorkoutTarget, minutes: Int, exercises: [ExercisePick], sourceID: String? = nil) {
        self.sourceID = sourceID
        self.name = name
        self.target = target
        self.minutes = minutes
        self.exercises = exercises
    }

    public init(_ saved: SavedWorkout) {
        self.init(name: saved.name, target: saved.target, minutes: saved.minutes, exercises: saved.exercises)
    }
}

public extension PlannedActivity {
    var target: WorkoutTarget {
        get {
            if let muscles, !muscles.isEmpty { return WorkoutTarget(muscles: muscles, style: style ?? .balanced) }
            return WorkoutTarget(focus ?? .fullBody, style: style ?? .balanced)
        }
        set {
            focus = newValue.focus
            muscles = newValue.focus == nil ? newValue.muscles : nil
            style = newValue.style == .balanced ? nil : newValue.style
        }
    }

    /// Waiting to hear whether Tonal made it: changing it now could leave two workouts there.
    var isUnsettled: Bool { workout?.sending == true }

    /// Puts a hand-made workout on this session. Refused while a send is unsettled. A workout already on Tonal
    /// keeps its link unless its exercises changed; then it is a new workout that hasn't been sent.
    @discardableResult
    mutating func apply(_ edit: WorkoutEdit) -> Bool {
        guard !isUnsettled, !edit.exercises.isEmpty else { return false }
        let trimmed = edit.name.trimmingCharacters(in: .whitespacesAndNewlines)
        name = trimmed.isEmpty ? nil : trimmed
        target = edit.target
        minutes = edit.minutes
        let exercises = edit.exercises.regrouped()
        if workout?.exercises.regrouped() == exercises {
            workout?.custom = true
        } else {
            // An edited copy remembers where it came from. A different workout put in its place doesn't.
            let source = edit.sourceID ?? workout.flatMap { old in
                Set(old.exercises.map(\.id)).isDisjoint(with: exercises.map(\.id)) ? nil : old.sourceID
            }
            workout = TonalDraft(title: title, exercises: exercises)
            workout?.custom = true
            workout?.sourceID = source
        }
        return true
    }

    /// The same, for a draft that was still only on screen. Everything else about the session, such as being done, stays.
    @discardableResult
    mutating func apply(_ edit: WorkoutEdit, drafted: TonalDraft?) -> Bool {
        var copy = self
        copy.workout = workout ?? drafted
        guard copy.apply(edit) else { return false }
        self = copy
        return true
    }

    /// Carries over a change made on the day's screen. An automatic workout no longer fits a new plan; a hand-made one stays.
    func changed(to new: PlannedActivity) -> PlannedActivity {
        var new = new
        if new.kind != kind || (new.workout?.custom != true && (new.target != target || new.minutes != minutes)) { new.workout = nil }
        return new
    }
}
