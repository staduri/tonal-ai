import Foundation

/// One fact that can go on a shared card. Only facts that are known exist at all.
public struct ShareStat: Hashable, Sendable, Identifiable {
    public enum Place: Sendable { case figure, badge, tile }

    public var id: String
    public var value: String
    public var unit: String?
    public var label: String
    public var place: Place
    /// Body, food and energy numbers. Never on a card until the person switches them on.
    public var isPrivate: Bool
    /// Off for a number worth offering but not worth leading with.
    public var startsOn: Bool

    public init(id: String, value: String, unit: String? = nil, label: String, place: Place, isPrivate: Bool = false, startsOn: Bool = true) {
        self.id = id
        self.value = value
        self.unit = unit
        self.label = label
        self.place = place
        self.isPrivate = isPrivate
        self.startsOn = startsOn
    }

    /// The switch's name, and what VoiceOver reads for the card.
    public var text: String { [value, unit, label].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }
}

public struct ShareExercise: Hashable, Sendable {
    public var name: String
    public var detail: String
}

public struct ShareDay: Hashable, Sendable, Identifiable {
    public var day: DayKey
    /// What got done, training before walks. Empty for a rest day, a day still to come and a day nothing was ticked.
    public var done: [ActivityKind]
    public var id: String { day.description }
}

/// Everything a shared card could say, worked out from saved days plus recordings that are only in memory.
public struct ShareStats: Hashable, Sendable {
    public var title: String
    public var date: String
    public var symbol: String
    public var stats: [ShareStat]
    public var exercises: [ShareExercise] = []
    public var sets = 0
    /// Set for a week card.
    public var week: [ShareDay] = []

    /// How many tiles fit on the card and stay readable.
    public static let tileLimit = 6

    /// What a card starts with: nothing private, and no more than fits.
    public var startingChoice: Set<String> { Set(stats.filter { $0.startsOn && !$0.isPrivate }.map(\.id)) }

    /// The oldest day whose recordings can matter, for loading them from Apple Health.
    public static func firstDay(for day: DayKey) -> DayKey { day.weekStart.adding(-31) }

    /// Something happened that week that a card could show.
    public static func hasWeek(_ days: [DayRecord], today: DayKey) -> Bool {
        days.contains { d in d.day <= today && d.activities.contains { $0.status == .done } } || WeekSummary(days: days, today: today).loggedDays > 0
    }

    // MARK: Cards

    public static func activity(_ a: PlannedActivity, on day: DayKey, days: [DayRecord], recordings: [RecordedWorkout], today: DayKey) -> ShareStats {
        let log = Log(days: days, recordings: recordings, today: today)
        let mine = Session(a, on: day, recordings: recordings)
        var out: [ShareStat] = []
        if let km = mine.km, km > 0 { out.append(ShareStat(id: "distance", value: number(km, 2), unit: "km", label: "", place: .figure)) }
        if let m = mine.minutes, m > 0 { out.append(ShareStat(id: "minutes", value: number(m, 0), unit: "min", label: "", place: .figure)) }
        if let k = mine.kcal, k > 0 { out.append(ShareStat(id: "energy", value: number(k, 0), unit: "kcal", label: "burned", place: .figure, isPrivate: true)) }
        if let best = log.best(mine) { out.append(best) }

        let isWalk = a.kind == .walk
        let week = log.sessions(in: day.week).filter { ($0.kind == .walk) == isWalk }
        // Alone, this activity's own numbers are already on the card.
        if week.count > 1 {
            let what = isWalk ? noun(.walk, week.count) : "workouts"
            out.append(ShareStat(id: "weekCount", value: "\(week.count)", label: "\(what) \(log.weekName(day))", place: .tile))
        }
        if log.sessions(in: day.week).count > 1 { out += log.minutes(week: day) }
        let same = log.sessions(in: month(of: day)).filter { $0.kind == a.kind }
        // In the first days the week and the month hold the same thing.
        if same.count > 1, !(isWalk && same.count == week.count) {
            out.append(ShareStat(id: "monthCount", value: "\(same.count)", label: "\(noun(a.kind, same.count)) \(log.monthName(day))", place: .tile))
        }
        if let d = log.distance(same, what: motion(a.kind), day: day) { out.append(d) }
        // Only what is really on the machine. A draft was never trained.
        let workout = a.isOnTonal ? a.workout : nil
        return ShareStats(title: a.title, date: day.date(minute: 720).formatted(.dateTime.weekday(.wide).month(.abbreviated).day()), symbol: a.kind.symbol, stats: out,
                          exercises: workout?.exercises.map { ShareExercise(name: $0.name, detail: "\($0.sets) × \($0.amount)" + ($0.countReps ? "" : " s")) } ?? [],
                          sets: workout?.exercises.map(\.sets).reduce(0, +) ?? 0)
    }

