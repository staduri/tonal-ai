import Foundation

/// One true thing about a week, with its numbers.
public struct WeekFact: Hashable, Sendable, Identifiable {
    /// What it is about, so the same warning isn't given again without something new.
    public var id: String
    public var text: String
    public var detail: String?
    /// One thing to try, only when the data itself points to it.
    public var tip: String?
}

public struct WeekActivity: Hashable, Sendable, Identifiable {
    public var kind: ActivityKind
    public var done: Int
    public var planned: Int
    /// Recorded time only. Nil when no session has one.
    public var minutes: Int?
    /// Done, with no recorded time.
    public var untimed: Int
    public var id: String { kind.rawValue }
}

public struct WeekFood: Hashable, Sendable {
    public var average: Macros
    /// Days in the average: logged, over, and with calories known for everything eaten.
    public var days: Int
}

public struct WeekWeight: Hashable, Sendable {
    public var average: Double
    public var readings: Int
    public var text: String { TrendMetric.weight.text(average) }
}

/// The same thing in this week and the one before.
public struct WeekChange: Hashable, Sendable, Identifiable {
    public var name: String
    public var before: String
    public var now: String
    public var id: String { name }
}

/// One week, looked back on.
public struct WeekReview: Hashable, Sendable {
    public var start: DayKey
    public var end: DayKey { start.adding(6) }
    /// False until the last day is over: everything here is so far.
    public var isOver: Bool
    /// Anything ticked, eaten, skipped or noted. A plan alone doesn't count.
    public var isUsed: Bool
    public var rewards: [WeekFact] = []
    public var warnings: [WeekFact] = []
    /// Problems already warned about that are still there, in a few words each. For the page only.
    public var still: [String] = []
    public var activities: [WeekActivity] = []
    public var summary: WeekSummary
    public var food: WeekFood?
    public var weight: WeekWeight?
    /// Trends that stood changed at the end of the week, whether or not they are new.
    public var trends: [TrendFinding] = []
    /// Compared over the same days while the week isn't over.
    public var changes: [WeekChange] = []

    public var isEmpty: Bool { !isUsed && activities.isEmpty && weight == nil && trends.isEmpty && rewards.isEmpty && warnings.isEmpty }

    /// Totals for the optional AI suggestion. No name and no body readings.
    public func facts(target: Macros) -> String {
        (isOver ? "" : "The week isn't over: day \(summary.dayCount) of 7.\n") + summary.facts(target: target)
    }
}

extension WeekSummary {
    var dayCount: Int { min(max(elapsedDays, 1), 7) }
}

/// What the summary notification may say.
public struct SummaryNote: Hashable, Sendable {
    /// The day it is due.
    public var day: DayKey
    /// Nil when nothing was recorded, so there is nothing to look back on.
    public var body: String?
    public static let neutral = "See how your week went."
}

public enum WeeklyCheck {
    static let maxRewards = 3
    static let maxWarnings = 2
    /// A problem that stays is warned about again after this many weeks.
    static let repeatWeeks = 4

    // MARK: One week

