import CryptoKit
import Foundation

// MARK: - Food

public struct Macros: Codable, Hashable, Sendable {
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double

    public init(kcal: Double = 0, protein: Double = 0, carbs: Double = 0, fat: Double = 0) {
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }

    public static let zero = Macros()

    public static func + (a: Macros, b: Macros) -> Macros {
        Macros(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat)
    }

    public static func * (a: Macros, k: Double) -> Macros {
        Macros(kcal: a.kcal * k, protein: a.protein * k, carbs: a.carbs * k, fat: a.fat * k)
    }
}

public extension Sequence where Element == Macros {
    var total: Macros { reduce(.zero, +) }
}

/// A saved food: macros for a reference amount.
public struct Food: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var quantity: Double
    public var unit: String
    public var macros: Macros
    /// Set for scanned products, so the next scan finds it without a lookup.
    public var barcode: String?
    /// Set when the numbers are a guess from the food's name.
    public var estimated: Bool?

    public init(id: UUID = UUID(), name: String, quantity: Double, unit: String, macros: Macros, barcode: String? = nil, estimated: Bool? = nil) {
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.macros = macros
        self.barcode = barcode
        self.estimated = estimated
    }

    public func macros(for amount: Double) -> Macros {
        quantity > 0 ? macros * (amount / quantity) : .zero
    }
}

public enum MealSlot: String, Codable, CaseIterable, Sendable, Identifiable {
    case breakfast, lunch, snack, dinner
    public var id: String { rawValue }
    public var name: String { rawValue.capitalized }
}

/// One ingredient line in a meal. `eaten` is nil until it is checked off.
public struct MealItem: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var quantity: Double
    public var unit: String
    /// Macros for the planned quantity.
    public var macros: Macros
    public var eaten: Double?
    /// Set when nobody knows the macros yet. Shown as unknown, never as 0 kcal.
    public var macrosUnknown: Bool?
    /// Set when the macros are a guess rather than read from a label or product.
    public var estimated: Bool?

    public init(id: UUID = UUID(), name: String, quantity: Double, unit: String = "g", macros: Macros, eaten: Double? = nil, macrosUnknown: Bool? = nil, estimated: Bool? = nil) {
        self.macrosUnknown = macrosUnknown
        self.estimated = estimated
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.macros = macros
        self.eaten = eaten
    }

    public var isChecked: Bool { eaten != nil }

    public var eatenMacros: Macros {
        guard let eaten else { return .zero }
        return quantity > 0 ? macros * (eaten / quantity) : macros
    }

    /// Changes the planned amount and scales its macros to match.
    public mutating func setQuantity(_ new: Double) {
        guard new > 0 else { return }
        if quantity > 0 { macros = macros * (new / quantity) }
        quantity = new
    }

    public func freshCopy() -> MealItem {
        MealItem(name: name, quantity: quantity, unit: unit, macros: macros, macrosUnknown: macrosUnknown, estimated: estimated)
    }
}

public struct Meal: Codable, Hashable, Sendable, Identifiable {
    public var slot: MealSlot
    public var title: String?
    public var items: [MealItem]
    public var skipped: Bool

    public var id: String { slot.rawValue }

    public init(slot: MealSlot, title: String? = nil, items: [MealItem], skipped: Bool = false) {
        self.slot = slot
        self.title = title
        self.items = items
        self.skipped = skipped
    }

    public var planned: Macros { items.map(\.macros).total }
    public var eaten: Macros { items.map(\.eatenMacros).total }
    public var hasAnyCheck: Bool { items.contains(where: \.isChecked) }
    public var isComplete: Bool { !items.isEmpty && items.allSatisfy(\.isChecked) }
    /// Nothing left to ask about this meal.
    public var isSettled: Bool { skipped || items.isEmpty || isComplete }

