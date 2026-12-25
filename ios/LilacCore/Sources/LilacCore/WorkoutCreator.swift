import Foundation

/// What to train with.
public enum WorkoutEquipment: String, Codable, CaseIterable, Sendable, Identifiable {
    case cables, any, floor
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .cables: "Tonal's cables"
        case .any: "Cables and floor"
        case .floor: "Floor only"
        }
    }
    func allows(_ m: TonalMovement) -> Bool { self == .any || m.onMachine == (self == .cables) }
}

/// What someone asked for: their words, and the choices read from them that they can then change.
public struct WorkoutWish: Codable, Hashable, Sendable {
    public var text: String
    public var minutes: Int
    public var muscles: [String]
    public var style: WorkoutStyle
    public var light: Bool
    public var equipment: WorkoutEquipment
    /// Muscles to stay away from.
    public var avoid: [String]

    public init(text: String = "", minutes: Int = 40, muscles: [String] = [], style: WorkoutStyle = .balanced, light: Bool = false,
                equipment: WorkoutEquipment = .cables, avoid: [String] = []) {
        self.text = text
        self.minutes = minutes
        self.muscles = muscles
        self.style = style
        self.light = light
        self.equipment = equipment
        self.avoid = avoid
    }

    /// No muscles means full body, without the ones to avoid.
    public var target: WorkoutTarget {
        get {
            let wanted = (muscles.isEmpty ? Focus.fullBody.muscles : muscles).filter { !avoid.contains($0) }
            return WorkoutTarget(muscles: wanted.isEmpty ? Muscle.all.filter { !avoid.contains($0) } : wanted, style: style)
        }
        set {
            (muscles, style) = (newValue.muscles, newValue.style)
            avoid.removeAll(where: newValue.muscles.contains)
        }
    }

    /// Movements that fit, a fair share for each muscle, at most `limit`. "Avoid" goes by a movement's main muscle:
    /// nearly every press also uses the shoulders.
    public func pool(_ movements: [TonalMovement], limit: Int = 140) -> [TonalMovement] {
        let target = target
        var shares = target.muscles.map { muscle in
            movements.filter { m in
                m.active && m.skillLevel <= 2 && equipment.allows(m) && !avoid.contains { m.leads($0) } && m.hits(muscle)
            }
            .sorted { ($0.leads(muscle) ? 0 : 1, $0.name, $0.id) < ($1.leads(muscle) ? 0 : 1, $1.name, $1.id) }[...]
        }
        var out: [TonalMovement] = [], seen = Set<String>()
        while out.count < limit, shares.contains(where: { !$0.isEmpty }) {
            for i in shares.indices where out.count < limit {
                if let m = shares[i].popFirst(), seen.insert(m.id).inserted { out.append(m) }
            }
        }
        return out
    }

    // MARK: Reading words

