import Foundation

// MARK: - What the last four weeks looked like

/// Read from Lilac's days, Apple Health and Tonal, held in memory only.
public struct PlanHistory: Sendable, Equatable {
    /// Finished sessions per kind.
    public private(set) var counts: [ActivityKind: Int] = [:]
    /// Workouts in a typical week, or nil when there were none to go by.
    public private(set) var weekly: Double?
    public private(set) var steps: Double?
    private var lengths: [ActivityKind: [Int]] = [:]

    public init() {}

    public init(days: some Sequence<DayRecord>, recorded: [RecordedWorkout], steps readings: [BodyPoint], today: DayKey) {
        let from = today.adding(-28)
        let mine = Dictionary(days.filter { $0.day >= from && $0.day < today }.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        let theirs = Dictionary(grouping: recorded.filter { let d = DayKey($0.start); return d >= from && d < today }) { DayKey($0.start) }
        var weeks: [Int: Int] = [:]
        for day in Set(mine.keys).union(theirs.keys) {
            let no = Set(mine[day]?.rejectedWorkouts ?? [])
            let leads = WorkoutMatcher.groups((theirs[day] ?? []).filter { !no.contains($0.id) }).compactMap(\.first)
                .filter { $0.minutes >= ($0.kind == .walk ? 10 : 5) }
            let done = mine[day]?.activities.filter { $0.status == .done } ?? []
            for kind in Set(leads.map(\.kind)).union(done.map(\.kind)) {
                // The same session is usually in both places, so the larger count is the real one.
                let a = leads.filter { $0.kind == kind }.map { Int(min($0.minutes, 600)) }, b = done.filter { $0.kind == kind }.map(\.minutes)
                let sessions = a.count >= b.count ? a : b
                counts[kind, default: 0] += sessions.count
                lengths[kind, default: []] += sessions
                if kind.isTraining { weeks[(day.days(until: today) - 1) / 7, default: 0] += sessions.count }
            }
        }
        // Weeks with nothing at all are holidays or missing data, not a habit.
        weekly = weeks.isEmpty ? nil : Double(weeks.values.reduce(0, +)) / Double(weeks.count)
        let walked = readings.filter { $0.day >= from && $0.day < today && $0.value.isFinite }.map(\.value)
        steps = walked.count >= 7 ? walked.reduce(0, +) / Double(walked.count) : nil
    }

    func minutes(_ kind: ActivityKind) -> Int {
        let all = (lengths[kind] ?? []).sorted()
        guard !all.isEmpty else { return kind == .strength ? 40 : 30 }
        return min(90, max(15, Int((Double(all[all.count / 2]) / 5).rounded()) * 5))
    }
}

extension ActivityKind {
    /// Counts towards the week's sessions and needs a rest day. A walk or a stretch doesn't.
    var isTraining: Bool {
        switch self {
        case .walk, .yoga, .pilates, .stretch: false
        default: true
        }
    }
}

// MARK: - Meals

public struct FoodPick: Hashable, Sendable {
    public var food: Food
    public var amount: Double
    public init(food: Food, amount: Double) {
        self.food = food
        self.amount = amount
    }
}
public typealias MealChoice = [MealSlot: [FoodPick]]

/// The meals still open on one day and what they should add up to.
public struct MealTask: Sendable, Equatable {
    public var day: DayKey
    public var slots: [MealSlot]
    /// For the open meals together.
    public var goal: Macros
}

/// How much of a food makes sense on one plate.
struct Portion {
    var least: Double, most: Double, step: Double, typical: Double

    /// Nil for anything counted, such as "pc" or "slice".
    static func grams(per unit: String) -> Double? {
        switch unit.lowercased().trimmingCharacters(in: .init(charactersIn: ". ")) {
        case "g", "gm", "gr", "gram", "grams", "ml", "milliliter", "milliliters", "millilitre", "millilitres": 1
        case "kg", "kilo", "l", "liter", "litre", "liters", "litres": 1000
        case "oz", "ounce", "ounces": 28.35
        case "lb", "lbs", "pound", "pounds": 453.6
        case "cl": 10
        case "dl": 100
        default: nil
        }
    }

