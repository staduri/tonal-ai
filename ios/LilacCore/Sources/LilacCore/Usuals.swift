import Foundation

/// What was really eaten and done over a recent window, counted from the saved days.
/// A meal nobody ticked is unknown, never "didn't eat", so every count carries the number of logged ones it is out of.
public struct Usuals: Hashable, Sendable {
    public enum Window: Int, CaseIterable, Sendable, Identifiable {
        case week = 7, twoWeeks = 14, month = 30
        public var id: Int { rawValue }
        public var name: String {
            switch self {
            case .week: "1 week"
            case .twoWeeks: "2 weeks"
            case .month: "1 month"
            }
        }
    }

    public struct FoodCount: Hashable, Sendable, Identifiable {
        public var id: String
        /// The food at its typical amount, not eaten yet.
        public var item: MealItem
        /// How many of the slot's eaten meals had it.
        public var times: Int
        var latestAmount: Double
    }

    public struct PastMeal: Hashable, Sendable, Identifiable {
        public var id: String
        /// The last day it was eaten. The amounts are that day's.
        public var day: DayKey
        public var title: String?
        public var items: [MealItem]
        public var times: Int
    }

    public struct Slot: Hashable, Sendable, Identifiable {
        public var slot: MealSlot
        /// Meals with something eaten. Everything in `foods` is out of this many.
        public var meals: Int
        public var foods: [FoodCount]
        /// Different combinations, latest first.
        public var pastMeals: [PastMeal]
        public var id: MealSlot { slot }
        /// The foods eaten at each of those meals, oldest first.
        var plates: [Set<String>]
    }

    public struct ExtraCount: Hashable, Sendable, Identifiable {
        public var id: String
        public var food: ExtraFood
        public var days: Int
    }

    public struct ActivityCount: Hashable, Sendable, Identifiable {
        public var id: String
        /// The latest one done, with its typical length.
        public var activity: PlannedActivity
        public var times: Int
        /// True for the second one of its kind on the same day.
        public var isRepeat: Bool
        var latestMinutes: Int
        /// Done on the most recent logged day counted here.
        var isCurrent: Bool
    }

    public struct Day: Hashable, Sendable, Identifiable {
        public var weekday: Weekday
        /// Logged days that fell on this weekday.
        public var logged: Int
        public var activities: [ActivityCount]
        public var id: Weekday { weekday }
        var kinds: [KindCount]
    }

    struct KindCount: Hashable, Sendable { var kind: ActivityKind, days: Int }

    public var window: Window
    public var loggedDays: Int
    /// Only slots with something eaten.
    public var slots: [Slot]
    public var extras: [ExtraCount]
    /// Only weekdays with something done.
    public var weekdays: [Day]
    var kinds: [KindCount]

    /// Counts the full days before today. Today is still going, so it would look like less than it is.
    public init(days: some Sequence<DayRecord>, today: DayKey, window: Window) {
        let logged = days.filter { $0.day < today && $0.day >= today.adding(-window.rawValue) && Self.isLogged($0) }.sorted { $0.day < $1.day }
        self.window = window
        loggedDays = logged.count
        slots = MealSlot.allCases.compactMap { Self.slot($0, in: logged) }
        extras = Self.extras(in: logged)
        kinds = Self.kinds(in: logged)
        weekdays = Weekday.allCases.compactMap { w in
            let own = logged.filter { $0.day.weekday == w }
            let done = Self.activities(in: own)
            return done.isEmpty ? nil : Day(weekday: w, logged: own.count, activities: done, kinds: Self.kinds(in: own))
        }
    }

    /// Something on this day was ticked, added, skipped or recorded. Days only filled in from the plan don't count.
    static func isLogged(_ d: DayRecord) -> Bool {
        !d.extras.isEmpty || d.meals.contains { $0.hasAnyCheck || $0.skipped } || d.activities.contains { $0.status != .planned }
    }

    // MARK: Counting

    static func key(_ item: MealItem) -> String { "\(clean(item.name).lowercased())|\(item.unit.lowercased())" }

