import CryptoKit
import Foundation

/// Everything the user entered. Readings that came from Apple Health are not part of this.
public struct Archive: Codable, Hashable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var createdAt: Date
    public var profile: Profile
    public var schedule: Schedule
    public var usualWeek: UsualWeek
    public var foods: [Food]
    public var days: [DayRecord]
    public var measurements: [BodyMeasurement]
    public var plannedWeeks: [DayKey]
    public var savedWorkouts: [SavedWorkout]?
    public var followedProgram: FollowedProgram?
    public var hiddenHomeFoods: [String]?

    public init(createdAt: Date, profile: Profile, schedule: Schedule, usualWeek: UsualWeek, foods: [Food],
                days: [DayRecord], measurements: [BodyMeasurement], plannedWeeks: [DayKey],
                savedWorkouts: [SavedWorkout]? = nil, followedProgram: FollowedProgram? = nil, hiddenHomeFoods: [String]? = nil) {
        self.followedProgram = followedProgram
        self.hiddenHomeFoods = hiddenHomeFoods
        self.savedWorkouts = savedWorkouts
        self.version = Self.currentVersion
        self.createdAt = createdAt
        self.profile = profile
        self.schedule = schedule
        self.usualWeek = usualWeek
        self.foods = foods
        self.days = days
        self.measurements = measurements
        self.plannedWeeks = plannedWeeks
    }

    public func withoutHealthData() -> Archive {
        var copy = self
        copy.days = days.map { $0.withoutHealthData() }
        return copy
    }
}

public extension DayRecord {
    /// Drops numbers read from Apple Health. The "done" mark stays and the numbers sync again.
    /// Used for the database too, since the phone's own iCloud backup includes it.
    func withoutHealthData() -> DayRecord {
        var copy = self
        for i in copy.activities.indices {
            guard var c = copy.activities[i].completion else { continue }
            c.kcal = nil
            c.km = nil
            if c.source != .manual { c.minutes = nil }
            copy.activities[i].completion = c
        }
        return copy
    }
}

public enum BackupError: Error, Equatable { case notABackup, wrongKey, tooNew }

/// 160 random bits, shown as eight groups of four letters and digits.
public struct RecoveryKey: Hashable, Sendable, CustomStringConvertible {
    // No I, L, O or U, so a handwritten key reads back unambiguously.
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    public let characters: String

    public init() {
        var rng = SystemRandomNumberGenerator()
        characters = String((0..<32).map { _ in Self.alphabet[Int.random(in: 0..<32, using: &rng)] })
    }

    public init?(_ typed: String) {
        let cleaned = typed.uppercased().filter { $0.isLetter || $0.isNumber }
            .map { c -> Character in c == "O" ? "0" : (c == "I" || c == "L") ? "1" : c }
        guard cleaned.count == 32, cleaned.allSatisfy(Self.alphabet.contains) else { return nil }
        characters = String(cleaned)
    }

    public var description: String {
        stride(from: 0, to: 32, by: 4).map { i in
            let s = characters.index(characters.startIndex, offsetBy: i)
            return String(characters[s..<characters.index(s, offsetBy: 4)])
        }.joined(separator: "-")
    }

    var symmetric: SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(characters.utf8)),
                               salt: Data("lilac.backup".utf8), info: Data("v1".utf8), outputByteCount: 32)
    }
}

public enum BackupFile {
    private static let magic = Data("LILAC1\n".utf8)

    public static func seal(_ archive: Archive, key: RecoveryKey) throws -> Data {
        let body = try encoder.encode(archive.withoutHealthData())
        guard let box = try AES.GCM.seal(body, using: key.symmetric, authenticating: magic).combined else { throw BackupError.notABackup }
        return magic + box
    }

    public static func open(_ data: Data, key: RecoveryKey) throws -> Archive {
        guard data.starts(with: magic) else { throw BackupError.notABackup }
        guard let box = try? AES.GCM.SealedBox(combined: Data(data.dropFirst(magic.count))) else { throw BackupError.notABackup }
        guard let body = try? AES.GCM.open(box, using: key.symmetric, authenticating: magic) else { throw BackupError.wrongKey }
        struct Header: Decodable { var version: Int }
        guard let header = try? decoder.decode(Header.self, from: body) else { throw BackupError.notABackup }
        guard header.version <= Archive.currentVersion else { throw BackupError.tooNew }
        return try decoder.decode(Archive.self, from: body)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = .sortedKeys
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    /// One file per phone per day, so two phones can share a folder.
    public static func name(for day: DayKey, phone: String) -> String { "Lilac \(phone) \(day).lilacbackup" }

    /// This phone's files to delete so only the newest `keep` remain. Names sort by date.
    public static func expired(_ names: [String], phone: String, keep: Int = 14) -> [String] {
        Array(names.filter { $0.hasPrefix("Lilac \(phone) ") && $0.hasSuffix(".lilacbackup") }.sorted().dropLast(keep))
    }
}

/// Plain JSON the two phones can exchange, and the one-time import of the sheet's history.
public struct PlanFile: Codable, Sendable {
    public var lilac: Int
    public var usualWeek: UsualWeek?
    public var foods: [Food]?
    public var measurements: [BodyMeasurement]?

    public init(usualWeek: UsualWeek? = nil, foods: [Food]? = nil, measurements: [BodyMeasurement]? = nil) {
        lilac = 1
        self.usualWeek = usualWeek
        self.foods = foods
        self.measurements = measurements
    }

    public func data() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    public static func read(_ data: Data) throws -> PlanFile {
        guard let file = try? JSONDecoder().decode(PlanFile.self, from: data) else { throw BackupError.notABackup }
        guard file.lilac <= 1 else { throw BackupError.tooNew }
        return file
    }
}