    init(_ f: Food) {
        guard let grams = Self.grams(per: f.unit) else {
            let each = f.macros.kcal / f.quantity
            // Two bananas or slices of bread, three eggs, two spoons of oil.
            let isRich = f.macros.fat * 9 > f.macros.kcal * 0.85 || f.macros.carbs * 4 > f.macros.kcal * 0.6 && each >= 80
            let limit = f.quantity > 4 ? f.quantity.rounded() * 2 : isRich ? 2 : 3
            (least, step) = (1, 1)
            most = max(1, min(limit, (450 / max(each, 1)).rounded(.down)))
            typical = min(most, max(1, f.quantity.rounded()))
            return
        }
        let density = f.macros.kcal / (f.quantity * grams) * 100, isLean = f.macros.protein * 4 >= f.macros.kcal * 0.6
        // Hard cheese: dense and mostly fat. Fresh cheese such as paneer is lighter and fine by the plateful.
        let isHardCheese = density >= 350 && f.macros.fat * 9 > f.macros.kcal * 0.6
        let (a, b, s, t): (Double, Double, Double, Double) = switch density {
        case 700...: (5, 20, 5, 10)
        case 450...: (15, 50, 5, 30)
        case 250...: isLean ? (15, 60, 5, 30) : isHardCheese ? (15, 40, 5, 30) : (30, 120, 5, 60)
        case 100...: (80, 250, 10, 150)
        case 60...: (80, 300, 10, 200)
        default: (50, 300, 10, 150)
        }
        (least, most, step, typical) = (a / grams, b / grams, s / grams, t / grams)
    }

    func fit(_ amount: Double) -> Double {
        min(most, max(least, (min(max(amount, 0), 1_000_000) / step).rounded() * step))
    }
}

public struct MealPlanner: Sendable {
    public static let lowestDay = 1200.0
    static let shares: [MealSlot: Double] = [.breakfast: 0.25, .lunch: 0.3, .snack: 0.1, .dinner: 0.35]

    public let foods: [Food]
    public let target: Macros
    private let slots: [String: Set<MealSlot>]

    /// `past` shows which foods this person has at which meal.
    public init(foods: [Food], avoids: [String], target: Macros, past: some Sequence<DayRecord>, usual: UsualWeek) {
        var habit: [String: [MealSlot: Int]] = [:]
        for d in past { for m in d.meals { for i in m.items where (i.eaten ?? 0) > 0 { habit[HomeFoodList.key(i.name), default: [:]][m.slot, default: 0] += 1 } } }
        for m in usual.meals { for i in m.items { habit[HomeFoodList.key(i.name), default: [:]][m.slot, default: 0] += 1 } }
        let usable = foods.filter { $0.hasSaneNumbers && $0.macros.kcal > 0 && !FoodAvoidance.avoids($0.name, avoids) && Self.isPlausible($0) }
        // The model gets a list it can hold: what this person really eats first.
        let eaten = usable.filter { habit[HomeFoodList.key($0.name)] != nil }, rest = usable.filter { habit[HomeFoodList.key($0.name)] == nil }
        self.foods = Array((eaten + rest).prefix(90))
        self.target = target
        slots = Dictionary(self.foods.map { f in
            (HomeFoodList.key(f.name), habit[HomeFoodList.key(f.name)].map { Set($0.keys) } ?? Self.guess(f.name))
        }, uniquingKeysWith: { a, _ in a })
    }

    /// Nothing holds more than pure fat does.
    private static func isPlausible(_ f: Food) -> Bool {
        guard let g = Portion.grams(per: f.unit) else { return f.macros.kcal / f.quantity <= 1500 }
        return f.macros.kcal / (f.quantity * g) <= 9.5
    }

    /// Why no meals can be planned, or nil when they can.
    public var problem: String? {
        if !target.kcal.isFinite || target.kcal < Self.lowestDay { return "Lilac doesn't plan meals for under 1,200 kcal a day, so this has activities only." }
        if foods.isEmpty { return "There are no foods with known calories to plan with, so this has activities only. Add a few foods in Meals." }
        return nil
    }

    // MARK: What a day still needs

    private struct Basis { var kept = Macros.zero, share = 1.0 }

    /// Food that stays counts as it is. A skipped, past or unknown meal keeps its share of the day.
    private func basis(_ day: DayRecord, open: [MealSlot]) -> Basis {
        var b = Basis(kept: day.extras.map(\.macros).total)
        for slot in MealSlot.allCases where !open.contains(slot) {
            if let m = day.meal(slot), !m.skipped, !m.items.isEmpty, !m.items.contains(where: { $0.macrosUnknown == true }) {
                b.kept = b.kept + (m.isComplete ? m.eaten : m.planned)
            } else { b.share -= Self.shares[slot]! }
        }
        return b
    }