    private static func slot(_ slot: MealSlot, in days: [DayRecord]) -> Slot? {
        var plates: [Set<String>] = []
        var amounts: [String: [Double]] = [:]
        var latest: [String: MealItem] = [:]
        var past: [Set<String>: PastMeal] = [:]
        for d in days {
            guard let meal = d.meal(slot), !meal.skipped else { continue }
            var items: [MealItem] = []
            for item in meal.items {
                guard let eaten = item.eaten, eaten > 0 else { continue }
                var copy = item.freshCopy()
                copy.setQuantity(eaten)
                // The same food on two lines is one food in this meal.
                if let i = items.firstIndex(where: { key($0) == key(copy) }) {
                    items[i].quantity += copy.quantity
                    items[i].macros = items[i].macros + copy.macros
                    if copy.macrosUnknown == true { items[i].macrosUnknown = true }
                } else {
                    items.append(copy)
                }
            }
            guard !items.isEmpty else { continue }
            let plate = Set(items.map(key))
            plates.append(plate)
            for item in items {
                amounts[key(item), default: []].append(item.quantity)
                latest[key(item)] = item
            }
            past[plate] = PastMeal(id: "\(slot.rawValue)|\(plate.sorted().joined(separator: "|"))", day: d.day, title: meal.title, items: items, times: (past[plate]?.times ?? 0) + 1)
        }
        guard !plates.isEmpty else { return nil }
        let foods = latest.map { k, item in
            var item = item
            item.setQuantity(typical(amounts[k] ?? []) ?? item.quantity)
            return FoodCount(id: k, item: item, times: amounts[k]?.count ?? 0, latestAmount: amounts[k]?.last ?? item.quantity)
        }
        return Slot(slot: slot, meals: plates.count, foods: foods.sorted { ($1.times, $0.id) < ($0.times, $1.id) },
                    pastMeals: past.values.sorted { $0.day > $1.day }, plates: plates)
    }

    private static func extras(in days: [DayRecord]) -> [ExtraCount] {
        var out: [String: ExtraCount] = [:]
        for d in days {
            var seen = Set<String>()
            for e in d.extras {
                let k = clean(e.name).lowercased()
                let first = seen.insert(k).inserted
                out[k] = ExtraCount(id: k, food: e, days: (out[k]?.days ?? 0) + (first ? 1 : 0))
            }
        }
        return out.values.sorted { ($1.days, $0.id) < ($0.days, $1.id) }
    }

    private static func activities(in days: [DayRecord]) -> [ActivityCount] {
        var done: [String: [PlannedActivity]] = [:]
        var repeats = Set<String>(), current = Set<String>()
        for d in days {
            current = []
            for (k, a) in keyed(d.activities.filter { $0.status == .done }) {
                done[k.id, default: []].append(a)
                current.insert(k.id)
                if k.isRepeat { repeats.insert(k.id) }
            }
        }
        return done.compactMap { k, all -> ActivityCount? in
            guard let latest = all.last, let minutes = typical(all.map { Double($0.minutes) }) else { return nil }
            var a = latest.freshCopy()
            a.minutes = min(180, max(10, Int((minutes / 5).rounded()) * 5))
            // Its own start time only when most of them really had that one.
            let starts = Dictionary(grouping: all.compactMap(\.startMinute), by: { $0 })
            a.startMinute = starts.first { $0.value.count * 2 > all.count }?.key
            return ActivityCount(id: k, activity: a, times: all.count, isRepeat: repeats.contains(k), latestMinutes: latest.minutes, isCurrent: current.contains(k))
        }
        .sorted { ($1.times, $0.id) < ($0.times, $1.id) }
    }

    /// Two walks on one day are a first and a second walk, so neither is counted twice.
    static func keyed(_ activities: [PlannedActivity]) -> [((id: String, isRepeat: Bool), PlannedActivity)] {
        var seen: [String: Int] = [:]
        return activities.map { a in
            let base = "\(a.kind.rawValue)|\(a.title)"
            seen[base, default: 0] += 1
            let n = seen[base] ?? 1
            return (("\(base)|\(n)", n > 1), a)
        }
    }

    private static func kinds(in days: [DayRecord]) -> [KindCount] {
        ActivityKind.allCases.map { k in KindCount(kind: k, days: days.count { $0.activities.contains { $0.kind == k && $0.status == .done } }) }
            .filter { $0.days > 0 }.sorted { $0.days > $1.days }
    }