    private static let groups: [String: [String]] = {
        let legs = ["Quads", "Glutes", "Hamstrings", "Calves"], core = ["Abs", "Obliques"]
        let upper = ["Chest", "Back", "Shoulders", "Biceps", "Triceps"]
        var out: [String: [String]] = [:]
        for (words, muscles) in [
            (["chest", "pec", "pecs"], ["Chest"]), (["back", "lats", "lat"], ["Back"]), (["shoulder", "shoulders", "delts"], ["Shoulders"]),
            (["bicep", "biceps"], ["Biceps"]), (["tricep", "triceps"], ["Triceps"]), (["arm", "arms"], ["Biceps", "Triceps"]),
            (["forearm", "forearms", "grip"], ["Forearms"]), (["ab", "abs", "core", "stomach"], core), (["oblique", "obliques"], ["Obliques"]),
            (["leg", "legs", "lower"], legs), (["quad", "quads"], ["Quads"]), (["glute", "glutes", "butt", "bum"], ["Glutes"]),
            (["hamstring", "hamstrings"], ["Hamstrings"]), (["calf", "calves"], ["Calves"]), (["upper"], upper),
            (["push"], ["Chest", "Shoulders", "Triceps"]), (["pull"], ["Back", "Biceps"]), (["full", "whole"], Focus.fullBody.muscles),
        ] { for w in words { out[w] = muscles } }
        return out
    }()
    private static let no: Set = ["no", "without", "skip", "avoid", "not", "less", "fewer"]
    /// Words that may stand between "no" and the muscle it is about.
    private static let filler: Set = ["too", "much", "any", "heavy", "on", "my", "the", "of", "work", "or", "and", "body"]

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "back to back", with: " ").replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: ",", with: " , ").replacingOccurrences(of: ".", with: " , ")
            .split { !($0.isLetter || $0.isNumber || $0 == ",") }.map(String.init)
    }

    /// Reads length, muscles, style and equipment out of plain words, on the phone. Whatever isn't said keeps its default.
    public static func read(_ text: String) -> WorkoutWish {
        let words = words(text)
        var wish = WorkoutWish(text: text)
        var wanted: [String] = []
        var negated = false
        for w in words {
            if no.contains(w) { negated = true; continue }
            if let found = groups[w] {
                if negated { wish.avoid += found } else { wanted += found }
            } else if !filler.contains(w) {
                negated = false
            }
        }
        wish.avoid += sore(words)
        wish.avoid = Muscle.all.filter(wish.avoid.contains)
        wish.muscles = Muscle.all.filter { wanted.contains($0) && !wish.avoid.contains($0) }
        let has = { (options: [String]) in !Set(options).isDisjoint(with: words) }
        let joined = words.joined(separator: " ")
        let without = { (things: [String]) in things.contains { t in ["no", "without", "skip"].contains { "\(joined) ".contains("\($0) \(t) ") } } }
        if has(["circuit", "circuits", "hiit", "cardio"]), !without(["cardio", "circuit", "circuits", "hiit"]) { wish.style = .circuit }
        else if has(["heavy", "heavier", "strength", "strong", "stronger"]), !joined.contains("not too heavy"), !without(["heavy"]) { wish.style = .strength }
        else if has(["hypertrophy", "bigger", "growth"]) { wish.style = .hypertrophy }
        else if has(["endurance"]) { wish.style = .endurance }
        wish.light = has(["easy", "light", "lighter", "gentle", "recovery", "tired"])
        if has(["bodyweight"]) || without(["cables", "cable", "machine", "equipment", "weights"]) { wish.equipment = .floor }
        else if has(["mat"]) && !without(["mat"]) || joined.contains("and floor") { wish.equipment = .any }
        if let m = minutes(words) { wish.minutes = m }
        return wish
    }

    private static let hurtStarts = ["pain", "hurt", "injur", "sprain", "tendon", "tendin", "hernia", "surger", "rehab", "physio", "ache", "aching", "arthrit"]
    private static let hurtWords: Set = ["sore", "torn", "tore", "strained", "slipped", "sciatica", "stiff", "bad", "dodgy", "pulled", "tweaked"]
    private static func hurts(_ w: String) -> Bool { hurtWords.contains(w) || hurtStarts.contains { w.hasPrefix($0) } }

    /// Muscles said to hurt, before the word ("my shoulder is a bit sore") or after it ("pain in my left shoulder").
    private static func sore(_ words: [String]) -> [String] {
        let before: Set = ["is", "are", "feels", "feel", "feeling", "still", "really", "very", "so", "a", "bit", "little", "quite", "pretty", "kinda", "has", "have", "been", "was", "got", "too"]
        let after: Set = ["in", "my", "the", "a", "left", "right", "lower", "upper", "both", "around", "from", "to", "with", "on", "of", "and"]
        var out: [String] = []
        for i in words.indices where hurts(words[i]) {
            var j = i - 1, seen = false
            // "Back and shoulders are sore" is about both.
            while j >= 0 {
                if let found = groups[words[j]], !seen || words[j + 1] == "and" || words[j + 1] == "or" { (out, seen) = (out + found, true) }
                else if seen ? words[j] != "and" && words[j] != "or" && words[j] != "my" : !before.contains(words[j]) { break }
                j -= 1
            }
            if seen { continue }
            j = i + 1
            while j < words.count {
                if let found = groups[words[j]], !after.contains(words[j]) || j + 1 >= words.count || groups[words[j + 1]] == nil { (out, seen) = (out + found, true) }
                else if !after.contains(words[j]) && !hurts(words[j]) { break }
                j += 1
            }
        }
        return out
    }

    private static func minutes(_ words: [String]) -> Int? {
        var found: Int?
        for (i, w) in words.enumerated() {
            let next = i + 1 < words.count ? words[i + 1] : ""
            // "30 min" and "30min"
            let digits = String(w.prefix(while: \.isNumber)), unit = digits.count == w.count ? next : String(w.dropFirst(digits.count))
            if let n = Int(digits), n > 0, n <= 600 {
                if ["min", "mins", "minute", "minutes", "m"].contains(unit) { found = n }
                if ["h", "hr", "hrs", "hour", "hours"].contains(unit), n <= 3 { found = n * 60 }
            }
            if found == nil, w == "hour" {
                let half = i > 0 && words[i - 1] == "half" || i > 1 && words[i - 1] == "an" && words[i - 2] == "half"
                found = half ? 30 : words.dropFirst(i + 1).prefix(3).joined(separator: " ") == "and a half" ? 90 : 60
            }
        }
        if found == nil, words.contains("quick") || words.contains("short") { found = 20 }
        return found.map { min(180, max(10, Int((Double($0) / 5).rounded()) * 5)) }
    }

    /// Lilac says so when someone brings up pain or an injury, because it can't judge that.
    public static func mentionsPain(_ text: String) -> Bool {
        let words = words(text)
        let joints: Set = ["knee", "knees", "back", "shoulder", "shoulders", "hip", "hips", "wrist", "elbow", "neck", "ankle"]
        if words.contains(where: { w in hurtStarts.contains { w.hasPrefix($0) } || ["torn", "strained", "slipped", "sciatica"].contains(w) }) { return true }
        if zip(words, words.dropFirst()).contains(where: { a, b in ["bad", "dodgy", "sore"].contains(a) && joints.contains(b) }) { return true }
        // "My shoulder is a bit sore"
        return words.indices.contains { i in
            joints.contains(words[i]) && words[(i + 1)...].prefix(5).prefix { $0 != "," }.contains { ["sore", "bad", "dodgy", "stiff"].contains($0) }
        }
    }
    public static let painNote = "Lilac can't judge what's safe for an injury."
}