    /// Nil when nothing is open or there is no room left worth filling.
    public func task(for day: DayRecord, open: [MealSlot]) -> MealTask? {
        guard problem == nil, !open.isEmpty else { return nil }
        let b = basis(day, open: open), full = target * b.share
        func left(_ p: KeyPath<Macros, Double>) -> Double { max(0, full[keyPath: p] - b.kept[keyPath: p]) }
        let goal = Macros(kcal: left(\.kcal), protein: left(\.protein), carbs: left(\.carbs), fat: left(\.fat))
        return goal.kcal >= 150 ? MealTask(day: day.day, slots: open, goal: goal) : nil
    }

    public enum Fit: Equatable, Sendable { case good, closest(Macros), tooLittle }

    public func fit(_ day: DayRecord, open: [MealSlot]) -> Fit {
        let b = basis(day, open: open), full = target * b.share
        let got = b.kept + open.compactMap { day.meal($0)?.planned }.total
        if got.kcal + target.kcal * (1 - b.share) < Self.lowestDay { return .tooLittle }
        return Self.meets(got, full) ? .good : .closest(got)
    }

    // MARK: Filling it

    /// Uses `choice` when its portions can be made to fit, otherwise the better of that and Lilac's own picks.
    /// `turn` moves on to other foods, so days differ and a second try isn't the same again.
    public func meals(for task: MealTask, choice: MealChoice? = nil, turn: Int) -> [Meal] {
        var best = choice.map { Self.tuned($0, task) }
        if best?.fits != true {
            for t in 0..<8 {
                let own = Self.tuned(ownChoice(task, turn: turn + t * 3), task)
                if best == nil || own.score < best!.score { best = own }
                if own.fits { best = own; break }
            }
        }
        guard let best else { return [] }
        return task.slots.compactMap { slot in
            guard let picks = best.choice[slot], !picks.isEmpty else { return nil }
            return Meal(slot: slot, items: picks.map {
                MealItem(name: $0.food.name, quantity: $0.amount, unit: $0.food.unit, macros: $0.food.macros(for: $0.amount), estimated: $0.food.estimated)
            })
        }
    }

    /// Plans a day's open meals. One that would come out under the lowest day keeps what it had.
    public func fill(_ day: inout WeekDraft.Day, choice: MealChoice? = nil) {
        day.clearMeals()
        guard let task = task(for: day.now, open: day.slots) else { return }
        day.setMeals(meals(for: task, choice: choice, turn: day.turn))
        if fit(day.now, open: day.slots) == .tooLittle { day.clearMeals() }
    }

    private enum Role { case protein, starch, fat, vegetable }
    private static func role(_ f: Food) -> Role {
        let m = f.macros
        if m.fat * 9 > m.kcal * 0.7 { return .fat }
        if m.protein * 4 >= m.kcal * 0.3, m.protein * 4 >= m.carbs * 2 { return .protein }
        if let g = Portion.grams(per: f.unit), m.kcal / (f.quantity * g) < 0.6 { return .vegetable }
        return .starch
    }

    private func pool(_ slot: MealSlot, _ roles: Role...) -> [Food] {
        foods.filter { slots[HomeFoodList.key($0.name)]?.contains(slot) == true && roles.contains(Self.role($0)) }
    }

    /// "Yogurt (Plain)" and "Yogurt (Greek)" are both "yogurt".
    static func kind(_ f: Food) -> String { HomeFoodList.key(f.name.prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces)) }

    private func ownChoice(_ task: MealTask, turn: Int) -> MealChoice {
        var used = Set<UUID>(), out: MealChoice = [:]
        // What is on the plate so far, without the brand, so one meal never has two yogurts.
        var plate = Set<String>()
        func pick(_ list: [Food], _ n: Int) -> Food? {
            guard !list.isEmpty else { return nil }
            let order = (0..<list.count).map { list[(n + $0) % list.count] }
            // Lunch and dinner on one day differ when they can.
            guard let f = order.first(where: { !used.contains($0.id) && !plate.contains(Self.kind($0)) }) else { return nil }
            used.insert(f.id)
            plate.insert(Self.kind(f))
            return f
        }
        for slot in task.slots {
            var chosen: [Food?]
            plate = []
            switch slot {
            case .breakfast:
                // The same for a few days running, which is how people shop.
                let n = turn / 3
                chosen = [pick(pool(slot, .starch), n), pick(pool(slot, .protein, .vegetable), n), pick(pool(slot, .starch, .fat), n + 1)]
            case .snack:
                chosen = [pick(pool(slot, .starch, .vegetable), turn), pick(pool(slot, .fat, .protein), turn)]
            case .lunch, .dinner:
                let n = slot == .lunch ? turn : turn + 1
                chosen = [pick(pool(slot, .protein), n), pick(pool(slot, .starch), n), pick(pool(slot, .vegetable), n), pick(pool(slot, .fat), n)]
            }
            if chosen.allSatisfy({ $0 == nil }) { chosen = [pick(foods, turn)] }
            // With only a handful of foods, having one twice beats an empty meal.
            if chosen.allSatisfy({ $0 == nil }), !foods.isEmpty { chosen = [foods[turn % foods.count]] }
            out[slot] = chosen.compactMap { $0 }.map { FoodPick(food: $0, amount: Portion($0).typical) }
        }
        return out
    }

