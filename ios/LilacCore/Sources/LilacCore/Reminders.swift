import Foundation

// MARK: - Settings

public enum MeasureEvery: Int, Codable, CaseIterable, Sendable, Identifiable {
    /// Whole weeks, so the reminder stays on its weekday.
    case week = 7, twoWeeks = 14, month = 28
    public var id: Int { rawValue }
    public var name: String {
        switch self {
        case .week: "Every week"
        case .twoWeeks: "Every 2 weeks"
        case .month: "Monthly (every 4 weeks)"
        }
    }
}

/// Somewhere readings come from by themselves.
public enum DataSource: String, CaseIterable, Sendable, Identifiable {
    case weighIn, watch, tonal
    public var id: String { rawValue }
}

public struct QuietRule: Codable, Hashable, Sendable {
    public var on: Bool
    public var days: Int
    public init(on: Bool = true, days: Int) {
        self.on = on
        self.days = days
    }
}

/// Reminder choices added after the first version. Anything missing or unknown falls back to its default.
public struct ReminderOptions: Codable, Hashable, Sendable {
    /// Minutes before the start; 0 is when the activity is up.
    public var activityLead = 0
    public var measure = true
    public var measureWeekday = Weekday.sunday
    public var measureMinute = 9 * 60 + 30
    public var measureEvery = MeasureEvery.twoWeeks
    /// Set when the person changes the measuring plan, so the first reminder doesn't wait a whole interval.
    public var measureSince: DayKey?
    /// The weekly summary. After planning at 17:00 and before the evening log.
    public var summary = true
    public var summaryWeekday = Weekday.sunday
    public var summaryMinute = 20 * 60
    /// Keyed by `DataSource`, as text so a source this version doesn't know is kept.
    var quiet: [String: QuietRule] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey { case activityLead, measure, measureWeekday, measureMinute, measureEvery, measureSince, summary, summaryWeekday, summaryMinute, quiet }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ type: T.Type) -> T? { try? c.decode(type, forKey: key) }
        activityLead = min(max(read(.activityLead, Int.self) ?? activityLead, 0), 120)
        measure = read(.measure, Bool.self) ?? measure
        measureWeekday = read(.measureWeekday, Weekday.self) ?? measureWeekday
        measureMinute = min(max(read(.measureMinute, Int.self) ?? measureMinute, 0), 1439)
        measureEvery = read(.measureEvery, MeasureEvery.self) ?? measureEvery
        measureSince = read(.measureSince, DayKey.self)
        summary = read(.summary, Bool.self) ?? summary
        summaryWeekday = read(.summaryWeekday, Weekday.self) ?? summaryWeekday
        summaryMinute = min(max(read(.summaryMinute, Int.self) ?? summaryMinute, 0), 1439)
        quiet = read(.quiet, [String: QuietRule].self) ?? [:]
    }

    /// How long each source may stay silent before a reminder.
    public subscript(source: DataSource) -> QuietRule {
        get {
            var rule = quiet[source.rawValue] ?? QuietRule(days: source == .watch ? 3 : 7)
            rule.days = min(max(rule.days, 1), 90)
            return rule
        }
        set { quiet[source.rawValue] = newValue }
    }

    /// A few days early still counts, so measuring on Sunday doesn't cancel the next Saturday.
    var measureGap: Int { measureEvery.rawValue - 3 }

    /// The next measuring day, today included. Keeps the chosen interval even when one is missed.
    func nextMeasure(last: DayKey?, from today: DayKey) -> DayKey {
        let every = measureEvery.rawValue
        let start = [last?.adding(measureGap), measureSince].compactMap { $0 }.max() ?? DayKey(year: 2024, month: 1, day: 1)
        let first = start.adding((measureWeekday.rawValue - start.weekday.rawValue + 7) % 7)
        let behind = first.days(until: today)
        return behind <= 0 ? first : first.adding((behind + every - 1) / every * every)
    }

    /// The Today card stays up all morning, or for three hours after a later time.
    var measureCardCloses: Int { max(NextUpEngine.noon, measureMinute + 180) }
    var measureCardOpens: Int { measureMinute < NextUpEngine.noon ? NextUpEngine.morning : measureMinute - NextUpEngine.lead }
}

