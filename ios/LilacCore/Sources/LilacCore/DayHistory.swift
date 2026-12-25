import Foundation

/// Looking back at past days: the month calendar's marks, one day's record, and a searchable list.
/// Only what happened counts. A day without a record is unknown, never missed.
public enum DayHistory {}

// MARK: - Calendar

public extension DayHistory {
    struct Month: Hashable, Comparable, Sendable, Identifiable {
        public let year: Int
        public let month: Int
        public var id: Int { year * 12 + month - 1 }

        public init(year: Int, month: Int) {
            self.year = year
            self.month = month
        }
        public init(_ day: DayKey) { self.init(year: day.year, month: day.month) }

        public var first: DayKey { DayKey(year: year, month: month, day: 1) }
        public func adding(_ months: Int) -> Month {
            let n = id + months
            return Month(year: n / 12, month: n % 12 + 1)
        }
        public var days: [DayKey] { (0..<first.days(until: adding(1).first)).map { first.adding($0) } }
        /// Empty places before the 1st in a Monday-first grid.
        public var blanks: Int { first.weekday.rawValue - 1 }
        public static func < (a: Month, b: Month) -> Bool { a.id < b.id }
    }

    struct Marks: Hashable, Sendable {
        public var activity = false
        public var food = false
    }

    static func marks(_ record: DayRecord?) -> Marks {
        guard let record else { return Marks() }
        return Marks(activity: record.activities.contains { $0.status == .done },
                     food: !record.extras.isEmpty || record.meals.contains { !eatenItems($0).isEmpty })
    }
}

// MARK: - One day

public extension DayHistory {
    /// Ticked with an amount above zero. "Ate none of it" is not food eaten.
    static func eatenItems(_ meal: Meal) -> [MealItem] { meal.items.filter { ($0.eaten ?? 0) > 0 } }

    /// Eaten foods whose calories nobody knows, so a total can say it is incomplete.
    static func unknownFoods(_ record: DayRecord) -> Int {
        record.meals.flatMap(eatenItems).count { $0.macrosUnknown == true }
    }

    struct Fact: Hashable, Sendable, Identifiable {
        public var name: String
        public var value: String
        public var id: String { name }
    }

    /// Only what was answered.
    static func facts(_ checkIn: CheckIn?) -> [Fact] {
        guard let checkIn else { return [] }
        let all = [("Feeling", checkIn.feeling), ("Stress", checkIn.stress), ("Water", checkIn.waterLiters.map { "\($0.formatted()) L" }), ("Sleep", checkIn.sleep)]
        return all.compactMap { name, value in value.flatMap { $0.isEmpty ? nil : Fact(name: name, value: $0) } }
    }

    /// Done by a synced recording whose numbers aren't in memory. They are never kept on disk.
    static func lacksNumbers(_ a: PlannedActivity) -> Bool {
        guard a.status == .done, let c = a.completion, c.source != .manual else { return false }
        return c.minutes == nil
    }

    /// The record with its synced numbers read again. For showing only: nothing is ticked, added or saved.
    static func withNumbers(_ record: DayRecord, from workouts: [RecordedWorkout]) -> DayRecord {
        let applied = WorkoutMatcher.apply(workouts.filter { DayKey($0.start) == record.day }, to: record)
        var out = record
        for i in out.activities.indices where lacksNumbers(out.activities[i]) {
            if let read = applied.activities.first(where: { $0.id == out.activities[i].id })?.completion { out.activities[i].completion = read }
        }
        return out
    }
}

// MARK: - List

public extension DayHistory {
    enum Filter: Hashable, Sendable {
        case everything, activities, activity(ActivityKind), food, measurements, measurement(String)
    }

    /// Everything the measurement filter can ask for, in the order shown.
    static let measurementNames = ["Weight", "Body fat"] + BodyMeasurement.fields.map(\.name)

    struct Entry: Hashable, Sendable {
        enum Content: Hashable, Sendable {
            case activity(ActivityKind, title: String)
            case exercise(ActivityKind, name: String, title: String)
            case food(name: String, quantity: Double, unit: String)
            case mealTitle(String)
            case extra(name: String, amount: String)
            case measure(name: String, value: Double, unit: String, scale: Bool)
        }
        var content: Content
        /// Position in the index's list of distinct search texts.
        var text: Int

        /// Worked out only for rows on screen: formatting years of amounts up front would be slow.
        public var line: String {
            switch content {
            case .activity(_, let title): return title
            case .exercise(_, let name, let title): return "\(name) in \(title)"
            case .food(let name, let quantity, let unit): return "\(name) \(quantity.formatted(.number.precision(.fractionLength(0...2)))) \(unit)"
            case .mealTitle(let title): return title
            case .extra(let name, let amount): return amount.isEmpty ? name : "\(name) (\(amount))"
            case .measure(let name, let value, let unit, let scale):
                return "\(scale ? "Scale \(name.lowercased())" : name) \(value.formatted(.number.precision(.fractionLength(0...(scale ? 1 : 2)))))\(unit == "%" ? "%" : " \(unit)")"
            }
        }

        /// Part of something already listed, so it shows only when a search finds it.
        var isDetail: Bool {
            switch content {
            case .exercise, .mealTitle: true
            default: false
            }
        }

        func passes(_ filter: Filter) -> Bool {
            switch (filter, content) {
            case (.everything, _), (.activities, .activity), (.activities, .exercise), (.food, .food), (.food, .extra), (.food, .mealTitle), (.measurements, .measure): true
            case (.activity(let want), .activity(let kind, _)), (.activity(let want), .exercise(let kind, _, _)): want == kind
            case (.measurement(let want), .measure(let name, _, _, _)): want == name
            default: false
            }
        }
    }

