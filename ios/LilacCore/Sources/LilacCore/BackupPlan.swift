import Foundation

/// How often Lilac backs up by itself. Counted in calendar days, so an hour earlier next week still counts as a week.
public enum BackupCadence: String, Codable, CaseIterable, Identifiable, Sendable {
    case daily, weekly, monthly, off
    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .daily: "Every day"
        case .weekly: "Every week"
        case .monthly: "Every month"
        case .off: "Off"
        }
    }

    var days: Int? {
        switch self {
        case .daily: 1
        case .weekly: 7
        case .monthly: 30
        case .off: nil
        }
    }

    /// `moved` is true when backups can now go somewhere safer than the last one did. That one waits a day at most.
    public func isDue(last: DayKey?, today: DayKey, moved: Bool = false) -> Bool {
        guard let days else { return false }
        guard let last else { return true }
        let age = last.days(until: today)
        // More than a day ahead means the clock was wrong then. One day is only a flight west.
        return age < -1 || age >= (moved ? 1 : days)
    }

    /// Three days past due. `since` is when this schedule began, so a new phone or a changed setting isn't late at once.
    public func isLate(last: DayKey?, since: DayKey, today: DayKey) -> Bool {
        guard let days else { return false }
        return max(last ?? since, since).days(until: today) > days + 3
    }
}

/// What to do about the recovery key before writing a backup. A second key must never replace one still on its way
/// from iCloud Keychain, because the newest one wins there and the old backups would stay shut.
public enum BackupKeyAction: Equatable, Sendable {
    case useSaved, makeNew, askForKey, wait

    /// - hasKey: nil when the keychain couldn't be read.
    /// - existing: how many backups are already in the folder; nil when that couldn't be checked.
    public static func decide(hasKey: Bool?, existing: Int?, allowNew: Bool = false) -> BackupKeyAction {
        guard let hasKey else { return .wait }
        if hasKey { return .useSaved }
        if allowNew { return .makeNew }
        guard let existing else { return .wait }
        return existing == 0 ? .makeNew : .askForKey
    }
}

/// A backup file, read from its name.
public struct BackupEntry: Hashable, Sendable, Identifiable {
    public let name: String
    public let phone: String
    public let day: DayKey
    public var id: String { name }

    public init?(name: String) {
        let real = BackupFile.realName(name)
        guard real.hasPrefix("Lilac "), BackupFile.isBackup(real) else { return nil }
        let parts = real.dropLast(BackupFile.suffix.count).split(separator: " ")
        // A copy made in Files ends in " 2".
        guard parts.count >= 3, let day = DayKey(String(parts[2])) else { return nil }
        self.name = real
        phone = String(parts[1])
        self.day = day
    }

    /// Newest first, and this phone's own first within a day.
    public static func newestFirst(_ entries: [BackupEntry], phone: String) -> [BackupEntry] {
        entries.sorted { a, b in
            if a.day != b.day { return a.day > b.day }
            if (a.phone == phone) != (b.phone == phone) { return a.phone == phone }
            return a.name < b.name
        }
    }

    /// The newest backup of each phone. A recovery key that opens none of these is the wrong one.
    public static func newestOfEachPhone(_ entries: [BackupEntry]) -> [BackupEntry] {
        Dictionary(grouping: entries, by: \.phone).values.compactMap { $0.max { ($0.day, $0.name) < ($1.day, $1.name) } }
            .sorted { ($0.day, $0.name) > ($1.day, $1.name) }
    }
}

public extension BackupFile {
    static let suffix = ".lilacbackup"

    /// iCloud can list a file that isn't downloaded as ".name.icloud".
    static func realName(_ name: String) -> String {
        name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(7)) : name
    }

    static func isBackup(_ name: String) -> Bool { realName(name).hasSuffix(suffix) }

    /// This phone's files to delete after a good backup. Nothing goes when this backup holds fewer days than an
    /// earlier one did, so a nearly empty phone never pushes out good backups.
    static func toPrune(_ names: [String], phone: String, days: Int, most: Int) -> [String] {
        days < most ? [] : expired(Array(Set(names.map(realName))), phone: phone)
    }
}