public extension Schedule {
    var options: ReminderOptions {
        get { more ?? ReminderOptions() }
        set { more = newValue }
    }
}

// MARK: - What is known right now

public enum LastReceived: Hashable, Sendable {
    /// Nobody could look, for example because the phone was locked. Never treated as "nothing came".
    case unknown
    case never
    case on(DayKey)
}

public struct ReminderFacts: Hashable, Sendable {
    public var lastMeasured: DayKey?
    public var received: [DataSource: LastReceived]
    /// The latest weigh-in really came from the Hume app.
    public var fromHume: Bool
    /// What the next weekly summary may say. Neutral when missing.
    public var summary: SummaryNote?
    /// The last day any food was logged. A day with nothing planned asks only people who log food.
    public var lastFood: DayKey?
    /// The last day anything was logged by hand, or the first day of use. Nil never pauses reminders.
    public var lastLogged: DayKey?
    /// Saved days before today.
    public var past: [DayRecord] = []
    /// The day Tonal ended the sign-in by itself. Nil while connected or disconnected by hand.
    public var tonalSignedOut: DayKey?
    /// The one-time reminders that were really scheduled.
    public var sent = SentReminders()

    public init(lastMeasured: DayKey? = nil, received: [DataSource: LastReceived] = [:], fromHume: Bool = false) {
        self.lastMeasured = lastMeasured
        self.received = received
        self.fromHume = fromHume
    }
}

/// Which one-time reminders were really scheduled, so each comes once and none is lost when its time passes unsent.
/// Saved on the phone. Holds only days and times, never a reading.
public struct SentReminders: Codable, Hashable, Sendable {
    struct Entry: Codable, Hashable, Sendable {
        /// The day it's about, such as the day a source went over its limit.
        var about: DayKey
        /// When the notification comes.
        var day: DayKey
        var minute: Int
    }
    /// Keyed by data source, or by the kind of note.
    var entries: [String: Entry] = [:]

    public init() {}

    private func cameDue(_ e: Entry, _ now: DayKey, _ minute: Int) -> Bool { (e.day, e.minute) <= (now, minute) }

    /// One about a later day covers this one too: the source was already silent then.
    func wasSent(_ key: String, about: DayKey, now: DayKey, minute: Int) -> Bool {
        entries[key].map { cameDue($0, now, minute) && $0.about >= about } ?? false
    }

    /// For reminders that were removed, or never shown because notifications are off.
    public func withoutWaiting(now: DayKey, minute: Int) -> SentReminders {
        var out = self
        out.entries = entries.filter { cameDue($0.value, now, minute) }
        return out
    }

    mutating func cancel(_ key: String, now: DayKey, minute: Int) {
        if let e = entries[key], !cameDue(e, now, minute) { entries[key] = nil }
    }
}

public struct ReminderPlan: Hashable, Sendable {
    public var reminders: [Reminder]
    /// What to remember once these are scheduled.
    public var sent = SentReminders()
    /// Whether the note about reminders running out still has something to say.
    public var warnsWhenOut = true
    /// Endings of ids that must stay as they are if they're already scheduled.
    var leave: [String]
    public func leavesAlone(_ id: String) -> Bool { leave.contains { id.hasSuffix($0) } }

    /// iOS keeps 64 pending notifications. `others` are the ones already taken; the farthest daily reminders give way.
    public func fitting(beside others: Int) -> [Reminder] {
        var extra = reminders.count - max(0, ReminderPlanner.systemLimit - others)
        return reminders.reversed().filter { r in
            guard extra > 0, !ReminderPlanner.isRare(r) else { return true }
            extra -= 1
            return false
        }.reversed()
    }
}

// MARK: - Planning

extension ReminderPlanner {
    static let perDay = 6
    /// The "gone quiet" note uses 10:00.
    private static let reserved = 10 * 60

    static let systemLimit = 64
    /// Days with something to log and nothing logged, before the daily reminders pause.
    static let ignoredDays = 3
    /// These are few and can be weeks away, so the nearer ones must not push them out.
    static func isRare(_ r: Reminder) -> Bool { [.measure, .stale, .summary, .pickUp, .signIn].contains(r.kind) }