    struct Tuned { var choice: MealChoice, score: Double, fits: Bool }

    /// Moves portions a step at a time, within what fits on a plate, until the day adds up as well as it can.
    /// `keep` is how much moving away from the starting amounts costs. `bound` may change each food's limits from the amount it starts at, such as stretching them to take that amount in,
    /// so a large plate isn't cut down before tuning starts.
    static func tuned(_ choice: MealChoice, _ task: MealTask, keep: Double = 0.05, bound: ((inout Portion, Double) -> Void)? = nil) -> Tuned {
        struct Row { var slot: Int, food: Food, per: Macros, size: Portion, wanted: Double, amount: Double }
        let slotShare = task.slots.map { Self.shares[$0]! }, allShares = slotShare.reduce(0, +)
        var rows = task.slots.enumerated().flatMap { s, slot in
            (choice[slot] ?? []).map { p in
                var size = Portion(p.food)
                bound?(&size, p.amount)
                let a = size.fit(p.amount)
                return Row(slot: s, food: p.food, per: p.food.macros * (1 / p.food.quantity), size: size, wanted: a, amount: a)
            }
        }
        let goal = task.goal
        func off(_ got: Double, _ want: Double, _ least: Double) -> Double { let d = (got - want) / max(want, least); return d * d }
        func score(_ rows: [Row]) -> Double {
            var sum = Macros.zero, bySlot = [Double](repeating: 0, count: slotShare.count), strange = 0.0
            for r in rows {
                let m = r.per * r.amount
                sum = sum + m
                bySlot[r.slot] += m.kcal
                strange += off(r.amount, r.wanted, r.size.step)
            }
            var out = 400 * off(sum.kcal, goal.kcal, 1) + 4 * off(sum.carbs, goal.carbs, 20) + 4 * off(sum.fat, goal.fat, 10) + keep * strange
            out += (sum.protein < goal.protein ? 200 : 4) * off(sum.protein, goal.protein, 10)
            for (i, k) in bySlot.enumerated() { let d = k / goal.kcal - slotShare[i] / allShares; out += 6 * d * d }
            return out
        }
        var best = score(rows)
        for _ in 0..<250 {
            var move: [Row]?, top = best - 1e-9
            func attempt(_ changes: [(Int, Double)]) {
                var next = rows
                for (i, steps) in changes {
                    let new = next[i].size.fit(next[i].amount + steps * next[i].size.step)
                    if new == next[i].amount { return }
                    next[i].amount = new
                }
                let s = score(next)
                if s < top { (top, move) = (s, next) }
            }
            for i in rows.indices {
                for steps in [-5.0, -1, 1, 5] { attempt([(i, steps)]) }
                for j in rows.indices where j != i { attempt([(i, 1), (j, -1)]) }
            }
            guard let move else { break }
            (rows, best) = (move, top)
        }
        let sum = rows.map { $0.per * $0.amount }.total
        var out: MealChoice = [:]
        for r in rows { out[task.slots[r.slot], default: []].append(FoodPick(food: r.food, amount: r.amount)) }
        return Tuned(choice: out, score: best, fits: meets(sum, goal))
    }

    /// The planner's test: calories within 7% and at least 90% of the protein.
    public static func meets(_ got: Macros, _ goal: Macros) -> Bool {
        abs(got.kcal - goal.kcal) <= goal.kcal * 0.07 && got.protein >= goal.protein * 0.9
    }

    /// Where a food nobody has logged yet usually goes.
    private static func guess(_ name: String) -> Set<MealSlot> {
        let w = Set(FoodAvoidance.words(name))
        func any(_ s: String) -> Bool { s.split(separator: " ").contains { w.contains(String($0)) } }
        if any("oat oatmeal porridge cereal muesli granola cornflake") { return [.breakfast] }
        if any("almond cashew walnut pistachio peanut nut hazelnut pecan bar cracker chocolate hummus popcorn trail makhana") { return [.snack] }
        if any("whey shake yogurt yoghurt skyr kefir banana apple orange pear berry blueberry strawberry raspberry grape mango kiwi peach plum pineapple melon papaya fruit") { return [.breakfast, .snack] }
        if any("milk egg toast bagel jam honey") { return [.breakfast] }
        if any("bread") { return [.breakfast, .lunch] }
        return [.lunch, .dinner]
    }
}

