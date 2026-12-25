import Foundation

/// The one thing the home screen, the widget and the evening reminder agree on.
public enum NextUp: Hashable, Sendable {
    case weighIn
    case activity(PlannedActivity, late: Bool)
    case meal(MealSlot)
    case planNextWeek
    case measure
    case closeDay
    /// Nothing is due; this is what comes next and when.
    case upcomingMeal(MealSlot, minute: Int)
    case upcomingActivity(PlannedActivity, minute: Int)
    /// The plan is empty: a new phone, or a day with nothing on it.
    case emptyPlan
    case allDone

    /// Stable key so "Later" can hide one card for the rest of the day.
    public var key: String {
        switch self {
        case .weighIn: "weighIn"
        case .activity(let a, _), .upcomingActivity(let a, _): "activity-\(a.id)"
        case .meal(let s), .upcomingMeal(let s, _): "meal-\(s.rawValue)"
        case .planNextWeek: "planNextWeek"
        case .measure: "measure"
        case .closeDay: "closeDay"
        case .emptyPlan: "emptyPlan"
        case .allDone: "allDone"
        }
    }
}

public struct NextUpContext: Codable, Hashable, Sendable {
    public var today: DayRecord
    public var schedule: Schedule
    public var lastWeighIn: DayKey?
    public var lastMeasured: DayKey?
    public var nextWeekPlanned: Bool
    /// Keys the user pushed back with "Later" today.
    public var later: Set<String>
    /// Whether a usual week exists, so a blank day is a day off and not a new phone. Optional: older widget files lack it.
    public var hasUsual: Bool?

    public init(today: DayRecord, schedule: Schedule, lastWeighIn: DayKey? = nil, lastMeasured: DayKey? = nil,
                nextWeekPlanned: Bool = false, later: Set<String> = [], hasUsual: Bool? = nil) {
        self.today = today
        self.schedule = schedule
        self.lastWeighIn = lastWeighIn
        self.lastMeasured = lastMeasured
        self.nextWeekPlanned = nextWeekPlanned
        self.later = later
        self.hasUsual = hasUsual
    }
}

public enum NextUpEngine {
    /// A card appears this long before its time.
    public static let lead = 30
    static let morning = 5 * 60
    static let noon = 12 * 60
    static let planningOpens = 16 * 60

    public static func next(_ c: NextUpContext, minute now: Int) -> NextUp {
        let first = candidates(c, minute: now)
        if let card = first.first(where: { !c.later.contains($0.key) }) { return card }
        if isEmpty(c.today) { return c.hasUsual == true ? .allDone : .emptyPlan }
        // "Later" only reorders: when everything left was pushed back, show it rather than claim the day is done.
        return first.first ?? .allDone
    }

    /// Nothing planned. Extras are eaten, not planned, so they don't count.
    public static func isEmpty(_ day: DayRecord) -> Bool {
        day.meals.allSatisfy(\.items.isEmpty) && day.activities.isEmpty
    }

    static func candidates(_ c: NextUpContext, minute now: Int) -> [NextUp] {
        let s = c.schedule
        let day = c.today
        var out: [NextUp] = []

        if now >= morning, now < s.breakfast, isStale(c.lastWeighIn, on: day.day, after: 7) { out.append(.weighIn) }

        let current = currentMeal(day, s, now)
        let dinnerOpen = current == .dinner
        let planning = day.day.weekday == .sunday && !c.nextWeekPlanned && now >= planningOpens
        if planning, !dinnerOpen { out.append(.planNextWeek) }

        // Of everything due now, the most recent start wins, so a long workout never hides dinner.
        var due: [(start: Int, card: NextUp)] = []
        var late: [NextUp] = []
        for a in day.activities where a.status == .planned {
            let start = s.start(of: a)
            if now >= start - lead, now <= start + a.minutes + 60 {
                due.append((start, .activity(a, late: false)))
            } else if now > start + a.minutes + 60 {
                late.append(.activity(a, late: true))
            }
        }
        if let current, let meal = day.meal(current), !meal.isSettled {
            due.append((s.start(of: current), .meal(current)))
        }
        out += due.sorted { $0.start > $1.start }.map(\.card)

        if planning, dinnerOpen { out.append(.planNextWeek) }
        if day.day.weekday == s.options.measureWeekday, now >= s.options.measureCardOpens, now < s.options.measureCardCloses,
           isStale(c.lastMeasured, on: day.day, after: s.options.measureGap) { out.append(.measure) }
        if now >= s.closeOut, !day.closed, hasOpenEnds(day) { out.append(.closeDay) }
        if now < s.closeOut { out += late }

        var upcoming: [(start: Int, card: NextUp)] = []
        for a in day.activities where a.status == .planned && s.start(of: a) - lead > now {
            upcoming.append((s.start(of: a), .upcomingActivity(a, minute: s.start(of: a))))
        }
        for m in day.meals where !m.isSettled && s.start(of: m.slot) - lead > now {
            upcoming.append((s.start(of: m.slot), .upcomingMeal(m.slot, minute: s.start(of: m.slot))))
        }
        out += upcoming.sorted { $0.start < $1.start }.map(\.card)
        return out
    }