    /// Same food in the same planned amounts, whatever has been eaten.
    public func samePlan(as other: Meal) -> Bool {
        title == other.title && items.count == other.items.count
            && zip(items, other.items).allSatisfy { $0.name == $1.name && $0.quantity == $1.quantity && $0.unit == $1.unit && $0.macros == $1.macros }
    }

    public func freshCopy() -> Meal {
        Meal(slot: slot, title: title, items: items.map { $0.freshCopy() })
    }
}

/// Food eaten on top of the plan ("any excess").
public struct ExtraFood: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var amount: String
    public var macros: Macros
    public var estimated: Bool

    public init(id: UUID = UUID(), name: String, amount: String = "", macros: Macros, estimated: Bool = false) {
        self.id = id
        self.name = name
        self.amount = amount
        self.macros = macros
        self.estimated = estimated
    }
}

// MARK: - Activity

public enum ActivityKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case strength, walk, run, bike, swim
    case hike, row, elliptical, stairs, hiit, dance, yoga, pilates, stretch
    /// Anything else, under the name the person gave it.
    case other
    public var id: String { rawValue }

    /// A kind from newer data still reads, as "other".
    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }

    public var name: String {
        switch self {
        case .strength: "Strength"
        case .walk: "Dog walk"
        case .run: "Run"
        case .bike: "Bike"
        case .swim: "Swim"
        case .hike: "Hike"
        case .row: "Rowing"
        case .elliptical: "Elliptical"
        case .stairs: "Stairs"
        case .hiit: "Intervals"
        case .dance: "Dance"
        case .yoga: "Yoga"
        case .pilates: "Pilates"
        case .stretch: "Stretching"
        case .other: "Other activity"
        }
    }
    public var symbol: String {
        switch self {
        case .strength: "dumbbell.fill"
        case .walk: "dog.fill"
        case .run: "figure.run"
        case .bike: "figure.outdoor.cycle"
        case .swim: "figure.pool.swim"
        case .hike: "figure.hiking"
        case .row: "figure.rower"
        case .elliptical: "figure.elliptical"
        case .stairs: "figure.stair.stepper"
        case .hiit: "figure.highintensity.intervaltraining"
        case .dance: "figure.dance"
        case .yoga: "figure.yoga"
        case .pilates: "figure.pilates"
        case .stretch: "figure.flexibility"
        case .other: "figure.mixed.cardio"
        }
    }
    public var isCardio: Bool {
        switch self {
        case .run, .bike, .swim, .hike, .row, .elliptical, .stairs, .hiit, .dance: true
        case .strength, .walk, .yoga, .pilates, .stretch, .other: false
        }
    }
}

public enum Focus: String, Codable, CaseIterable, Sendable, Identifiable {
    case chestTriceps, backBiceps, lowerCore, fullBody
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .chestTriceps: "Chest + Triceps"
        case .backBiceps: "Back + Biceps"
        case .lowerCore: "Lower + Core"
        case .fullBody: "Full body"
        }
    }
    /// Tonal muscle group names, main movers first.
    public var muscles: [String] {
        switch self {
        case .chestTriceps: ["Chest", "Triceps", "Shoulders"]
        case .backBiceps: ["Back", "Biceps"]
        case .lowerCore: ["Quads", "Glutes", "Hamstrings", "Abs", "Obliques"]
        case .fullBody: ["Quads", "Chest", "Back", "Glutes", "Shoulders", "Abs"]
        }
    }
}

public enum ActivityStatus: String, Codable, Sendable { case planned, done, skipped }

public struct Completion: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable { case manual, health, tonal }
    public var source: Source
    public var externalID: String?
    /// Every recording of this session, so the Watch's copy is still known when Tonal can't be reached.
    public var recordIDs: [String]?
    public var minutes: Double?
    public var kcal: Double?
    public var km: Double?

    public var allIDs: Set<String> { Set((recordIDs ?? []) + [externalID].compactMap { $0 }) }

    public init(source: Source, externalID: String? = nil, recordIDs: [String]? = nil, minutes: Double? = nil, kcal: Double? = nil, km: Double? = nil) {
        self.recordIDs = recordIDs
        self.source = source
        self.externalID = externalID
        self.minutes = minutes
        self.kcal = kcal
        self.km = km
    }
}