    /// Pure and repeatable: what earlier weeks already said is worked out again from the same data, not stored.
    /// It starts at the first saved week every time: a later start would forget how long a problem has lasted.
    /// Without trends it uses only what's in Lilac's own log.
    public static func review(_ start: DayKey, _ input: TrendInput, withTrends: Bool = true) -> WeekReview {
        let start = start.weekStart
        let firstSaved = input.days.keys.min()?.weekStart ?? start
        var said: [String: Memory] = [:]
        var found = Findings()
        /// For how many weeks in a row each problem has been there.
        var runs: [String: Int] = [:]
        var picked: (rewards: [WeekFact], warnings: [WeekFact]) = ([], [])
        var still: [String] = []
        let trendHistory = withTrends ? input.forEarlierWarnings : input
        var week = min(start, firstSaved)
        while week <= start {
            found = findings(week, week == start ? input : trendHistory, withTrends: withTrends)
            let problems = found.all.filter { !$0.isReward }
            runs = Dictionary(uniqueKeysWithValues: problems.map { ($0.fact.id, (runs[$0.fact.id] ?? 0) + 1) })
            for id in said.keys { said[id]?.weeks += 1 }
            let new = found.all.compactMap { c -> Candidate? in
                guard !c.repeats, let last = said[c.fact.id] else { return c }
                let run = runs[c.fact.id] ?? 1
                if !c.isReward, last.weeks >= repeatWeeks {
                    var c = c
                    if run > 1, let text = c.lasting?(run) { (c.fact.text, c.fact.detail) = (text, c.lastingDetail) }
                    return c
                }
                return last.clearWeeks >= c.clearWeeks || c.severity >= last.severity + c.step ? c : nil
            }
            let rewards = new.filter { $0.isReward }.prefix(maxRewards)
            // The clearest first; a sort by severity alone could swap equal ones.
            let warnings = new.filter { !$0.isReward }.enumerated().sorted { ($1.element.severity, $0.offset) < ($0.element.severity, $1.offset) }.map(\.element).prefix(maxWarnings)
            let shown = Set(warnings.map(\.fact.id))
            still = problems.filter { said[$0.fact.id] != nil && !shown.contains($0.fact.id) }.compactMap(\.still)
            let present = Set(found.all.map(\.fact.id))
            for id in said.keys {
                if present.contains(id) { said[id]?.clearWeeks = 0 } else if !found.unknown.contains(id) { said[id]?.clearWeeks += 1 }
            }
            for c in Array(rewards) + warnings { said[c.fact.id] = Memory(severity: c.severity) }
            picked = (rewards.map(\.fact), warnings.map(\.fact))
            week = week.adding(7)
        }

        let asOf = asOf(start, input.today)
        let records = days(start, input, through: asOf)
        var out = WeekReview(start: start, isOver: input.today > start.adding(6), isUsed: records.contains(where: isUsed), summary: summary(days: days(start, input), today: asOf))
        (out.rewards, out.warnings) = picked
        out.still = still
        out.activities = activities(days(start, input), input)
        out.food = food(records, asOf: asOf)
        out.weight = weight(start, through: min(asOf, start.adding(6)), input)
        out.trends = found.trends.filter { if case .changed = $0.outcome { true } else { false } }
        out.changes = changes(start, asOf: asOf, input)
        return out
    }

    /// Week totals whose averages use only days with a true total.
    public static func summary(days: [DayRecord], today: DayKey) -> WeekSummary {
        var s = WeekSummary(days: days, today: today)
        let f = food(days.filter { $0.day <= today }, asOf: today)
        (s.averageKcal, s.averageProtein) = (f?.average.kcal, f?.average.protein)
        return s
    }

    // MARK: The notification

    /// Written ahead of time and shown with the app closed, so it only repeats what Lilac's own log already settles.
    /// Every change to that log comes through the app, which writes this again. Body trends stay off the lock screen.
    public static func note(for day: DayKey, options: ReminderOptions, _ input: TrendInput) -> SummaryNote {
        let start = options.summaryWeek(for: day), end = start.adding(6)
        guard input.today >= start else { return SummaryNote(day: day, body: SummaryNote.neutral) }
        let review = review(start, input, withTrends: false)
        if input.today >= end {
            guard review.isUsed || review.weight != nil else { return SummaryNote(day: day, body: nil) }
            let facts = [review.rewards.first, review.warnings.first].compactMap { $0?.text }
            return SummaryNote(day: day, body: facts.isEmpty ? SummaryNote.neutral : facts.map { $0 + "." }.joined(separator: " "))
        }
        // Days are still to come. Only a finished plan stays true whatever they bring.
        let done = review.rewards.first { $0.id.hasPrefix(allDone) }
        return SummaryNote(day: day, body: done.map { $0.text + ". " + SummaryNote.neutral } ?? SummaryNote.neutral)
    }

    // MARK: Finding things to say

    /// `weeks` is how long ago it was said.
    private struct Memory { var severity: Double, clearWeeks = 0, weeks = 0 }

    private struct Candidate {
        var fact: WeekFact
        var isReward: Bool
        var severity = 0.0
        /// How much worse it must get to be worth saying again.
        var step = Double.infinity
        /// Or how many weeks it must have been fine in between.
        var clearWeeks = 1
        /// Doing this week's plan is this week's news every time.
        var repeats = false
        /// The same problem in a week between two warnings, and once it has lasted this many weeks.
        var still: String?
        var lasting: ((Int) -> String)?
        var lastingDetail: String?
    }

    private struct Findings {
        var all: [Candidate] = []
        /// Topics with too little data to say it was fine, so silence isn't taken for improvement.
        var unknown: Set<String> = []
        var trends: [TrendFinding] = []
    }