extension TonalMovement {
    /// Its main muscle is this one.
    func leads(_ muscle: String) -> Bool { muscleGroups.first?.caseInsensitiveCompare(muscle) == .orderedSame }
}

public struct WorkoutOption: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var exercises: [ExercisePick]
    public init(id: UUID = UUID(), title: String, exercises: [ExercisePick]) {
        self.id = id
        self.title = title
        self.exercises = exercises
    }
    /// Main muscles in the order they first come up.
    public var muscles: [String] { exercises.compactMap(\.muscles.first).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
}

// MARK: - Without AI

public enum CreatorRules {
    /// Up to three workouts that differ from each other and from `recent`.
    public static func options(_ wish: WorkoutWish, movements: [TonalMovement], recent: Set<String> = [], seed: Int, count: Int = 3) -> [WorkoutOption] {
        let pool = wish.pool(movements, limit: .max)
        // A chosen style stays. Without one, three layouts make a real choice.
        let styles: [WorkoutStyle] = wish.style == .balanced && !wish.light ? [.balanced, .strength, .circuit] : [wish.style, wish.style, wish.style]
        var used = recent, out: [WorkoutOption] = []
        for (n, style) in styles.enumerated() where out.count < count {
            var target = wish.target
            target.style = style
            guard let d = TonalWorkoutBuilder.build(target, minutes: wish.minutes, movements: movements, seed: seed + n * 7, recent: used, light: wish.light, pool: pool),
                  !out.contains(where: { Set($0.exercises.map(\.movementID)) == Set(d.exercises.map(\.movementID)) && $0.exercises.first?.sets == d.exercises.first?.sets }) else { continue }
            used.formUnion(d.exercises.map(\.movementID))
            let title = wish.target.title + (style != wish.style ? ", \(style.name.lowercased())" : "")
            out.append(WorkoutOption(title: FreeName.pick(title, taken: Set(out.map(\.title))), exercises: d.exercises))
        }
        return out
    }