    /// The middle value. With an even count it takes the lower one, so it is always an amount that really happened.
    static func typical(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.sorted()[(values.count - 1) / 2]
    }

    static func clean(_ s: String) -> String {
        let plain = s.map { $0.isNewline || $0 == "{" || $0 == "}" ? " " : $0 }
        return String(String(plain).split(separator: " ").joined(separator: " ").prefix(60))
    }

    // MARK: Words

    /// "5 of 6 logged breakfasts"
    public static func count(_ n: Int, of total: Int, _ thing: String) -> String {
        "\(n) of \(total) logged \(total == 1 ? thing : thing == "lunch" ? "lunches" : thing + "s")"
    }

    static func measure(_ quantity: Double, _ unit: String) -> String {
        "\(quantity.formatted(.number.precision(.fractionLength(0...2)))) \(unit)"
    }

    /// Everything that happened at least twice, as phrases with their counts. This is all DeepSeek is ever sent.
    public var facts: [String] {
        var out: [String] = []
        for s in slots {
            for f in s.foods.prefix(3) where f.times >= 2 {
                out.append("\(Self.clean(f.item.name)) in \(Self.count(f.times, of: s.meals, s.slot.name.lowercased())) (typically \(Self.clean(Self.measure(f.item.quantity, f.item.unit))))")
            }
        }
        for e in extras.prefix(3) where e.days >= 2 { out.append("\(Self.clean(e.food.name)) as an extra on \(Self.count(e.days, of: loggedDays, "day"))") }
        for k in kinds where k.days >= 2 { out.append("\(k.kind.name) on \(Self.count(k.days, of: loggedDays, "day"))") }
        for d in weekdays {
            for k in d.kinds where k.days >= 2 { out.append("\(k.kind.name) on \(Self.count(k.days, of: d.logged, d.weekday.name))") }
        }
        return Array(out.prefix(20))
    }

    /// Fewer logged days than this describe a couple of days, not a habit.
    public static let enoughDays = 3
    public var isEnough: Bool { loggedDays >= Self.enoughDays }

    /// The summary without any AI.
    public var summary: String {
        guard isEnough else {
            return loggedDays == 0 ? "Nothing is logged here yet." : "Only \(loggedDays) day\(loggedDays == 1 ? " is" : "s are") logged here, too few to call anything usual."
        }
        var out: [String] = []
        for s in slots where s.meals >= Self.enoughDays {
            let often = s.foods.filter { Self.isTypical($0.times, of: s.meals) }.prefix(4).map { Self.clean($0.item.name) }
            if !often.isEmpty {
                out.append("\(s.slot.name) was mostly \(often.formatted(.list(type: .and).locale(Self.english))).")
            } else {
                out.append("\(s.slot.name) varied, with \(s.foods.count) different foods over \(s.meals) meals.")
            }
        }
        if let e = extras.first, e.days >= 2 { out.append("\(Self.clean(e.food.name)) was an extra on \(e.days) days.") }
        if !kinds.isEmpty {
            out.append("Activity: " + kinds.map { "\($0.kind.name.lowercased()) on \($0.days) day\($0.days == 1 ? "" : "s")" }.formatted(.list(type: .and).locale(Self.english)) + ".")
        }
        return out.isEmpty ? "Not enough of any one meal or activity is logged to call it usual." : out.joined(separator: " ")
    }

    private static let english = Locale(identifier: "en_US")

    /// At least three times and at least six in ten.
    static func isTypical(_ times: Int, of total: Int) -> Bool { times >= 3 && times * 10 >= total * 6 }
}

// MARK: - Suggestions

/// One line of what accepting a suggestion would change.
public struct UsualChange: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable { case add, change, remove }
    public var kind: Kind
    public var text: String
    public var evidence: String
    public var id: String { "\(kind)|\(text)" }
}

public struct MealSuggestion: Hashable, Sendable, Identifiable {
    public var meal: Meal
    public var changes: [UsualChange]
    /// Foods already in the usual meal that stay as they are.
    public var kept: [String]
    public var id: MealSlot { meal.slot }
}

public struct ActivitySuggestion: Hashable, Sendable, Identifiable {
    public var weekday: Weekday
    public var activities: [PlannedActivity]
    public var changes: [UsualChange]
    public var kept: [String]
    public var id: Weekday { weekday }
}