    /// The latest meal whose window has opened. Earlier ones stop asking and wait for the evening close-out.
    static func currentMeal(_ day: DayRecord, _ s: Schedule, _ now: Int) -> MealSlot? {
        guard now < s.closeOut else { return nil }
        return day.meals.filter { !$0.items.isEmpty && s.start(of: $0.slot) - lead <= now }
            .max { s.start(of: $0.slot) < s.start(of: $1.slot) }?.slot
    }

    public static func hasOpenEnds(_ day: DayRecord) -> Bool {
        day.meals.contains { !$0.isSettled } || day.activities.contains { $0.status == .planned }
    }

    static func isStale(_ last: DayKey?, on day: DayKey, after days: Int) -> Bool {
        guard let last else { return true }
        return last.days(until: day) >= days
    }

    /// Minutes at which the card can change, for the widget's timeline.
    public static func changePoints(_ c: NextUpContext) -> [Int] {
        let s = c.schedule
        var points: Set<Int> = [morning, noon, planningOpens, s.closeOut, s.breakfast, s.options.measureCardOpens, s.options.measureCardCloses]
        for m in c.today.meals { points.insert(s.start(of: m.slot) - lead) }
        for a in c.today.activities {
            points.insert(s.start(of: a) - lead)
            points.insert(s.start(of: a) + a.minutes + 61)
        }
        return points.filter { (1..<1440).contains($0) }.sorted()
    }
}

// MARK: - Reminders

public struct Reminder: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case meal, activity, planWeek, closeOut, measure, stale, summary, pickUp, signIn }
    public var id: String
    public var kind: Kind
    public var day: DayKey
    public var minute: Int
    public var title: String
    public var body: String
    /// Meal slot, activity id or data source, for the notification's action buttons.
    public var target: String
}

public enum ReminderPlanner {
    /// iOS keeps 64 pending notifications per app; stay clear of it so snoozes still fit.
    public static let cap = 56

    /// At most one reminder per item, only for things still open, soonest first.
    public static func reminders(days: [DayRecord], schedule: Schedule, now: DayKey, minute: Int, weekPlanned: (DayKey) -> Bool) -> [Reminder] {
        plan(days: days, schedule: schedule, now: now, minute: minute, facts: ReminderFacts(), weekPlanned: weekPlanned).reminders
    }

    public static func plan(days: [DayRecord], schedule s: Schedule, now: DayKey, minute: Int, facts: ReminderFacts, weekPlanned: (DayKey) -> Bool) -> ReminderPlan {
        var out: [Reminder] = []
        for d in days where d.day >= now && !d.closed {
            if s.remindMeals {
                // Breakfast and snack stay silent: the card on Today covers them.
                for slot in [MealSlot.lunch, .dinner] {
                    guard let meal = d.meal(slot), !meal.isSettled else { continue }
                    out.append(Reminder(id: "\(d.day)-meal-\(slot.rawValue)", kind: .meal, day: d.day, minute: s.start(of: slot),
                                        title: "\(slot.name) time", body: list(meal.items.map(\.name)), target: slot.rawValue))
                }
            }
            if s.remindActivities {
                for a in d.activities where a.status == .planned {
                    let start = s.start(of: a), at = max(0, start - s.options.activityLead)
                    let name = a.isOnTonal ? "\(a.title) on Tonal" : a.title
                    out.append(Reminder(id: "\(d.day)-activity-\(a.id)", kind: .activity, day: d.day, minute: at,
                                        title: at == start ? "\(name) starts now" : "\(name) at \(clock(start))",
                                        body: "\(a.minutes) min planned.", target: a.id.uuidString))
                }
            }
            if s.remindWeekly, d.day.weekday == .sunday, !weekPlanned(d.day.adding(1)) {
                out.append(Reminder(id: "\(d.day)-plan", kind: .planWeek, day: d.day, minute: 17 * 60,
                                    title: "Plan next week", body: "Check next week's workouts and meals.", target: d.day.adding(1).description))
            }
            if s.remindCloseOut, needsLog(d, lastFood: facts.lastFood) {
                out.append(Reminder(id: "\(d.day)-close", kind: .closeOut, day: d.day, minute: s.closeOut,
                                    title: "Log your day", body: logBody(d), target: d.day.description))
            }
        }
        return fit(out, days: days, schedule: s, now: now, minute: minute, facts: facts)
    }

    static func list(_ names: [String]) -> String {
        names.count > 4 ? names.prefix(3).joined(separator: ", ") + " and \(names.count - 3) more" : names.joined(separator: ", ")
    }

    public static func clock(_ minute: Int) -> String {
        let h = minute / 60 % 24, m = minute % 60
        let twelve = h % 12 == 0 ? 12 : h % 12
        return m == 0 ? "\(twelve) \(h < 12 ? "AM" : "PM")" : String(format: "%d:%02d %@", twelve, m, h < 12 ? "AM" : "PM")
    }
}