    public static func week(_ start: DayKey, days: [DayRecord], recordings: [RecordedWorkout], today: DayKey) -> ShareStats {
        let log = Log(days: days, recordings: recordings, today: today), last = min(today, start.adding(6))
        let done = log.sessions(in: start.week)
        var out: [ShareStat] = []
        func count(_ id: String, _ what: (Int) -> String, _ match: (ActivityKind) -> Bool) {
            let n = done.count { match($0.kind) }
            if n > 0 { out.append(ShareStat(id: id, value: "\(n)", label: what(n), place: .figure)) }
        }
        count("strength", { noun(.strength, $0) }) { $0 == .strength }
        count("cardio", { $0 == 1 ? "cardio session" : "cardio sessions" }, \.isCardio)
        count("walks", { noun(.walk, $0) }) { $0 == .walk }
        // Anything else that was trained still belongs on the card.
        count("other", { $0 == 1 ? "other session" : "other sessions" }) { $0 != .strength && !$0.isCardio && $0 != .walk }
        out += log.minutes(week: last)

        let summary = WeekSummary(days: days.filter { start.week.contains($0.day) }, today: today)
        if summary.loggedDays > 0 {
            out.append(ShareStat(id: "daysLogged", value: "\(summary.loggedDays)", label: summary.loggedDays == 1 ? "day of meals logged" : "days of meals logged", place: .tile))
        }
        let month = log.sessions(in: month(of: last)).filter { $0.kind != .walk }
        if month.count > 1 {
            out.append(ShareStat(id: "monthCount", value: "\(month.count)", label: "workouts \(log.monthName(last))", place: .tile))
        }
        if let d = log.distance(month.filter(\.kind.isCardio), what: "cardio", day: last) { out.append(d) }
        if let k = summary.averageKcal {
            out.append(ShareStat(id: "food", value: number(k, 0), unit: "kcal", label: "eaten a day, \(summary.loggedDays) logged", place: .tile, isPrivate: true))
        }
        func brief(_ d: DayKey) -> String { d.date(minute: 720).formatted(.dateTime.month(.abbreviated).day()) }
        return ShareStats(title: "My week", date: "\(brief(start)) to \(brief(start.adding(6)))", symbol: "calendar", stats: out,
                          week: start.week.map { d in
                              let kinds = done.filter { $0.day == d }.map(\.kind)
                              return ShareDay(day: d, done: kinds.filter { $0 != .walk } + kinds.filter { $0 == .walk })
                          })
    }

    /// Body numbers up to `day`. All private. The change comes first because it says the least.
    public static func body(weights: [BodyPoint], bodyFat: [BodyPoint], measurements: [BodyMeasurement], sex: Sex, heightCm: Double, asOf day: DayKey) -> [ShareStat] {
        let typed = measurements.compactMap { m in m.weightKg.map { BodyPoint(day: m.day, value: $0) } }
        let known = Set(weights.map(\.day))
        let smooth = Trend.smoothed(weights + typed.filter { !known.contains($0.day) })
        var out: [ShareStat] = []
        func change(_ id: String, _ points: [BodyPoint], within: Int, fresh: Int, unit: String, what: String) -> Bool {
            let recent = points.filter { $0.day > day.adding(-within) && $0.day <= day }.sorted { $0.day < $1.day }
            guard let first = recent.first, let last = recent.last, first.day.days(until: last.day) >= 7, last.day > day.adding(-fresh) else { return false }
            let since = first.day.date(minute: 720).formatted(.dateTime.month(.abbreviated).day())
            out.append(ShareStat(id: id, value: signed(last.value - first.value, 1), unit: unit, label: "\(what) since \(since)", place: .tile, isPrivate: true))
            return true
        }
        _ = change("weightChange", smooth, within: 31, fresh: 14, unit: "kg", what: "weight")
        if let now = smooth.last(where: { $0.day <= day && $0.day > day.adding(-14) }) {
            out.append(ShareStat(id: "weight", value: number(now.value, 1), unit: "kg", label: "weight, 7-day average", place: .tile, isPrivate: true))
        }
        // The scale and the tape formula measure differently, so one series is used, never a mix.
        if !change("bodyFat", bodyFat, within: 31, fresh: 14, unit: "points", what: "body fat") {
            let tape = measurements.compactMap { m in m.navyBodyFat(sex: sex, heightCm: heightCm).map { BodyPoint(day: m.day, value: $0) } }
            _ = change("bodyFat", tape, within: 92, fresh: 31, unit: "points", what: "body fat")
        }
        for f in BodyMeasurement.fields {
            _ = change("tape.\(f.name)", measurements.compactMap { m in m[keyPath: f.path].map { BodyPoint(day: m.day, value: $0) } }, within: 92, fresh: 31, unit: "cm", what: f.name.lowercased())
        }
        return out
    }