    struct DayMatch: Hashable, Sendable, Identifiable {
        public var day: DayKey
        public var entries: [Entry]
        /// Set in the plain list, where a day's foods are summed up instead of named.
        var kcal: Double?
        var kcalIsPartial = false
        public var id: DayKey { day }

        public var line: String {
            guard let kcal else { return entries.map(\.line).joined(separator: ", ") }
            let total = Int(min(kcal, 1_000_000).rounded()).formatted()
            var parts: [String] = [], tape = false
            for e in entries {
                switch e.content {
                case .activity: parts.append(e.line)
                case .measure(let name, _, _, _): if name == "Weight" { parts.append(e.line) } else { tape = true }
                default: break
                }
            }
            if entries.contains(where: { $0.passes(.food) }) { parts.append(!kcalIsPartial ? "\(total) kcal eaten" : kcal > 0 ? "at least \(total) kcal eaten" : "food with unknown calories") }
            if tape { parts.append("body measurements") }
            return parts.joined(separator: ", ")
        }
    }

    struct MonthMatches: Hashable, Sendable, Identifiable {
        public var month: Month
        public var days: [DayMatch]
        public var id: Month { month }
    }

    struct Result: Hashable, Sendable {
        /// Newest first.
        public var months: [MonthMatches] = []
        public var count = 0
        public var latest: DayKey? { months.first?.days.first?.day }
        public init() {}
    }

    static func ago(_ day: DayKey, today: DayKey) -> String {
        switch day.days(until: today) {
        case ...0: "today"
        case 1: "yesterday"
        case let n: "\(n) days ago"
        }
    }

    /// Built once per change to the data, then asked on every keystroke. Several years repeat the same few hundred
    /// foods, so a search looks through distinct names and not through every meal.
    struct Index: Sendable {
        private struct Row: Sendable {
            var day: DayKey
            var entries: [Entry]
            var kcal: Double
            var isPartial: Bool
        }
        private var rows: [Row] = []
        private var texts: [String] = []

        public init(days: [DayRecord] = [], measurements: [BodyMeasurement] = [], weight: [BodyPoint] = [], bodyFat: [BodyPoint] = [], today: DayKey) {
            var known: [String: Int] = [:]
            var texts: [String] = []
            func text(_ raw: String) -> Int {
                if let i = known[raw] { return i }
                texts.append(Self.fold(raw))
                known[raw] = texts.count - 1
                return texts.count - 1
            }
            var byDay: [DayKey: Row] = [:]
            func add(_ day: DayKey, _ content: Entry.Content, _ search: String) {
                guard day <= today else { return }
                byDay[day, default: Row(day: day, entries: [], kcal: 0, isPartial: false)].entries.append(Entry(content: content, text: text(search)))
            }

            for d in days where d.day <= today {
                for a in d.activities where a.status == .done {
                    add(d.day, .activity(a.kind, title: a.title), "\(a.title) \(a.kind.name)")
                    for e in a.workout?.exercises ?? [] { add(d.day, .exercise(a.kind, name: e.name, title: a.title), e.name) }
                }
                for m in d.meals {
                    let eaten = DayHistory.eatenItems(m)
                    for item in eaten { add(d.day, .food(name: item.name, quantity: item.eaten ?? 0, unit: item.unit), item.name) }
                    if !eaten.isEmpty, let title = m.title { add(d.day, .mealTitle(title), title) }
                }
                for e in d.extras { add(d.day, .extra(name: e.name, amount: e.amount), "\(e.name) \(e.amount)") }
                byDay[d.day]?.kcal = d.eaten.kcal
                byDay[d.day]?.isPartial = DayHistory.unknownFoods(d) > 0
            }
            for m in measurements {
                if let w = m.weightKg { add(m.day, .measure(name: "Weight", value: w, unit: "kg", scale: false), "Weight") }
                for f in BodyMeasurement.fields {
                    if let v = m[keyPath: f.path] { add(m.day, .measure(name: f.name, value: v, unit: "cm", scale: false), f.name) }
                }
            }
            for p in weight { add(p.day, .measure(name: "Weight", value: p.value, unit: "kg", scale: true), "Scale weight") }
            for p in bodyFat { add(p.day, .measure(name: "Body fat", value: p.value, unit: "%", scale: true), "Scale body fat") }

            rows = byDay.values.sorted { $0.day > $1.day }
            self.texts = texts
        }

        /// Every typed word has to appear in the same name, in any order.
        public func search(_ query: String, filter: Filter) -> Result {
            let words = Self.fold(query).split(whereSeparator: \.isWhitespace)
            let hits = words.isEmpty ? [] : texts.map { t in words.allSatisfy { t.contains($0) } }
            var out = Result()
            for row in rows {
                let entries = row.entries.filter { e in (words.isEmpty ? !e.isDetail : hits[e.text]) && e.passes(filter) }
                guard !entries.isEmpty else { continue }
                var match = DayMatch(day: row.day, entries: entries)
                if words.isEmpty, filter == .everything { (match.kcal, match.kcalIsPartial) = (row.kcal, row.isPartial) }
                let month = Month(row.day)
                if out.months.last?.month == month { out.months[out.months.count - 1].days.append(match) } else { out.months.append(MonthMatches(month: month, days: [match])) }
                out.count += 1
            }
            return out
        }

        static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
    }
}