    private static let allDone = "done."

    private static func asOf(_ start: DayKey, _ today: DayKey) -> DayKey { min(today, start.adding(7)) }

    private static func days(_ start: DayKey, _ input: TrendInput, through last: DayKey? = nil) -> [DayRecord] {
        start.week.filter { last == nil || $0 <= last! }.compactMap { input.days[$0] }
    }

    static func isUsed(_ d: DayRecord) -> Bool {
        d.closed || d.checkIn != nil || !d.extras.isEmpty || d.meals.contains { $0.skipped || $0.hasAnyCheck } || d.activities.contains { $0.status != .planned }
    }

    private static func findings(_ start: DayKey, _ input: TrendInput, withTrends: Bool) -> Findings {
        var out = Findings()
        let asOf = asOf(start, input.today), end = start.adding(6)
        // Midweek there is still time, so warnings wait for the last day.
        let canWarn = asOf >= end
        let week = days(start, input)
        addSessions(&out, start, week, asOf: asOf, canWarn: canWarn, input)
        if withTrends { addTrends(&out, asOf: asOf, end: end, canWarn: canWarn, input) }
        addFood(&out, start, week, asOf: asOf, canWarn: canWarn, input)
        return out
    }

    private struct Group {
        var id: String
        var items: [(day: DayRecord, activity: PlannedActivity)]
        var done: Int { items.count { $0.activity.status == .done } }
        var planned: Int { items.count }

        func noun(_ n: Int) -> String {
            let kinds = Set(items.map(\.activity.kind))
            let one = switch kinds.count == 1 ? kinds.first : nil {
            case .strength: "strength session"
            case .walk: "dog walk"
            case .run: "run"
            case .bike: "bike ride"
            case .swim: "swim"
            case .hike: "hike"
            case nil, .row, .elliptical, .stairs, .hiit, .dance, .yoga, .pilates, .stretch, .other:
                id == "other" ? "other activity" : "cardio session"
            }
            return n == 1 ? one : one.hasSuffix("y") ? one.dropLast() + "ies" : one + "s"
        }
    }

    private static func groups(_ week: [DayRecord]) -> [Group] {
        let all = week.flatMap { d in d.activities.map { (day: d, activity: $0) } }
        return [Group(id: "strength", items: all.filter { $0.activity.kind == .strength }), Group(id: "cardio", items: all.filter { $0.activity.kind.isCardio }),
                Group(id: "walk", items: all.filter { $0.activity.kind == .walk }),
                // Without this, "You did everything on your plan" could be said over a missed yoga session.
                Group(id: "other", items: all.filter { ![.strength, .walk].contains($0.activity.kind) && !$0.activity.kind.isCardio })].filter { $0.planned > 0 }
    }