    /// Other movements for the same main muscle, the same kind of count first.
    public static func alternatives(for e: ExercisePick, in all: [ExercisePick], movements: [TonalMovement]) -> [TonalMovement] {
        let used = Set(all.map(\.movementID))
        guard let muscle = e.muscles.first else { return [] }
        let onMachine = movements.first { $0.id == e.movementID }?.onMachine
        return movements.filter { $0.active && $0.leads(muscle) && !used.contains($0.id) }
            .sorted { a, b in
                let ra = (a.onMachine == onMachine ? 0 : 1, a.countReps == e.countReps ? 0 : 1, a.name), rb = (b.onMachine == onMachine ? 0 : 1, b.countReps == e.countReps ? 0 : 1, b.name)
                return ra < rb
            }
    }

    /// The changes Lilac understands by itself: less or no of a muscle, more of one, shorter, longer, easier, harder.
    /// Nil when the words ask for something else or nothing would change.
    public static func revise(_ current: [ExercisePick], _ text: String, pool: [TonalMovement]) -> [ExercisePick]? {
        let words = Set(WorkoutWish.words(text)), read = WorkoutWish.read(text)
        let has = { (options: [String]) in !words.isDisjoint(with: options) }
        var out = current
        func leads(_ e: ExercisePick, _ muscles: [String]) -> Bool { e.muscles.first.map { m in muscles.contains { $0.caseInsensitiveCompare(m) == .orderedSame } } ?? false }
        func spare(for muscles: [String]) -> TonalMovement? {
            pool.first { m in muscles.contains { m.leads($0) } && !read.avoid.contains { m.leads($0) } && !out.contains { $0.movementID == m.id } }
        }
        /// Sets and reps like the rest of the workout.
        func add(_ m: TonalMovement) {
            out.add(m)
            if let like = current.first(where: { $0.countReps == m.countReps }) { (out[out.count - 1].sets, out[out.count - 1].amount) = (like.sets, like.amount) }
        }
        if !read.avoid.isEmpty {
            let others = current.compactMap(\.muscles.first).filter { !read.avoid.contains($0) }
            let hit = out.filter { leads($0, read.avoid) }
            for e in has(["less", "fewer"]) ? hit.suffix(1) : hit[...] {
                guard let i = out.firstIndex(where: { $0.id == e.id }) else { continue }
                if let m = spare(for: others) { out[i].become(m) } else if out.count > 1 { out.remove(at: i) }
            }
        }
        if !read.muscles.isEmpty, has(["more", "add", "extra"]), out.count < 12, let m = spare(for: read.muscles) { add(m) }
        if has(["shorter", "quicker"]), out.count > 1 { out.removeLast() }
        if has(["longer"]), out.count < 12, let m = spare(for: current.compactMap(\.muscles.first)) { add(m) }
        if has(["easier", "lighter", "easy", "light"]) { for i in out.indices { out[i].sets = max(1, out[i].sets - 1) } }
        if has(["harder", "tougher"]) { for i in out.indices { out[i].sets = min(max(5, out[i].sets), out[i].sets + 1) } }
        out = out.regrouped()
        return out == current.regrouped() ? nil : out
    }
}

public extension ExercisePick {
    /// Swaps the movement and keeps the place, sets and id. The count follows when the new movement is timed or has no cables.
    mutating func become(_ m: TonalMovement) {
        (movementID, name, muscles) = (m.id, m.name, m.muscleGroups)
        if !m.countReps { setCountsReps(false) } else if !countReps { setCountsReps(true) }
        if setMode.needsMachine, !m.onMachine { mode = nil }
    }
}

// MARK: - Curating

/// The workout being put together, with one step back after a typed change.
public struct WorkoutCuration: Codable, Hashable, Sendable {
    public var name: String
    public var exercises: [ExercisePick]
    private var before: [ExercisePick]?
    private var after: [ExercisePick]?