public struct PlannedActivity: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: ActivityKind
    public var focus: Focus?
    public var minutes: Int
    /// Minutes after midnight; nil uses the usual time for this kind.
    public var startMinute: Int?
    public var status: ActivityStatus
    public var completion: Completion?
    public var workout: TonalDraft?
    /// Any mix of muscles, used when no preset focus fits.
    public var muscles: [String]?
    /// The person's own name for it.
    public var name: String?
    public var style: WorkoutStyle?
    /// The Tonal program this session belongs to.
    public var programID: String?

    public init(id: UUID = UUID(), kind: ActivityKind, focus: Focus? = nil, minutes: Int, startMinute: Int? = nil,
                status: ActivityStatus = .planned, completion: Completion? = nil, workout: TonalDraft? = nil,
                muscles: [String]? = nil, name: String? = nil, style: WorkoutStyle? = nil, programID: String? = nil) {
        self.programID = programID
        self.muscles = muscles
        self.name = name
        self.style = style
        self.id = id
        self.kind = kind
        self.focus = focus
        self.minutes = minutes
        self.startMinute = startMinute
        self.status = status
        self.completion = completion
        self.workout = workout
    }

    public var title: String {
        let own = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch kind {
        case .strength: return !own.isEmpty ? own : focus?.name ?? Muscle.title(muscles ?? [])
        case .other: return own.isEmpty ? kind.name : own
        default: return kind.name
        }
    }

    struct Plan: Hashable {
        var kind: ActivityKind, focus: Focus?, minutes: Int, startMinute: Int?
        var muscles: [String]?, name: String?, style: WorkoutStyle?, exercises: [ExercisePick]?
    }
    var plan: Plan {
        Plan(kind: kind, focus: focus, minutes: minutes, startMinute: startMinute, muscles: muscles, name: name, style: style,
             exercises: workout?.custom == true ? workout?.exercises : nil)
    }
    /// Only true once the workout is really on the machine, so nobody without a Tonal is told to use one.
    public var isOnTonal: Bool { workout?.tonalID != nil }

    /// A hand-made workout comes along, unsent. An automatic one is drafted again for its own day.
    public func freshCopy() -> PlannedActivity {
        PlannedActivity(kind: kind, focus: focus, minutes: minutes, startMinute: startMinute,
                        workout: workout?.custom == true ? workout?.unsent : nil, muscles: muscles, name: name, style: style)
    }
}

extension PlannedActivity {
    /// Written out so a focus from newer data reads as none instead of making the whole day unreadable.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), kind: try c.decode(ActivityKind.self, forKey: .kind),
                  focus: try c.decodeIfPresent(String.self, forKey: .focus).flatMap(Focus.init(rawValue:)),
                  minutes: try c.decode(Int.self, forKey: .minutes), startMinute: try c.decodeIfPresent(Int.self, forKey: .startMinute),
                  status: try c.decode(ActivityStatus.self, forKey: .status), completion: try c.decodeIfPresent(Completion.self, forKey: .completion),
                  workout: try c.decodeIfPresent(TonalDraft.self, forKey: .workout), muscles: try c.decodeIfPresent([String].self, forKey: .muscles),
                  name: try c.decodeIfPresent(String.self, forKey: .name), style: try c.decodeIfPresent(WorkoutStyle.self, forKey: .style),
                  programID: try c.decodeIfPresent(String.self, forKey: .programID))
    }
}

// MARK: - Day