    /// Fits everything together: at most about six a day, meals giving way first, and one per silent source.
    static func fit(_ all: [Reminder], days: [DayRecord], schedule s: Schedule, now: DayKey, minute: Int, facts: ReminderFacts) -> ReminderPlan {
        let pause = pauseDay(days, s, facts, now)
        let isPaused = { (r: Reminder) in [.meal, .closeOut].contains(r.kind) && pause.map { r.day >= $0 } ?? false }
        let paused = all.filter(isPaused), daily = all.filter { !isPaused($0) }
        var firm = daily.filter { $0.kind != .meal }
        var leave: [String] = []
        var sent = facts.sent

        if s.options.measure {
            var day = s.options.nextMeasure(last: facts.lastMeasured, from: now)
            if day == now, s.options.measureMinute <= minute { day = s.options.nextMeasure(last: facts.lastMeasured, from: now.adding(1)) }
            firm.append(Reminder(id: "\(day)-measure", kind: .measure, day: day, minute: s.options.measureMinute,
                                 title: "Time to measure", body: "Grab the tape measure and add your measurements.", target: day.description))
        }

        if s.options.summary {
            // Its time has come: either it was shown, or it was moved a little and is still waiting.
            leave.append("\(s.options.nextSummary(from: now, minute: minute).adding(-7))-summary")
            if let r = summary(firm + daily.filter { $0.kind == .meal }, options: s.options, now: now, minute: minute, note: facts.summary) { firm.append(r) }
        }

        /// Adds a reminder that comes once: on its own day, or in the next free slot when that passed without it.
        func once(_ key: String, id: String, about: DayKey, due: DayKey, base: Int, _ make: (DayKey, Int) -> Reminder) {
            guard !sent.wasSent(key, about: about, now: now, minute: minute) else { return leave.append(id) }
            func isFree(_ d: DayKey, _ m: Int) -> Bool { (firm + daily).allSatisfy { $0.day != d || abs($0.minute - m) >= 10 } && abs(reserved - m) >= 10 }
            let isAhead = (due, base) > (now, minute)
            var day = isAhead ? due : now.adding(1), at = base
            if !isAhead, let e = sent.entries[key], e.about == about, (e.day, e.minute) > (now, minute) {
                // Already waiting in a later slot. Planning again must not keep pushing it back.
                (day, at) = (e.day, e.minute)
            } else {
                func time(_ d: DayKey) -> Int? {
                    let from = !isAhead && d == now ? max(base, (minute + 19) / 10 * 10) : base
                    return stride(from: from, through: 20 * 60 + 30, by: 10).first { isFree(d, $0) }
                }
                if let d = roomyDay(from: isAhead ? due : now, firm, where: { time($0) != nil }), let m = time(d) { (day, at) = (d, m) }
            }
            firm.append(make(day, at))
            sent.entries[key] = .init(about: about, day: day, minute: at)
        }

        if let out = facts.tonalSignedOut, s.options[.tonal].on {
            once("signIn", id: "\(out)-signin", about: out, due: out, base: 9 * 60) {
                Reminder(id: "\(out)-signin", kind: .signIn, day: $0, minute: $1, title: "Tonal needs you to sign in again",
                         body: "Lilac can't see your sessions until you do.", target: DataSource.tonal.rawValue)
            }
        } else if facts.tonalSignedOut == nil {
            sent.entries["signIn"] = nil
        } else {
            sent.cancel("signIn", now: now, minute: minute)
        }

        for source in DataSource.allCases {
            let key = source.rawValue
            let counts = s.options[source].on && (source != .tonal || days.contains { $0.activities.contains { $0.kind == .strength && $0.status != .skipped } })
            switch counts ? facts.received[source] ?? .unknown : .never {
            case .never: sent.cancel(key, now: now, minute: minute)
            case .unknown: leave.append("-stale-\(key)")
            case .on(let last):
                // The due day is in the id, so each silence has one id and new data gives another.
                let due = last.adding(s.options[source].days), id = "\(due)-stale-\(key)"
                once(key, id: id, about: due, due: due, base: hour(for: source, s)) { day, at in
                    let (title, body) = words(source, days: last.days(until: day), hume: facts.fromHume)
                    return Reminder(id: id, kind: .stale, day: day, minute: at, title: title, body: body, target: key)
                }
            }
        }

        if let pause, let last = facts.lastLogged, !paused.isEmpty {
            let kinds = Set(paused.map(\.kind))
            let which = kinds.count == 2 ? "Meal and evening" : kinds.contains(.meal) ? "Meal" : "Evening"
            once("pickUp", id: "\(last)-pickup", about: last, due: pause, base: 11 * 60) {
                Reminder(id: "\(last)-pickup", kind: .pickUp, day: $0, minute: $1, title: "Pick up where you left off",
                         body: "\(which) reminders are paused until you log something.", target: last.description)
            }
        } else {
            sent.cancel("pickUp", now: now, minute: minute)
        }

        var room = Dictionary(grouping: firm.filter { !yielding.contains($0.kind) }, by: \.day).mapValues { perDay - $0.count }
        let kept = yielding.flatMap { kind in daily.filter { $0.kind == kind }.sorted { $0.minute > $1.minute } }.filter { r in
            room[r.day, default: perDay] -= 1
            return room[r.day, default: 0] >= 0
        }
        let ahead = (firm.filter { !yielding.contains($0.kind) } + kept).filter { ($0.day, $0.minute) > (now, minute) }.sorted { ($0.day, $0.minute) < ($1.day, $1.minute) }
        let rare = ahead.filter(isRare)
        let common = ahead.filter { !isRare($0) }.prefix(cap - rare.count)
        // While paused, only scheduled activities are left to run out, and the pause has its own note.
        return ReminderPlan(reminders: (rare + common).sorted { ($0.day, $0.minute) < ($1.day, $1.minute) }, sent: sent,
                            warnsWhenOut: paused.isEmpty || common.contains { $0.kind == .activity }, leave: leave)
    }

