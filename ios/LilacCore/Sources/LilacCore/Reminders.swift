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

    public init(lastMeasured: DayKey? = nil, received: [DataSource: LastReceived] = [:], fromHume: Bool = false) {
        self.lastMeasured = lastMeasured
        self.received = received
        self.fromHume = fromHume
    }
}

public struct ReminderPlan: Hashable, Sendable {
    public var reminders: [Reminder]
    /// Endings of ids that must stay as they are if they're already scheduled.
    var leave: [String]
    public func leavesAlone(_ id: String) -> Bool { leave.contains { id.hasSuffix($0) } }
}

// MARK: - Planning

extension ReminderPlanner {
    static let perDay = 6
    /// The "gone quiet" note uses 10:00.
    private static let reserved = 10 * 60

    /// Fits everything together: at most about six a day, meals giving way first, and one per silent source.
    static func fit(_ daily: [Reminder], days: [DayRecord], schedule s: Schedule, now: DayKey, minute: Int, facts: ReminderFacts) -> ReminderPlan {
        var firm = daily.filter { $0.kind != .meal }
        var leave: [String] = []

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

        for source in DataSource.allCases where s.options[source].on {
            if source == .tonal, !days.contains(where: { $0.activities.contains { $0.kind == .strength && $0.status != .skipped } }) { continue }
            switch facts.received[source] ?? .unknown {
            case .never: continue
            case .unknown: leave.append("-stale-\(source.rawValue)")
            case .on(let last):
                let due = last.adding(s.options[source].days), base = hour(for: source, s)
                // The due day is in the id, so each silence has one id and new data gives another.
                let id = "\(due)-stale-\(source.rawValue)"
                // Its time has come: either it was shown, or it was moved a little and is still waiting.
                guard (due, base) > (now, minute) else { leave.append(id); continue }
                let day = (0..<3).map { due.adding($0) }.first { d in firm.count { $0.day == d } < perDay } ?? due
                let taken = (firm + daily).filter { $0.day == day }.map(\.minute) + [reserved]
                let at = stride(from: base, through: 20 * 60 + 30, by: 10).first { m in taken.allSatisfy { abs($0 - m) >= 10 } } ?? base
                let (title, body) = words(source, days: last.days(until: day), hume: facts.fromHume)
                firm.append(Reminder(id: id, kind: .stale, day: day, minute: at, title: title, body: body, target: source.rawValue))
            }
        }

        var room = Dictionary(grouping: firm, by: \.day).mapValues { perDay - $0.count }
        let meals = daily.filter { $0.kind == .meal }.sorted { $0.minute > $1.minute }.filter { r in
            room[r.day, default: perDay] -= 1
            return room[r.day, default: 0] >= 0
        }
        let ahead = (firm + meals).filter { ($0.day, $0.minute) > (now, minute) }.sorted { ($0.day, $0.minute) < ($1.day, $1.minute) }
        // These are few and can be weeks away, so the nearer ones must not push them out.
        let isRare = { (r: Reminder) in [.measure, .stale, .summary].contains(r.kind) }
        let rare = ahead.filter(isRare)
        let common = ahead.filter { !isRare($0) }.prefix(cap - rare.count)
        return ReminderPlan(reminders: (rare + common).sorted { ($0.day, $0.minute) < ($1.day, $1.minute) }, leave: leave)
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
                || (id == "\(d.day)-close" && needsLog(d))
        }
    }

    static func needsLog(_ d: DayRecord) -> Bool {
        !d.closed && (NextUpEngine.hasOpenEnds(d) || (NextUpEngine.isEmpty(d) && d.extras.isEmpty))
    }

    static func logBody(_ d: DayRecord) -> String {
        let open = d.meals.filter { !$0.isSettled }.map { $0.slot.name.lowercased() } + d.activities.filter { $0.status == .planned }.map { $0.title }
        return open.isEmpty ? "Add anything you ate or did today." : "Still to log: \(list(open))."
    }
}

// MARK: - Where a tap goes

public enum ReminderPlace: Hashable, Sendable {
    case today, planWeek, week, progress, settings, measure, meal(MealSlot), closeOut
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
            case .watch: self = .settings
            case .tonal: self = .week
            case nil: self = .today
            }
        case .activity, nil: self = .today
        }
    }
}