public struct CheckIn: Codable, Hashable, Sendable {
    public var waterLiters: Double?
    public var sleep: String?
    public var stress: String?
    public var feeling: String?
    public init(waterLiters: Double? = nil, sleep: String? = nil, stress: String? = nil, feeling: String? = nil) {
        self.waterLiters = waterLiters
        self.sleep = sleep
        self.stress = stress
        self.feeling = feeling
    }
}

/// The day's own copy of the plan plus everything that happened. Editing the usual week
/// never touches one of these, so history stays as it was.
public struct DayRecord: Codable, Hashable, Sendable, Identifiable {
    public var day: DayKey
    public var meals: [Meal]
    public var activities: [PlannedActivity]
    public var extras: [ExtraFood]
    public var checkIn: CheckIn?
    public var closed: Bool
    /// Recorded workouts the user said do not count. A sync must never tick them again.
    public var rejectedWorkouts: [String]?
    /// What the automatic plan last put here. Anything that still matches may be replanned; anything else is the person's own.
    public var autoMeals: [Meal]?
    public var autoActivities: [PlannedActivity]?

    public var id: String { day.description }

    public init(day: DayKey, meals: [Meal], activities: [PlannedActivity], extras: [ExtraFood] = [],
                checkIn: CheckIn? = nil, closed: Bool = false) {
        self.day = day
        self.meals = meals
        self.activities = activities
        self.extras = extras
        self.checkIn = checkIn
        self.closed = closed
    }

    public var planned: Macros { meals.map(\.planned).total }
    public var eaten: Macros { meals.map(\.eaten).total + extras.map(\.macros).total }

    public func meal(_ slot: MealSlot) -> Meal? { meals.first { $0.slot == slot } }

    public mutating func update(_ slot: MealSlot, _ change: (inout Meal) -> Void) {
        guard let i = meals.firstIndex(where: { $0.slot == slot }) else { return }
        change(&meals[i])
    }

    /// Moves this day to a changed usual week, piece by piece. Meals and activities follow only where they
    /// still matched the old one, so one-off changes, logged food and built workouts all stay.
    public func following(_ new: UsualWeek, insteadOf old: UsualWeek) -> DayRecord {
        guard !closed else { return self }
        var out = self
        for i in out.meals.indices {
            let mine = out.meals[i]
            guard !mine.skipped, !mine.hasAnyCheck, let was = old.meals.first(where: { $0.slot == mine.slot }), mine.samePlan(as: was),
                  let now = new.meals.first(where: { $0.slot == mine.slot }), !now.samePlan(as: was) else { continue }
            out.meals[i] = now.freshCopy()
        }
        let was = old.activities(on: day.weekday), now = new.activities(on: day.weekday)
        if activities.map(\.plan) == was.map(\.plan), was.map(\.plan) != now.map(\.plan),
           activities.allSatisfy({ $0.status == .planned && ($0.workout == nil || $0.workout == $0.workout?.unsent && $0.workout?.custom == true) }) {
            out.activities = now.map { $0.freshCopy() }
        }
        return out
    }

    /// Ticks or unticks an activity by hand. Unticking a synced one remembers which recording to ignore.
    public mutating func setStatus(_ status: ActivityStatus, activity id: UUID) {
        guard let i = activities.firstIndex(where: { $0.id == id }), activities[i].status != status else { return }
        if status != .done { reject(activities[i]) }
        activities[i].status = status
        activities[i].completion = status == .done ? Completion(source: .manual) : nil
    }

    private mutating func reject(_ a: PlannedActivity) {
        guard let ids = a.completion?.allIDs, !ids.isEmpty else { return }
        rejectedWorkouts = Set(rejectedWorkouts ?? []).union(ids).sorted()
    }

    /// Takes an activity off this day for good, so its recording doesn't bring it back.
    @discardableResult
    public mutating func remove(activity id: UUID) -> PlannedActivity? {
        guard let i = activities.firstIndex(where: { $0.id == id }) else { return nil }
        reject(activities[i])
        return activities.remove(at: i)
    }