    /// Over the limit, meals give way first, then the evening log, then planning, which Today shows anyway.
    private static let yielding: [Reminder.Kind] = [.planWeek, .closeOut, .meal]

    /// A day with room for one more: one of the next three, or else the first where the evening log or planning can give way.
    static func roomyDay(from first: DayKey, _ others: [Reminder], where fits: (DayKey) -> Bool = { _ in true }) -> DayKey? {
        func find(_ n: Int, without: [Reminder.Kind]) -> DayKey? {
            (0..<n).map { first.adding($0) }.first { d in others.count { $0.day == d && !without.contains($0.kind) } < perDay && fits(d) }
        }
        return find(3, without: [.meal]) ?? find(7, without: yielding)
    }

    /// The day meal and evening reminders stop: after three full days that had something to log and got nothing.
    /// Looks ahead too, so they stop on time even when nothing wakes Lilac.
    static func pauseDay(_ days: [DayRecord], _ s: Schedule, _ facts: ReminderFacts, _ now: DayKey) -> DayKey? {
        guard let last = facts.lastLogged else { return nil }
        func asked(_ d: DayRecord) -> Bool {
            guard d.day > last, !d.closed else { return false }
            return s.remindMeals && [.lunch, .dinner].contains { d.meal($0)?.isSettled == false } || s.remindCloseOut && needsLog(d, lastFood: facts.lastFood)
        }
        var ignored = facts.past.count { $0.day < now && asked($0) }
        if ignored >= ignoredDays { return now }
        for d in days.sorted(by: { $0.day < $1.day }) where d.day >= now {
            if ignored >= ignoredDays { return d.day }
            if asked(d) { ignored += 1 }
        }
        return nil
    }

    private static func hour(for source: DataSource, _ s: Schedule) -> Int {
        switch source {
        // Scales are read before breakfast, but never before 7.
        case .weighIn: min(max(s.breakfast - 15, 7 * 60), 10 * 60)
        case .watch: 10 * 60 + 30
        case .tonal: 16 * 60 + 30
        }
    }