    private static func addSessions(_ out: inout Findings, _ start: DayKey, _ week: [DayRecord], asOf: DayKey, canWarn: Bool, _ input: TrendInput) {
        let groups = groups(week)
        let before = days(start.adding(-7), input), earlier = self.groups(before)
        let done = groups.map(\.done).reduce(0, +), planned = groups.map(\.planned).reduce(0, +)

        if done == planned, groups.count > 1, planned > 2 {
            let parts = groups.map { "\($0.planned) \($0.noun($0.planned))" }.joined(separator: ", ")
            out.all.append(Candidate(fact: WeekFact(id: allDone + "all", text: "You did everything on your plan", detail: parts.prefix(1).uppercased() + parts.dropFirst() + "."), isReward: true, repeats: true))
        } else {
            for g in groups where g.planned > 1 && g.done == g.planned {
                out.all.append(Candidate(fact: WeekFact(id: allDone + g.id, text: "You did \(g.planned == 2 ? "both" : "all \(g.planned)") \(g.noun(g.planned))"), isReward: true, repeats: true))
            }
        }
        let was = earlier.map(\.done).reduce(0, +)
        if out.all.isEmpty, done >= was + 2, before.count == 7, before.contains(where: isUsed) {
            out.all.append(Candidate(fact: WeekFact(id: "moreSessions", text: "You did \(done) sessions, up from \(was) the week before"), isReward: true, repeats: true))
        }

        guard canWarn else { return }
        let recent = (0..<35).compactMap { input.days[start.adding(6 - $0)] }
        let used = week.contains(where: isUsed)
        for id in ["strength", "cardio", "walk"] {
            let topic = "missed." + id
            guard let g = groups.first(where: { $0.id == id }) else { out.unknown.insert(topic); continue }
            // Today isn't missed yet, so it gets the benefit of the doubt.
            let open = g.items.count { $0.activity.status == .planned && $0.day.day >= asOf }
            // A session left unticked on a day nobody logged says nothing, unless this kind normally ticks itself.
            let ticksItself = Set(recent.flatMap(\.activities).filter { $0.completion.map { $0.source != .manual } ?? false }.map(\.kind))
            let unsure = !used || g.items.contains { $0.activity.status == .planned && $0.day.day < asOf && !isUsed($0.day) && !ticksItself.contains($0.activity.kind) }
            if unsure { out.unknown.insert(topic); continue }
            let missed = g.planned - g.done - open
            guard missed >= 2, (g.done + open) * 2 <= g.planned else { continue }
            let soFar = asOf <= start.adding(6) ? " so far" : ""
            let text = g.done == 0 ? "No \(g.noun(2)) logged\(soFar), \(g.planned) planned" : "\(g.done) of \(g.planned) planned \(g.noun(g.planned)) logged\(soFar)"
            let last = earlier.first { $0.id == id }?.done ?? 0
            let tip = last > g.done && last < g.planned ? "You did \(last) the week before. Planning \(last) may fit better." : nil
            // Weeks of a run can hold different kinds of cardio.
            let what = id == "strength" ? "strength sessions" : id == "walk" ? "dog walks" : "cardio sessions"
            out.all.append(Candidate(fact: WeekFact(id: topic, text: text, tip: tip), isReward: false, severity: 1 - Double(g.done) / Double(g.planned), step: 0.25,
                                     still: "You're still logging half or fewer of your planned \(what)",
                                     lasting: { "You've logged half or fewer of your planned \(what) for \($0) weeks" }, lastingDetail: text + "."))
        }
    }

    private static func addFood(_ out: inout Findings, _ start: DayKey, _ week: [DayRecord], asOf: DayKey, canWarn: Bool, _ input: TrendInput) {
        let target = input.profile.target
        let topic = "protein.low", days = counted(week, asOf: asOf), goal = target.protein.rounded()
        guard days.count >= 4, goal > 0, target.kcal > 0, let food = food(week, asOf: asOf) else { out.unknown.insert(topic); return }
        // Matches the count of logged days on the page unless some had to be left out.
        let word = days.count == week.count(where: { $0.day <= asOf && WeekSummary.hasFoodLogged($0) }) ? "logged days" : "days with complete numbers"
        let share = food.average.protein / goal
        let under = days.count { $0.eaten.protein.rounded() < goal }, met = days.count - under
        let numbers = "\(food.average.protein.whole) g a day on average. Your target is \(goal.whole) g."
        if Double(met) >= 0.75 * Double(days.count) {
            let count = under == 0 ? "all \(met)" : "\(met) of \(days.count)"
            out.all.append(Candidate(fact: WeekFact(id: "protein.met", text: "Protein reached your target on \(count) \(word)", detail: numbers), isReward: true, repeats: true))
        }
        if days.count >= 5, abs(food.average.kcal / target.kcal - 1) <= 0.05 {
            out.all.append(Candidate(fact: WeekFact(id: "calories.close", text: "Calories averaged close to your target", detail: "\(food.average.kcal.whole) kcal a day over \(days.count) \(word). Your target is \(target.kcal.whole) kcal."), isReward: true, repeats: true))
        }
        guard canWarn, Double(under) >= 0.6 * Double(days.count), share <= 0.9 else { return }
        // When the plan itself is short, the plan is what to change.
        let planned = days.map(\.planned.protein).reduce(0, +) / Double(days.count)
        let unknown = days.contains { $0.meals.contains { $0.items.contains { $0.macrosUnknown == true } } }
        let tip = planned > 0 && planned < 0.9 * goal && !unknown ? "Your planned meals come to about \(planned.whole) g a day, so adding protein to one usual meal would help." : nil
        out.all.append(Candidate(fact: WeekFact(id: topic, text: "Protein was under your target on \(under == days.count ? "all \(under)" : "\(under) of \(days.count)") \(word)", detail: numbers, tip: tip),
                                 isReward: false, severity: 1 - share, step: 0.1, still: "Protein is still under your target",
                                 lasting: { weeks in
                                     let run = (0..<weeks).flatMap { Self.days(start.adding(-7 * $0), input) }
                                     let average = Self.food(run, asOf: asOf)?.average.protein ?? food.average.protein
                                     return "Protein has been under your target for \(weeks) weeks, about \(average.whole) of \(goal.whole) g a day"
                                 }))
    }