// MARK: - The draft

/// A plan nobody has accepted yet. Nothing in it is saved.
public struct WeekDraft: Sendable, Equatable {
    public struct Day: Sendable, Equatable, Identifiable {
        /// As it was when the draft was made. Saving checks it is still the same.
        public fileprivate(set) var was: DayRecord
        public fileprivate(set) var now: DayRecord
        /// Meals the plan fills.
        public fileprivate(set) var slots: [MealSlot]
        /// Its sessions may be changed or swapped here.
        public fileprivate(set) var isOpen: Bool
        /// Activities the plan added, not the person.
        public fileprivate(set) var added: Set<UUID> = []
        /// Days this one traded the person's own sessions with. They are saved together or not at all.
        public fileprivate(set) var linked: Set<DayKey> = []
        public var turn = 0

        public var id: DayKey { was.day }
        public var isChanged: Bool { was != now }
        public var drafted: [Meal] { slots.compactMap { s in now.meal(s).flatMap { $0 == was.meal(s) || $0.items.isEmpty ? nil : $0 } } }
    }
    public var week: DayKey
    public var days: [Day]

    public var changes: [(was: DayRecord, now: DayRecord)] { days.filter(\.isChanged).map { ($0.was, $0.now) } }

    /// Days a save must leave alone: changed since the draft was made, or already passed.
    public static func stale(_ changes: [(was: DayRecord, now: DayRecord)], today: DayKey, current: (DayKey) -> DayRecord) -> Set<DayKey> {
        Set(changes.filter { $0.now.day != $0.was.day || $0.now.day < today || current($0.was.day) != $0.was }.map(\.was.day))
    }

    /// Days that must be saved together.
    public var links: [Set<DayKey>] { days.map(\.linked).filter { !$0.isEmpty } }

    /// Moves the draft onto a day that changed meanwhile. A session it traded away is there again, so the days it
    /// traded with go back to their own.
    public mutating func catchUp(on new: DayRecord, usual: UsualWeek) {
        guard let i = days.firstIndex(where: { $0.id == new.day }), new != days[i].was else { return }
        let link = days[i].linked, broken = new.closed || new.activities != days[i].was.activities
        days[i].rebase(on: new, usual: usual)
        if broken { untrade(link, except: [new.day]) }
    }

    /// Leaves out some days, undoing any trade with them.
    public mutating func keep(only wanted: (DayKey) -> Bool) {
        for d in days where !wanted(d.id) { untrade(d.linked, except: []) }
        days.removeAll { !wanted($0.id) }
    }

    private mutating func untrade(_ link: Set<DayKey>, except kept: Set<DayKey>) {
        for i in days.indices where link.contains(days[i].id) {
            days[i].linked = []
            guard !kept.contains(days[i].id) else { continue }
            // Walks the plan added stay, as they do on a day that changed.
            let own = days[i].was.activities, walks = days[i].now.activities.filter { a in days[i].added.contains(a.id) && !a.kind.isTraining && !own.contains { $0.kind == a.kind } }
            (days[i].now.activities, days[i].now.autoActivities, days[i].added) = (own + walks, days[i].was.autoActivities, Set(walks.map(\.id)))
            if !walks.isEmpty { days[i].mark() }
        }
    }

    /// The usual week with these days' activities in it, leaving out days that weren't saved. A program's workouts
    /// end with the program, so the usual strength session stays in their place.
    public func usual(_ week: UsualWeek, except skipped: Set<DayKey> = []) -> UsualWeek {
        days.filter { !skipped.contains($0.id) }.reduce(week) { out, d in
            var own = week.activities(on: d.id.weekday).filter { $0.kind == .strength }
            return out.replacing(d.now.activities.compactMap { a in
                if a.programID != nil { return own.isEmpty ? nil : own.removeFirst() }
                var a = a
                // Today's late start is only for today.
                if d.added.contains(a.id) { a.startMinute = nil }
                return a
            }, on: d.id.weekday)
        }
    }
}

public extension WeekDraft.Day {
    mutating func setMeals(_ meals: [Meal]) {
        for m in meals where slots.contains(m.slot) { put(m) }
    }

    /// Puts the open meals back as they were.
    mutating func clearMeals() {
        for s in slots { now.meals.removeAll { $0.slot == s }; if let m = was.meal(s) { insert(m) } }
        now.autoMeals = was.autoMeals
    }