    public mutating func eatAll(_ slot: MealSlot) {
        update(slot) { meal in
            meal.skipped = false
            for i in meal.items.indices where meal.items[i].eaten == nil {
                meal.items[i].eaten = meal.items[i].quantity
            }
        }
    }
}

// MARK: - Templates and profile

public struct ActivityTemplate: Codable, Hashable, Sendable {
    public var weekday: Weekday
    public var activities: [PlannedActivity]
    public init(weekday: Weekday, activities: [PlannedActivity]) {
        self.weekday = weekday
        self.activities = activities
    }
}

/// The usual week: what the sheet's "Meal Plan" and "Exercise Plan" tabs held.
public struct UsualWeek: Codable, Hashable, Sendable {
    public var meals: [Meal]
    public var days: [ActivityTemplate]

    public init(meals: [Meal], days: [ActivityTemplate]) {
        self.meals = meals
        self.days = days
    }

    public func activities(on weekday: Weekday) -> [PlannedActivity] {
        days.first { $0.weekday == weekday }?.activities ?? []
    }

    public func makeDay(_ day: DayKey) -> DayRecord {
        var record = DayRecord(day: day, meals: meals.map { $0.freshCopy() },
                               activities: activities(on: day.weekday).map { $0.freshCopy() })
        // The same ids every time, so a tap on a day that isn't saved yet finds its item.
        for m in record.meals.indices {
            for i in record.meals[m].items.indices { record.meals[m].items[i].id = Self.id("\(day)|\(record.meals[m].slot.rawValue)|\(i)") }
        }
        for i in record.activities.indices { record.activities[i].id = Self.id("\(day)|activity|\(i)") }
        return record
    }