    private static func addTrends(_ out: inout Findings, asOf: DayKey, end: DayKey, canWarn: Bool, _ input: TrendInput) {
        var then = input
        then.today = asOf
        // The day after the week must not leak into it.
        then.weight.removeAll { $0.day > end }
        then.bodyFat.removeAll { $0.day > end }
        then.leanMass.removeAll { $0.day > end }
        then.measurements.removeAll { $0.day > end }
        out.trends = then.findings()
        for f in out.trends {
            let up = "trend.\(f.id).good", down = "trend.\(f.id).bad"
            if case .notEnough = f.outcome { out.unknown.formUnion([up, down]) }
            guard case let .changed(c) = f.outcome else { continue }
            let good: Bool
            var state = "\(c.isHigher ? "higher" : "lower") than usual"
            switch f.metric.id {
            case TrendMetric.weight.id, TrendMetric.bodyFat.id:
                guard let goal = f.goal else { continue }
                good = goal == .closer
                state = "\(good ? "closer to" : "further from") your goal than before"
            case TrendMetric.restingHeartRate.id: good = !c.isHigher
            case TrendMetric.steps.id, TrendMetric.vo2Max.id: good = c.isHigher
            case TrendMetric.sleep.id:
                // Past nine hours, more isn't clearly better.
                guard !c.isHigher || c.recent <= 9 else { continue }
                good = c.isHigher
            // The rest can be good or bad depending on the person. The page still lists them.
            default: continue
            }
            guard good || canWarn else { continue }
            let detail = "\(f.metric.text(c.recent)) on average over \(f.metric.rule.recentWeeks) weeks, \(f.metric.text(c.earlier)) before that."
            let subject = "Your \(f.metric.subject) \(f.metric.plural ? "are" : "is")"
            out.all.append(Candidate(fact: WeekFact(id: good ? up : down, text: "\(subject) \(state)", detail: detail), isReward: good, clearWeeks: 4,
                                     still: "\(subject) still \(state)", lasting: { "\(subject) \(state), \($0) weeks running" }, lastingDetail: detail))
        }
    }

    // MARK: Numbers

    /// Logged days with a true total: over, and nothing eaten with unknown calories.
    private static func counted(_ week: [DayRecord], asOf: DayKey) -> [DayRecord] {
        week.filter { d in
            (d.day < asOf || (d.day == asOf && (d.closed || d.meals.allSatisfy(\.isSettled)))) && WeekSummary.isLogged(d)
                && !d.meals.contains { $0.items.contains { $0.isChecked && $0.macrosUnknown == true } }
        }
    }

    private static func food(_ week: [DayRecord], asOf: DayKey) -> WeekFood? {
        let days = counted(week, asOf: asOf)
        return days.isEmpty ? nil : WeekFood(average: days.map(\.eaten).total * (1 / Double(days.count)), days: days.count)
    }

    private static func activities(_ week: [DayRecord], _ input: TrendInput) -> [WeekActivity] {
        let recorded = Dictionary(input.readings.workouts.map { ($0.id, $0.minutes) }, uniquingKeysWith: max)
        let all = week.flatMap(\.activities)
        return ActivityKind.allCases.compactMap { kind in
            let mine = all.filter { $0.kind == kind }, done = mine.filter { $0.status == .done }
            guard !mine.isEmpty else { return nil }
            // Synced times aren't kept on disk, so older weeks find them by their recording.
            let minutes = done.compactMap { a in a.completion?.minutes ?? a.completion?.externalID.flatMap { recorded[$0] } ?? a.completion?.allIDs.compactMap { recorded[$0] }.max() }
            return WeekActivity(kind: kind, done: done.count, planned: mine.count, minutes: minutes.isEmpty ? nil : Int(minutes.reduce(0, +).rounded()), untimed: done.count - minutes.count)
        }
    }