    private mutating func insert(_ m: Meal) {
        now.meals.removeAll { $0.slot == m.slot }
        now.meals = MealSlot.allCases.compactMap { s in s == m.slot ? m : now.meal(s) }
    }

    private mutating func put(_ m: Meal) {
        insert(m)
        now.autoMeals = (now.autoMeals ?? []).filter { $0.slot != m.slot } + [m]
    }

    mutating func remove(activity id: UUID) {
        guard added.contains(id) else { return }
        now.activities.removeAll { $0.id == id }
        added.remove(id)
        mark()
    }

    /// Only a day that was the plan's to change stays replaceable. One with the person's own activities stays theirs.
    fileprivate mutating func mark() { if isOpen { now.autoActivities = now.activities } }

    /// Moves the draft onto a day that changed meanwhile. Whatever the person did there stays.
    mutating func rebase(on new: DayRecord, usual: UsualWeek) {
        guard new.day == was.day, new != was else { return }
        let old = self
        let keepsActivities = new.activities == old.was.activities
        (was, now) = (new, new)
        slots = old.slots.filter { new.canReplace($0, usual: usual) && new.meal($0) == old.was.meal($0) }
        for m in old.drafted where slots.contains(m.slot) { put(m) }
        if new.closed { (isOpen, added) = (false, []); return }
        if keepsActivities {
            now.activities = old.now.activities
            now.autoActivities = old.now.autoActivities
        } else {
            let mine = old.now.activities.filter { old.added.contains($0.id) && !$0.kind.isTraining && !new.activities.map(\.kind).contains($0.kind) }
            now.activities += mine
            (isOpen, added) = (false, Set(mine.map(\.id)))
        }
    }
}

// MARK: - Laying out the week

public struct WeekPlanner: Sendable {
    public enum Mode: Sendable { case fill, replace }

    public static let choices: [ActivityKind] = [.strength, .run, .bike, .swim, .walk]

    public var include: Set<ActivityKind>
    public var level: ActivityLevel
    public var stepTarget: Int?
    public var history: PlanHistory
    public var usual: UsualWeek
    public var schedule: Schedule
    public var today: DayKey
    public var minute: Int

    public init(include: Set<ActivityKind>, level: ActivityLevel?, stepTarget: Int?, history: PlanHistory, usual: UsualWeek, schedule: Schedule, today: DayKey, minute: Int) {
        self.include = include
        self.level = level ?? .light
        self.stepTarget = stepTarget
        self.history = history
        self.usual = usual
        self.schedule = schedule
        self.today = today
        self.minute = minute
    }

    /// The days to plan. Late in the day starts tomorrow, and a week with under three days left gives way to the next.
    public static func days(for week: DayKey, today: DayKey, minute: Int) -> [DayKey] {
        let first = minute >= 16 * 60 ? today.adding(1) : today
        let left = week.week.filter { $0 >= first }
        return left.count >= 3 ? left : max(week.weekStart, today.weekStart).adding(7).week
    }

    /// Strength and cardio sessions for a whole week.
    func sessions() -> (strength: Int, cardio: Int) {
        var (s, c) = switch level {
        case .sitting: (2, 1)
        case .light: (2, 2)
        case .active: (3, 2)
        case .veryActive: (4, 2)
        }
        if !include.contains(.strength) { s = 0 }
        if !include.contains(where: \.isCardio) { c = 0 }
        if let usual = history.weekly { trim(&s, &c, to: Int(min(usual, 20).rounded(.down)) + 1) }
        return (s, c)
    }

    private func trim(_ s: inout Int, _ c: inout Int, to most: Int) {
        while s + c > max(0, most) { if c >= s { c -= 1 } else { s -= 1 } }
    }

    var walkMinutes: Int {
        guard let stepTarget, let steps = history.steps, Double(stepTarget) > steps else { return 20 }
        // About 100 steps a minute.
        return min(60, max(15, Int(((Double(stepTarget) - steps) / 500).rounded()) * 5))
    }