    public init(name: String, exercises: [ExercisePick]) {
        self.name = name
        self.exercises = exercises.regrouped()
    }

    /// Takes a revision only if the workout is still the one it was made from. False means the person's own changes stayed.
    public mutating func accept(_ new: [ExercisePick], basedOn: [ExercisePick]) -> Bool {
        guard exercises == basedOn, !new.isEmpty else { return false }
        (before, exercises) = (exercises, new.regrouped())
        after = exercises
        return true
    }

    /// Only right after a typed change, so it never throws away something done by hand since.
    public var canUndo: Bool { before != nil && exercises == after }
    public mutating func undo() {
        guard canUndo, let before else { return }
        (exercises, self.before, after) = (before, nil, nil)
    }
}

/// Everything the creator needs to pick up where it was left.
public struct CreatorDraft: Codable, Hashable, Sendable {
    public enum Step: String, Codable, Sendable { case describe, adjust, options, curate, finish }
    public var step = Step.describe
    public var wish = WorkoutWish()
    /// The words the choices were last read from.
    public var readText: String?
    public var options: [WorkoutOption] = []
    public var workout: WorkoutCuration?
    public var sourceID: String?
    /// The day chosen for it, and the session it became once it was placed. Sending again uses that session.
    public var day: DayKey?
    public var placed: UUID?
    /// That session as it was put there, to notice changes made to either one since.
    public var placedAs: PlannedActivity?
    public init() {}

    /// Changed here after it was put on its day.
    public var isAheadOfDay: Bool {
        guard let placedAs, let edit else { return false }
        var next = placedAs
        next.apply(edit)
        return !next.sameWorkout(as: placedAs)
    }

    /// Takes over changes made to the session on its own day, so sending from here never undoes them.
    public mutating func follow(_ there: PlannedActivity) {
        guard let placedAs, !there.sameWorkout(as: placedAs), let new = there.workout?.exercises, !new.isEmpty else { return }
        workout = WorkoutCuration(name: there.name ?? "", exercises: new)
        (wish.minutes, wish.style, sourceID, step) = (there.minutes, there.target.style, there.workout?.sourceID, .finish)
        self.placedAs = there
    }

    public var isEmpty: Bool { step == .describe && wish.text.isEmpty && workout == nil }

    /// Moves on from the words. Choices changed by hand stay unless the words changed too.
    public mutating func readWords() {
        let text = wish.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if readText != text {
            wish = WorkoutWish.read(text)
            readText = text
            options = []
        }
        step = .adjust
    }

    public mutating func pick(_ option: WorkoutOption) {
        workout = WorkoutCuration(name: option.title, exercises: option.exercises)
        // `placed` stays: if an earlier pick already went on a day, this one takes its place there.
        (sourceID, step) = (nil, .curate)
    }

    public var edit: WorkoutEdit? {
        guard let workout, !workout.exercises.isEmpty else { return nil }
        let own = workout.exercises.compactMap(\.muscles.first)
        return WorkoutEdit(name: String(workout.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)),
                           target: own.isEmpty ? wish.target : WorkoutTarget(muscles: own, style: wish.style),
                           minutes: wish.minutes, exercises: workout.exercises, sourceID: sourceID)
    }
}

private extension PlannedActivity {
    func sameWorkout(as other: PlannedActivity) -> Bool {
        name == other.name && minutes == other.minutes && target == other.target && workout?.exercises.regrouped() == other.workout?.exercises.regrouped()
    }
}

public extension DayRecord {
    /// Puts a finished workout on the day: on `id` when it is already there, else on the open strength session, else as
    /// a new one. Nil when that session is waiting to hear from Tonal and can't change.
    mutating func place(_ edit: WorkoutEdit, on id: UUID?) -> UUID? {
        if let id, let i = activities.firstIndex(where: { $0.id == id }), activities[i].status == .planned {
            return activities[i].apply(edit) ? id : nil
        }
        var new = PlannedActivity(kind: .strength, minutes: edit.minutes)
        guard new.apply(edit) else { return nil }
        return fill(with: new)
    }
}