    private static func id(_ seed: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(seed.utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

public enum ActivityLevel: String, Codable, CaseIterable, Sendable { case sitting, light, active, veryActive }
public enum GoalKind: String, Codable, CaseIterable, Sendable { case lose, keep, gain }

public enum Sex: String, Codable, CaseIterable, Sendable { case male, female }

public struct Profile: Codable, Hashable, Sendable {
    public var name: String
    public var sex: Sex
    public var heightCm: Double
    public var startWeightKg: Double?
    public var goalWeightKg: Double?
    public var goalBodyFat: Double?
    public var kcalTarget: Double
    public var proteinShare: Double
    public var carbsShare: Double
    public var fatShare: Double
    public var activity: ActivityLevel?
    public var goal: GoalKind?
    /// Always positive; `goal` gives the direction.
    public var paceKgPerWeek: Double?
    public var stepTarget: Int?
    public var birthYear: Int?
    /// Foods the automatic plan leaves out, in the person's own words.
    public var avoids: [String]?

    public init(name: String = "", sex: Sex = .male, heightCm: Double = 170, startWeightKg: Double? = nil,
                goalWeightKg: Double? = nil, goalBodyFat: Double? = nil, kcalTarget: Double = 2000,
                proteinShare: Double = 0.4, carbsShare: Double = 0.3, fatShare: Double = 0.3) {
        self.name = name
        self.sex = sex
        self.heightCm = heightCm
        self.startWeightKg = startWeightKg
        self.goalWeightKg = goalWeightKg
        self.goalBodyFat = goalBodyFat
        self.kcalTarget = kcalTarget
        self.proteinShare = proteinShare
        self.carbsShare = carbsShare
        self.fatShare = fatShare
    }

    public var target: Macros {
        Macros(kcal: kcalTarget, protein: kcalTarget * proteinShare / 4,
               carbs: kcalTarget * carbsShare / 4, fat: kcalTarget * fatShare / 9)
    }
}

public struct BodyMeasurement: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var day: DayKey
    /// True when the sheet's date was incomplete and the day was inferred from its position.
    public var dateEstimated: Bool
    public var neck: Double?
    public var chest: Double?
    public var underBust: Double?
    public var stomach: Double?
    public var hip: Double?
    public var thigh: Double?
    public var bicep: Double?
    public var weightKg: Double?

    public init(id: UUID = UUID(), day: DayKey, dateEstimated: Bool = false, neck: Double? = nil, chest: Double? = nil,
                underBust: Double? = nil, stomach: Double? = nil, hip: Double? = nil, thigh: Double? = nil,
                bicep: Double? = nil, weightKg: Double? = nil) {
        self.id = id
        self.day = day
        self.dateEstimated = dateEstimated
        self.neck = neck
        self.chest = chest
        self.underBust = underBust
        self.stomach = stomach
        self.hip = hip
        self.thigh = thigh
        self.bicep = bicep
        self.weightKg = weightKg
    }

    public static let fields: [(name: String, path: WritableKeyPath<BodyMeasurement, Double?> & Sendable)] = [
        ("Neck", \.neck), ("Chest", \.chest), ("Under bust", \.underBust), ("Stomach", \.stomach),
        ("Hip", \.hip), ("Thigh", \.thigh), ("Bicep", \.bicep),
    ]

    public func navyBodyFat(sex: Sex, heightCm: Double) -> Double? {
        guard let neck, let stomach else { return nil }
        return BodyFat.navy(sex: sex, heightCm: heightCm, neckCm: neck, waistCm: stomach, hipCm: hip)
    }
}

public enum BodyFat {
    /// US Navy circumference formula, the one behind the sheet's "Body Fat %" row.
    public static func navy(sex: Sex, heightCm h: Double, neckCm n: Double, waistCm w: Double, hipCm: Double?) -> Double? {
        let density: Double
        switch sex {
        case .male:
            guard h > 0, w > n else { return nil }
            density = 1.0324 - 0.19077 * log10(w - n) + 0.15456 * log10(h)
        case .female:
            guard h > 0, let hip = hipCm, w + hip > n else { return nil }
            density = 1.29579 - 0.35004 * log10(w + hip - n) + 0.22100 * log10(h)
        }
        let percent = 495 / density - 450
        return percent.isFinite && (2...70).contains(percent) ? percent : nil
    }
}

// MARK: - Reminders

public struct Schedule: Codable, Hashable, Sendable {
    /// Minutes after midnight.
    public var breakfast: Int
    public var lunch: Int
    public var snack: Int
    public var dinner: Int
    public var strength: Int
    public var cardio: Int
    public var walk: Int
    public var closeOut: Int
    public var remindMeals: Bool
    public var remindActivities: Bool
    public var remindWeekly: Bool
    public var remindCloseOut: Bool
    /// Later additions. Optional: older data lacks it. Read it through `options`.
    var more: ReminderOptions?

    public init(breakfast: Int = 8 * 60, lunch: Int = 12 * 60 + 30, snack: Int = 16 * 60, dinner: Int = 19 * 60,
                strength: Int = 6 * 60 + 45, cardio: Int = 9 * 60, walk: Int = 17 * 60 + 30, closeOut: Int = 21 * 60,
                remindMeals: Bool = true, remindActivities: Bool = true, remindWeekly: Bool = true, remindCloseOut: Bool = true) {
        self.breakfast = breakfast
        self.lunch = lunch
        self.snack = snack
        self.dinner = dinner
        self.strength = strength
        self.cardio = cardio
        self.walk = walk
        self.closeOut = closeOut
        self.remindMeals = remindMeals
        self.remindActivities = remindActivities
        self.remindWeekly = remindWeekly
        self.remindCloseOut = remindCloseOut
    }

    public func start(of slot: MealSlot) -> Int {
        switch slot {
        case .breakfast: breakfast
        case .lunch: lunch
        case .snack: snack
        case .dinner: dinner
        }
    }

    public func start(of activity: PlannedActivity) -> Int {
        if let own = activity.startMinute { return own }
        switch activity.kind {
        case .strength: return strength
        case .walk: return walk
        default: return cardio
        }
    }
}