public extension Usuals {
    static let enoughMeals = 4
    static let enoughWeekdays = 3

    /// Slots where what was eaten differs from the usual meal, with enough logged to say so.
    /// The latest meals have to agree, or a usual changed last week would be argued back to the old one.
    func mealSuggestions(for week: UsualWeek) -> [MealSuggestion] {
        slots.compactMap { s in
            guard s.meals >= Self.enoughMeals else { return nil }
            let thing = s.slot.name.lowercased()
            let usual = week.meals.first { $0.slot == s.slot } ?? Meal(slot: s.slot, items: [])
            let recent = s.plates.suffix(3).reduce(into: Set<String>()) { $0.formUnion($1) }
            var items: [MealItem] = [], changes: [UsualChange] = [], kept: [String] = []
            for old in usual.items {
                let seen = s.foods.first { $0.id == Self.key(old) }
                let times = seen?.times ?? 0
                let evidence = "In \(Self.count(times, of: s.meals, thing))"
                // Something eaten now and then stays; only what is hardly ever ticked goes.
                if times * 4 <= s.meals, !recent.contains(Self.key(old)) {
                    changes.append(UsualChange(kind: .remove, text: old.name, evidence: evidence))
                    continue
                }
                var item = old
                // Two lines of one food can't be told apart from the total, so leave those alone.
                let alone = usual.items.count { Self.key($0) == Self.key(old) } == 1
                if alone, let seen, Self.isTypical(times, of: s.meals),
                   [seen.item.quantity, seen.latestAmount].allSatisfy({ abs($0 - old.quantity) > old.quantity * 0.1 }) {
                    item.setQuantity(seen.item.quantity)
                    changes.append(UsualChange(kind: .change, text: "\(old.name), \(Self.measure(old.quantity, old.unit)) to \(Self.measure(item.quantity, item.unit))", evidence: evidence))
                } else {
                    kept.append(old.name)
                }
                items.append(item)
            }
            let known = Set(usual.items.map(Self.key))
            for f in s.foods where Self.isTypical(f.times, of: s.meals) && recent.contains(f.id) && !known.contains(f.id) {
                items.append(f.item)
                changes.append(UsualChange(kind: .add, text: "\(f.item.name), \(Self.measure(f.item.quantity, f.item.unit))", evidence: "In \(Self.count(f.times, of: s.meals, thing))"))
            }
            guard !changes.isEmpty, !items.isEmpty else { return nil }
            // Olive oil at every dinner is not a dinner: the result has to be most of what was on the plate.
            let suggested = Set(items.map(Self.key))
            let covered = s.plates.map { Double($0.intersection(suggested).count) / Double($0.count) }.reduce(0, +) / Double(s.plates.count)
            guard covered >= 0.6 else { return nil }
            let sameFoods = changes.allSatisfy { $0.kind == .change }
            return MealSuggestion(meal: Meal(slot: s.slot, title: sameFoods ? usual.title : nil, items: items.map { $0.freshCopy() }), changes: changes, kept: kept)
        }
    }

    /// Weekdays where something regular is missing from the usual week or has another length.
    /// Doing less than planned never leads to a suggestion by itself: a plan can be a wish.
    func activitySuggestions(for week: UsualWeek) -> [ActivitySuggestion] {
        weekdays.compactMap { d in
            guard d.logged >= Self.enoughWeekdays else { return nil }
            func evidence(_ n: Int) -> String { "On \(Self.count(n, of: d.logged, d.weekday.name))" }
            let usual = Self.keyed(week.activities(on: d.weekday))
            let known = Set(usual.map(\.0.id))
            let new = d.activities.filter { Self.isTypical($0.times, of: d.logged) && $0.isCurrent && !known.contains($0.id) }
            var out: [PlannedActivity] = [], changes: [UsualChange] = [], kept: [String] = []
            for (k, old) in usual {
                let seen = d.activities.first { $0.id == k.id }
                if seen == nil, !new.isEmpty {
                    changes.append(UsualChange(kind: .remove, text: Self.name(old, k.isRepeat), evidence: evidence(0)))
                    continue
                }
                var a = old
                if let seen, Self.isTypical(seen.times, of: d.logged), [seen.activity.minutes, seen.latestMinutes].allSatisfy({ abs($0 - old.minutes) >= 10 }) {
                    a.minutes = seen.activity.minutes
                    changes.append(UsualChange(kind: .change, text: "\(Self.name(old, k.isRepeat)), \(old.minutes) to \(a.minutes) min", evidence: evidence(seen.times)))
                } else {
                    kept.append(Self.name(old, k.isRepeat))
                }
                out.append(a)
            }
            for n in new {
                out.append(n.activity)
                changes.append(UsualChange(kind: .add, text: "\(Self.name(n.activity, n.isRepeat)), \(n.activity.minutes) min", evidence: evidence(n.times)))
            }
            guard !changes.isEmpty else { return nil }
            return ActivitySuggestion(weekday: d.weekday, activities: out.map { $0.freshCopy() }, changes: changes, kept: kept)
        }
    }