    public func draft(_ days: [DayKey], mode: Mode, record: (DayKey) -> DayRecord) -> WeekDraft {
        let week = (days.first ?? today).weekStart
        var out = days.map { key -> WeekDraft.Day in
            let was = record(key)
            var now = was
            let mine = was.canReplaceActivities(usual: usual) && was.activities.allSatisfy { $0.programID == nil }
            if mode == .replace, mine { now.activities = [] }
            return WeekDraft.Day(was: was, now: now, slots: openSlots(was, mode), isOpen: mine)
        }

        // Sessions that stay, by day of the week. The days before count for spacing only.
        var fixed: [(at: Int, activity: PlannedActivity)] = []
        for at in -2..<7 where !days.contains(week.adding(at)) {
            let past = week.adding(at) < today
            fixed += record(week.adding(at)).activities.filter { $0.kind.isTraining && (past ? $0.status == .done : $0.status != .skipped) }.map { (at, $0) }
        }
        for d in out { fixed += d.now.activities.filter { $0.kind.isTraining && $0.status != .skipped }.map { (week.days(until: d.id), $0) } }
        let thisWeek = fixed.filter { $0.at >= 0 }

        let free = out.indices.filter { i in
            let d = out[i].now
            return !d.closed && d.activities.allSatisfy { $0.status == .planned && !$0.kind.isTraining && $0.workout?.sending != true }
        }
        let whole = sessions()
        func needed(_ total: Int, _ isMine: (ActivityKind) -> Bool) -> Int {
            guard total > 0 else { return 0 }
            let part = max(1, Int((Double(total * days.count) / 7).rounded()))
            let inside = thisWeek.count { isMine($0.activity.kind) && days.contains(week.adding($0.at)) }
            let before = thisWeek.count { isMine($0.activity.kind) } - inside
            return max(0, min(total - before, part) - inside)
        }
        var s = needed(whole.strength) { $0 == .strength }, c = needed(whole.cardio) { $0 != .strength }
        if let usual = history.weekly { trim(&s, &c, to: Int(min(usual, 20).rounded(.down)) + 1 - thisWeek.count) }
        // One session a day, and one day of the week off.
        trim(&s, &c, to: min(free.count, 6 - Set(thisWeek.map(\.at)).count))

        let new = strength(s, besides: thisWeek.map(\.activity)) + cardio(c, besides: thisWeek.map(\.activity))
        let places = arrange(new, on: free.map { week.days(until: out[$0].id) }, around: fixed)
        for (i, a) in zip(free, places) {
            guard let a else { continue }
            out[i].now.activities.append(starting(a, on: out[i].id))
            out[i].added.insert(a.id)
        }
        if include.contains(.walk) {
            for i in out.indices where !out[i].now.activities.contains(where: { $0.kind == .walk }) && (out[i].isOpen || free.contains(i)) {
                let walk = PlannedActivity(kind: .walk, minutes: walkMinutes)
                out[i].now.activities.append(walk)
                out[i].added.insert(walk.id)
            }
        }
        for i in out.indices where out[i].now.activities != out[i].was.activities {
            // The same plan again isn't a change.
            if out[i].now.activities.map(\.plan) == out[i].was.activities.map(\.plan) { out[i].now.activities = out[i].was.activities; out[i].added = [] } else { out[i].mark() }
        }
        return WeekDraft(week: week, days: out)
    }

    /// Whether "replace" would touch anything that "fill" leaves alone.
    public func canReplaceMore(_ draft: WeekDraft) -> Bool {
        draft.days.contains { d in
            d.isOpen && !d.was.activities.isEmpty || openSlots(d.was, .replace).count > openSlots(d.was, .fill).count
        }
    }

    private func openSlots(_ d: DayRecord, _ mode: Mode) -> [MealSlot] {
        MealSlot.allCases.filter { slot in
            // A usual meal holds amounts the person chose, so even "replace" leaves it.
            d.canReplace(slot, usual: usual) && (d.meal(slot)?.items.isEmpty ?? true || mode == .replace && !d.followsUsual(slot, usual: usual))
                && !(d.day == today && schedule.start(of: slot) + 60 < minute)
        }
    }

    /// A session put on today after its usual time gets a time that can still be kept.
    private func starting(_ a: PlannedActivity, on day: DayKey) -> PlannedActivity {
        var a = a
        a.startMinute = nil
        if day == today, schedule.start(of: a) < minute { a.startMinute = min(22 * 60, (minute + 89) / 30 * 30) }
        return a
    }

    private func strength(_ n: Int, besides fixed: [PlannedActivity]) -> [PlannedActivity] {
        guard n > 0 else { return [] }
        let have = fixed.filter { $0.kind == .strength }
        let split: [Focus] = have.count + n <= 2 ? [.fullBody, .fullBody] : [.chestTriceps, .lowerCore, .backBiceps, .fullBody]
        var left = split
        for f in have.compactMap(\.focus) { if let i = left.firstIndex(of: f) { left.remove(at: i) } }
        return (0..<n).map { i in PlannedActivity(kind: .strength, focus: i < left.count ? left[i] : split[i % split.count], minutes: history.minutes(.strength)) }
    }