    // MARK: Words

    static func number(_ v: Double, _ places: Int) -> String { v.formatted(.number.precision(.fractionLength(0...places))) }

    static func signed(_ v: Double, _ places: Int) -> String {
        let text = number(abs(v), places)
        return text == number(0, places) ? text : (v < 0 ? "\u{2212}" : "+") + text
    }

    static func month(of day: DayKey) -> [DayKey] {
        let first = DayKey(year: day.year, month: day.month, day: 1)
        return (0..<31).map { first.adding($0) }.filter { $0.month == day.month }
    }

    static func noun(_ kind: ActivityKind, _ n: Int) -> String {
        let one = switch kind {
        case .walk: "dog walk"
        case .run: "run"
        case .bike: "ride"
        case .swim: "swim"
        default: "\(kind.name.lowercased()) session"
        }
        return n == 1 ? one : one + "s"
    }

    private static func motion(_ kind: ActivityKind) -> String {
        switch kind {
        case .walk: "walking"
        case .run: "running"
        case .bike: "cycling"
        case .swim: "swimming"
        default: kind.name.lowercased()
        }
    }

    // MARK: Sums

    /// Something that got done, with its numbers put back from the recording they came from.
    struct Session: Hashable {
        var id: UUID
        var day: DayKey
        var kind: ActivityKind
        var minutes: Double?
        var km: Double?
        var kcal: Double?
        var recordIDs: Set<String>

        /// Recorded once, but the recording isn't at hand, so any total would come out too low.
        var isMissingNumbers: Bool { !recordIDs.isEmpty && minutes == nil }

        init(_ a: PlannedActivity, on day: DayKey, recordings: [RecordedWorkout]) {
            (id, self.day, kind) = (a.id, day, a.kind)
            let c = a.completion, ids = c?.allIDs ?? []
            let mine = recordings.filter { ids.contains($0.id) }
            let lead = mine.filter(\.fromTonal).map(\.minutes).max() ?? mine.map(\.minutes).max()
            recordIDs = ids
            minutes = c?.minutes ?? lead?.rounded()
            km = c?.km ?? mine.compactMap(\.km).max()
            kcal = c?.kcal ?? mine.compactMap(\.kcal).max()
        }
    }

    struct Log {
        var all: [Session]
        var recordings: [RecordedWorkout]
        var firstDay: DayKey?
        var today: DayKey

        init(days: [DayRecord], recordings: [RecordedWorkout], today: DayKey) {
            all = days.filter { $0.day <= today }.sorted { $0.day < $1.day }
                .flatMap { d in d.activities.filter { $0.status == .done }.map { Session($0, on: d.day, recordings: recordings) } }
            self.recordings = recordings
            firstDay = days.map(\.day).min()
            self.today = today
        }

        func sessions(in span: [DayKey]) -> [Session] {
            let span = Set(span)
            return all.filter { span.contains($0.day) }
        }

        /// Nothing is known from before Lilac was in use, so a count that starts midway says so.
        private func since(_ start: DayKey, _ usual: String) -> String {
            guard let firstDay, firstDay > start else { return usual }
            return "since \(firstDay.date(minute: 720).formatted(.dateTime.month(.abbreviated).day()))"
        }
        func weekName(_ day: DayKey) -> String { since(day.weekStart, day.weekStart == today.weekStart ? "this week" : "that week") }
        func monthName(_ day: DayKey) -> String { since(DayKey(year: day.year, month: day.month, day: 1), "in \(day.date(minute: 720).formatted(.dateTime.month(.abbreviated)))") }