    /// A second one on the same day is told apart from the first.
    static func name(_ a: PlannedActivity, _ isRepeat: Bool) -> String { isRepeat ? "\(a.title) again" : a.title }
}

public extension UsualWeek {
    func replacing(_ meal: Meal) -> UsualWeek {
        var week = self
        week.meals = MealSlot.allCases.compactMap { s in s == meal.slot ? meal.freshCopy() : meals.first { $0.slot == s } }
        return week
    }

    func replacing(_ activities: [PlannedActivity], on weekday: Weekday) -> UsualWeek {
        var week = self
        week.days.removeAll { $0.weekday == weekday }
        week.days.append(ActivityTemplate(weekday: weekday, activities: activities.map { $0.freshCopy() }))
        return week
    }
}

// MARK: - Having it again

/// Puts food from the past on a day's plan, unticked: only the person knows whether it was eaten.
public struct MealReuse: Hashable, Sendable {
    var before: Meal?
    public private(set) var after: Meal

    private init(before: Meal?, after: Meal) {
        self.before = before
        self.after = after
    }

    /// Adds what isn't in the meal yet. Nil when all of it already is.
    public init?(adding items: [MealItem], to slot: MealSlot, of day: DayRecord) {
        before = day.meal(slot)
        after = before ?? Meal(slot: slot, items: [])
        let known = Set(after.items.map(Usuals.key))
        let new = items.filter { !known.contains(Usuals.key($0)) }
        guard !new.isEmpty else { return nil }
        after.items += new.map { $0.freshCopy() }
        after.skipped = false
    }

    /// Takes the place of an untouched usual meal. A meal that was changed or started only gets what it's missing.
    public init?(_ past: Usuals.PastMeal, in slot: MealSlot, of day: DayRecord, usual: UsualWeek) {
        let now = day.meal(slot) ?? Meal(slot: slot, items: [])
        let same = usual.meals.first { $0.slot == slot }.map(now.samePlan) ?? false
        guard !now.hasAnyCheck, now.items.isEmpty || same else {
            self.init(adding: past.items, to: slot, of: day)
            return
        }
        func amounts(_ items: [MealItem]) -> [String: Double] { Dictionary(items.map { (Usuals.key($0), $0.quantity) }, uniquingKeysWith: +) }
        guard now.skipped || amounts(now.items) != amounts(past.items) else { return nil }
        self.init(before: day.meal(slot), after: Meal(slot: slot, title: past.title, items: past.items.map { $0.freshCopy() }))
    }

    public func apply(to day: inout DayRecord) { Self.put(after, in: &day) }

    /// Puts the old meal back, or only takes the added food out when something was ticked or changed since.
    public func undo(in day: inout DayRecord) {
        guard var now = day.meal(after.slot) else { return }
        if now == after {
            Self.put(before ?? Meal(slot: after.slot, items: []), in: &day)
        } else {
            let old = Set((before?.items ?? []).map(\.id)), added = Set(after.items.map(\.id)).subtracting(old)
            now.items.removeAll { added.contains($0.id) && !$0.isChecked }
            Self.put(now, in: &day)
        }
    }

    private static func put(_ meal: Meal, in day: inout DayRecord) {
        if let i = day.meals.firstIndex(where: { $0.slot == meal.slot }) {
            day.meals[i] = meal
        } else {
            day.meals = MealSlot.allCases.compactMap { s in s == meal.slot ? meal : day.meal(s) }
        }
    }
}
