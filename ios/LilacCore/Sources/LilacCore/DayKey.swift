import Foundation

/// A calendar day with no time or timezone attached. Everything the user plans or
/// checks off belongs to one of these, so travel never moves a meal to another day.
public struct DayKey: Hashable, Comparable, Sendable, Codable, CustomStringConvertible, Identifiable {
    public let year: Int
    public let month: Int
    public let day: Int

    public var id: String { description }

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(_ date: Date, calendar: Calendar = .current) {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    public init?(_ string: String) {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let key = DayKey(raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad day \(raw)"))
        }
        self = key
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }

    public static func < (a: DayKey, b: DayKey) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    // Day arithmetic runs in UTC so daylight saving can never skip or repeat a day.
    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private var utcNoon: Date {
        Self.utc.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    public func adding(_ days: Int) -> DayKey {
        DayKey(utcNoon.addingTimeInterval(Double(days) * 86_400), calendar: Self.utc)
    }

    public func days(until other: DayKey) -> Int {
        Int((other.utcNoon.timeIntervalSince(utcNoon) / 86_400).rounded())
    }

    public var weekday: Weekday {
        let sundayFirst = Self.utc.component(.weekday, from: utcNoon)
        return Weekday(rawValue: (sundayFirst + 5) % 7 + 1) ?? .monday
    }

    /// Monday of this day's week, matching the sheet's Monday-first plan.
    public var weekStart: DayKey { adding(1 - weekday.rawValue) }
    public var week: [DayKey] { (0..<7).map { weekStart.adding($0) } }

    /// A real instant on this day, in the phone's timezone.
    public func date(minute: Int = 0, calendar: Calendar = .current) -> Date {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: minute / 60, minute: minute % 60)) ?? utcNoon
    }
}

public enum Weekday: Int, CaseIterable, Codable, Sendable, Identifiable {
    case monday = 1, tuesday, wednesday, thursday, friday, saturday, sunday
    public var id: Int { rawValue }
    public var name: String {
        ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][rawValue - 1]
    }
    public var short: String { String(name.prefix(3)) }
}

public extension Date {
    /// Minutes since local midnight.
    func minuteOfDay(calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: self)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}