    private func cardio(_ n: Int, besides fixed: [PlannedActivity]) -> [PlannedActivity] {
        // What they do most first, and a second kind before the same again.
        let kinds = Self.choices.filter { $0.isCardio && include.contains($0) }.enumerated()
            .sorted { (-(history.counts[$0.element] ?? 0), $0.offset) < (-(history.counts[$1.element] ?? 0), $1.offset) }.map(\.element)
        guard !kinds.isEmpty else { return [] }
        var have = kinds.map { k in fixed.count { $0.kind == k } }
        return (0..<n).map { _ in
            let i = have.indices.min { (have[$0], $0) < (have[$1], $1) }!
            have[i] += 1
            return PlannedActivity(kind: kinds[i], minutes: history.minutes(kinds[i]))
        }
    }

    /// Tries every order, at most 5,040 of them, and keeps the one that rests each muscle longest.
    private func arrange(_ new: [PlannedActivity], on free: [Int], around fixed: [(at: Int, activity: PlannedActivity)]) -> [PlannedActivity?] {
        func clash(_ a: (at: Int, activity: PlannedActivity), _ b: (at: Int, activity: PlannedActivity)) -> Double {
            let gap = abs(a.at - b.at)
            guard gap <= 2 else { return 0 }
            var cost = gap == 1 ? 1.5 : gap == 0 ? 6 : 0
            if a.activity.kind == .strength, b.activity.kind == .strength {
                let shared = !Set(a.activity.target.muscles).isDisjoint(with: b.activity.target.muscles)
                cost += gap == 2 ? (shared ? 2 : 0) : shared ? 10 : 1
            } else if a.activity.kind == b.activity.kind { cost += gap < 2 ? 2 : 0.5 }
            return cost
        }
        func same(_ a: PlannedActivity, _ b: PlannedActivity) -> Bool { a.kind == b.kind && a.focus == b.focus }
        var best = Double.infinity, answer: [PlannedActivity?] = []
        func go(_ i: Int, _ left: [PlannedActivity], _ placed: [(at: Int, activity: PlannedActivity)], _ row: [PlannedActivity?], _ cost: Double) {
            guard cost < best else { return }
            if i == free.count {
                if left.isEmpty { (best, answer) = (cost, row) }
                return
            }
            guard left.count <= free.count - i else { return }
            for (n, a) in left.enumerated() where !left[..<n].contains(where: { same($0, a) }) {
                let here = (at: free[i], activity: a)
                var rest = left
                rest.remove(at: n)
                go(i + 1, rest, placed + [here], row + [a], cost + placed.reduce(0) { $0 + clash($1, here) })
            }
            go(i + 1, left, placed, row + [nil], cost)
        }
        go(0, new, fixed, [], 0)
        return answer
    }

    // MARK: Changing one day

    /// Trades what two open days have planned.
    public func swap(_ a: DayKey, _ b: DayKey, in draft: inout WeekDraft) {
        guard a != b, let i = draft.days.firstIndex(where: { $0.id == a }), let j = draft.days.firstIndex(where: { $0.id == b }),
              draft.days[i].isOpen, draft.days[j].isOpen else { return }
        let (x, y) = (draft.days[i], draft.days[j])
        // A session the plan added is only in the draft. One of the person's own is also still on its real day.
        if [x, y].contains(where: { d in d.now.activities.contains { !d.added.contains($0.id) } }) || !x.linked.isEmpty || !y.linked.isEmpty {
            let link = x.linked.union(y.linked).union([a, b])
            for k in draft.days.indices where link.contains(draft.days[k].id) { draft.days[k].linked = link }
        }
        func give(_ from: WeekDraft.Day, to at: Int) {
            draft.days[at].now.activities = from.now.activities.map { from.added.contains($0.id) ? starting($0, on: draft.days[at].id) : $0 }
            draft.days[at].added = from.added
            draft.days[at].mark()
        }
        give(x, to: j)
        give(y, to: i)
    }

    /// Puts one session on an open day in place of what is there, or none for a rest day. Walks stay.
    public func setSession(_ kind: ActivityKind?, focus: Focus? = nil, on day: DayKey, in draft: inout WeekDraft) {
        guard let i = draft.days.firstIndex(where: { $0.id == day }), draft.days[i].isOpen else { return }
        let gone = draft.days[i].now.activities.filter(\.kind.isTraining).map(\.id)
        draft.days[i].now.activities.removeAll { gone.contains($0.id) }
        draft.days[i].added.subtract(gone)
        if let kind {
            let a = starting(PlannedActivity(kind: kind, focus: focus, minutes: history.minutes(kind)), on: day)
            draft.days[i].now.activities.insert(a, at: 0)
            draft.days[i].added.insert(a.id)
        }
        draft.days[i].mark()
    }
}