        /// Minutes so far that week, and how they compare with the same days a week earlier.
        func minutes(week day: DayKey) -> [ShareStat] {
            let span = day.week.filter { $0 <= today }, now = sessions(in: span)
            guard !now.contains(where: \.isMissingNumbers) else { return [] }
            let total = now.compactMap(\.minutes).reduce(0, +)
            guard total > 0 else { return [] }
            let all = now.allSatisfy { $0.minutes != nil }
            var out = [ShareStat(id: "weekMinutes", value: number(total, 0), unit: "min", label: (all ? "" : "recorded ") + weekName(day), place: .tile)]

            let before = span.map { $0.adding(-7) }, then = sessions(in: before)
            let earlier = then.compactMap(\.minutes).reduce(0, +)
            // One session ticked by hand has no minutes, and then the two weeks can't be compared.
            guard all, then.allSatisfy({ $0.minutes != nil }), earlier > 0, let firstDay, firstDay <= before[0], let last = span.last else { return out }
            let change = total - earlier
            let until = span.count == 7 ? "vs the week before" : span.count == 1 ? "vs last Monday" : "vs Mon to \(last.weekday.short) last week"
            out.append(ShareStat(id: "minutesChange", value: signed(change, 0), unit: "min", label: until, place: .tile, startsOn: change > 0))
            return out
        }

        func distance(_ sessions: [Session], what: String, day: DayKey) -> ShareStat? {
            let known = sessions.compactMap(\.km).filter { $0 > 0 }
            guard known.count > 1, !sessions.contains(where: \.isMissingNumbers) else { return nil }
            let label = "\(what) \(known.count == sessions.count ? "" : "recorded ")\(monthName(day))"
            return ShareStat(id: "monthDistance", value: number(known.reduce(0, +), 1), unit: "km", label: label, place: .tile)
        }

        /// Only when it beats at least two others, all of them known, over a full 30 days of using Lilac.
        func best(_ mine: Session) -> ShareStat? {
            let from = mine.day.adding(-29)
            guard let firstDay, firstDay <= from else { return nil }
            let others = all.filter { $0.id != mine.id && $0.kind == mine.kind && $0.day >= from }
            guard others.count >= 2 else { return nil }
            let loose = recordings.filter { $0.kind == mine.kind && !mine.recordIDs.contains($0.id) && DayKey($0.start) >= from }
            func leads(_ value: Double?, _ rest: [Double?], _ unlisted: [Double]) -> Bool {
                guard let value, value > 0, !rest.contains(nil) else { return false }
                return (rest.compactMap { $0 } + unlisted).allSatisfy { $0 < value }
            }
            guard leads(mine.km, others.map(\.km), loose.compactMap(\.km)) || (mine.km == nil && leads(mine.minutes, others.map(\.minutes), loose.map { $0.minutes.rounded() })) else { return nil }
            return ShareStat(id: "best", value: "Longest", label: "\(noun(mine.kind, 1)) in 30 days", place: .badge)
        }
    }
}

public enum SharePicture {
    /// What a PNG needs to be drawn in the right colours. iOS adds an Exif block even when given nothing to put in it.
    private static let needed: Set<String> = ["IHDR", "PLTE", "tRNS", "sRGB", "gAMA", "cHRM", "iCCP", "IDAT", "IEND"]

    /// Nil when this isn't a complete PNG, so a file that couldn't be cleaned is never shared.
    public static func withoutMetadata(_ png: Data) -> Data? {
        let bytes = [UInt8](png), head: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard bytes.starts(with: head) else { return nil }
        var out = Data(head), at = 8
        while at + 12 <= bytes.count {
            // Length, type, body, checksum.
            let end = at + 12 + bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            guard end <= bytes.count else { return nil }
            let type = String(decoding: bytes[at + 4..<at + 8], as: UTF8.self)
            if needed.contains(type) { out.append(contentsOf: bytes[at..<end]) }
            if type == "IEND" { return out }
            at = end
        }
        return nil
    }
}