    private static func weight(_ start: DayKey, through last: DayKey, _ input: TrendInput) -> WeekWeight? {
        let scale = input.weight.filter { $0.day >= start && $0.day <= last }, known = Set(scale.map(\.day))
        let typed = input.measurements.filter { $0.day >= start && $0.day <= last && !known.contains($0.day) }.compactMap(\.weightKg)
        let all = scale.map(\.value) + typed
        return all.isEmpty ? nil : WeekWeight(average: all.reduce(0, +) / Double(all.count), readings: all.count)
    }

    private static func changes(_ start: DayKey, asOf: DayKey, _ input: TrendInput) -> [WeekChange] {
        let last = min(asOf, start.adding(6)), old = start.adding(-7), oldLast = last.adding(-7)
        let now = days(start, input, through: last), before = days(old, input, through: oldLast)
        var out: [WeekChange] = []
        func add(_ name: String, _ before: String, _ now: String) { out.append(WeekChange(name: name, before: before, now: now)) }

        // Both weeks need every day, or a week that began midway would look like a bad one.
        if now.count == before.count, now.contains(where: isUsed), before.contains(where: isUsed) {
            let a = activities(before, input), b = activities(now, input)
            let doneBefore = a.map(\.done).reduce(0, +), doneNow = b.map(\.done).reduce(0, +)
            if doneBefore + doneNow > 0 { add("Sessions done", "\(doneBefore)", "\(doneNow)") }
            let timed = (a + b).allSatisfy { $0.untimed == 0 }
            let m = (a.compactMap(\.minutes).reduce(0, +), b.compactMap(\.minutes).reduce(0, +))
            if timed, m.0 > 0, m.1 > 0 { add("Active minutes", m.0.formatted(), m.1.formatted()) }
        }
        if let a = food(before, asOf: start), let b = food(now, asOf: asOf) {
            add("Calories a day", "\(a.average.kcal.whole) kcal", "\(b.average.kcal.whole) kcal")
            add("Protein a day", "\(a.average.protein.whole) g", "\(b.average.protein.whole) g")
        }
        if let a = weight(old, through: oldLast, input), let b = weight(start, through: last, input) { add("Average weight", a.text, b.text) }
        return out
    }
}

private extension TrendInput {
    /// Only what a trend warning can be about, so going back over every earlier week stays quick.
    var forEarlierWarnings: TrendInput {
        var out = self
        out.leanMass = []
        out.readings.heartRateVariability = []
        out.readings.activeEnergy = []
        out.readings.exercise = []
        out.readings.workouts = []
        out.measurements = measurements.filter { $0.weightKg != nil }
        return out
    }
}

private extension Double {
    var whole: String { formatted(.number.precision(.fractionLength(0))) }
}

// MARK: - When it comes

public extension ReminderOptions {
    /// The next summary day, counting today while its time is still ahead.
    func nextSummary(from today: DayKey, minute: Int) -> DayKey {
        let day = today.adding((summaryWeekday.rawValue - today.weekday.rawValue + 7) % 7)
        return day == today && minute >= summaryMinute ? day.adding(7) : day
    }

    /// The first day of the week it looks back on. Sunday closes its own week; any other day looks at the week before.
    func summaryWeek(for day: DayKey) -> DayKey { day.weekday == .sunday ? day.weekStart : day.weekStart.adding(-7) }
}

extension ReminderPlanner {
    /// The summary for its day, clear of that day's other reminders. A full day passes it to one of the next two.
    static func summary(_ others: [Reminder], options o: ReminderOptions, now: DayKey, minute: Int, note: SummaryNote?) -> Reminder? {
        let due = o.nextSummary(from: now, minute: minute)
        let note = note?.day == due ? note : nil
        if let note, note.body == nil { return nil }
        let day = (0..<3).map { due.adding($0) }.first { d in others.count { $0.day == d && $0.kind != .meal } < perDay } ?? due
        let taken = others.filter { $0.day == day }.map(\.minute)
        let at = stride(from: o.summaryMinute, through: min(o.summaryMinute + 90, 1439), by: 10).first { m in taken.allSatisfy { abs($0 - m) >= 10 } } ?? o.summaryMinute
        // A day late, what was written may no longer be so.
        let body = day == due ? note?.body ?? SummaryNote.neutral : SummaryNote.neutral
        return Reminder(id: "\(due)-summary", kind: .summary, day: day, minute: at, title: "Your weekly summary", body: body, target: o.summaryWeek(for: due).description)
    }
}