    /// Says what Lilac received, not what the person did: a reading can exist and not have synced.
    private static func words(_ source: DataSource, days: Int, hume: Bool) -> (String, String) {
        let time = days == 1 ? "1 day" : "\(days) days"
        switch source {
        case .weighIn where hume:
            return ("Time for a weigh-in", "Lilac has had nothing from your Hume scale for \(time). Step on it, or open the Hume app if you already have.")
        case .weighIn:
            return ("Time for a weigh-in", "Lilac hasn't received a weigh-in for \(time).")
        case .watch:
            return ("Nothing from your Apple Watch", "Lilac hasn't received a workout, sleep or resting heart rate from it for \(time).")
        case .tonal:
            return ("Time for a Tonal session", "Lilac hasn't received one for \(time), and strength is in your week.")
        }
    }

    /// Whether a snoozed reminder still has something to ask.
    public static func isOpen(_ id: String, days: [DayRecord], lastMeasured: DayKey?) -> Bool {
        if id.hasSuffix("-measure"), let day = DayKey(String(id.dropLast(8))) { return lastMeasured.map { $0 < day } ?? true }
        return days.contains { d in
            d.meals.contains { id == "\(d.day)-meal-\($0.slot.rawValue)" && !$0.isSettled }
                || d.activities.contains { id == "\(d.day)-activity-\($0.id)" && $0.status == .planned }
                || (id == "\(d.day)-close" && needsLog(d, lastFood: d.day))
        }
    }

    /// A day with nothing planned only asks people who logged food in the week before it.
    static func needsLog(_ d: DayRecord, lastFood: DayKey?) -> Bool {
        let logsFood = lastFood.map { $0.days(until: d.day) <= 7 } ?? false
        return !d.closed && (NextUpEngine.hasOpenEnds(d) || (logsFood && NextUpEngine.isEmpty(d) && d.extras.isEmpty))
    }

    static func logBody(_ d: DayRecord) -> String {
        let open = d.meals.filter { !$0.isSettled }.map { $0.slot.name.lowercased() } + d.activities.filter { $0.status == .planned }.map { $0.title }
        return open.isEmpty ? "Add anything you ate or did today." : "Still to log: \(list(open))."
    }
}

// MARK: - Logged by hand

public extension DayRecord {
    /// Everything on this day a person entered. A session the Watch or Tonal ticked off isn't in it.
    struct HandLog: Hashable, Sendable {
        var eaten: [UUID: Double] = [:]
        var skipped: Set<MealSlot> = []
        var extras: [ExtraFood] = []
        var activities: [UUID: ActivityStatus] = [:]
        var rejected: [String] = []
        var checkIn: CheckIn?
        var closed = false
        public var isEmpty: Bool { self == HandLog() }
    }

    var handLog: HandLog {
        var log = HandLog(extras: extras, rejected: rejectedWorkouts ?? [], checkIn: checkIn, closed: closed)
        for m in meals {
            if m.skipped { log.skipped.insert(m.slot) }
            for i in m.items { log.eaten[i.id] = i.eaten }
        }
        for a in activities where a.status == .skipped || (a.status == .done && a.completion?.source ?? .manual == .manual) { log.activities[a.id] = a.status }
        return log
    }

    var hasFoodLog: Bool { !extras.isEmpty || meals.contains(where: \.hasAnyCheck) }
}

// MARK: - Where a tap goes

public enum ReminderPlace: Hashable, Sendable {
    case today, planWeek, week, progress, measure, meal(MealSlot), closeOut
    /// "When nothing arrives" in Settings.
    case sources
    case tonalSignIn
    /// The first day of the week to look back on.
    case summary(DayKey?)

    public init(kind: String, target: String?) {
        switch Reminder.Kind(rawValue: kind) {
        case .meal: self = target.flatMap(MealSlot.init).map { .meal($0) } ?? .today
        case .planWeek: self = .planWeek
        case .closeOut: self = .closeOut
        case .measure: self = .measure
        case .summary: self = .summary(target.flatMap { DayKey($0) })
        case .stale:
            switch target.flatMap(DataSource.init) {
            case .weighIn: self = .progress
            // Usually a sync problem, and Settings shows what arrived last.
            case .watch: self = .sources
            case .tonal: self = .week
            case nil: self = .today
            }
        case .signIn: self = .tonalSignIn
        case .activity, .pickUp, nil: self = .today
        }
    }
}
