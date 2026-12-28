import Foundation
import SQLite3

/// A small SQLite table of JSON documents. Each day, measurement or setting is one row,
/// written whole inside a transaction. The app process is the only writer.
final class Database {
    enum Kind: String { case setting, day, measurement }
    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { "Lilac could not save to this iPhone (\(message))." }
    }

    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw failure() }
        try run("PRAGMA journal_mode=WAL")
        try run("CREATE TABLE IF NOT EXISTS doc (kind TEXT NOT NULL, key TEXT NOT NULL, json BLOB NOT NULL, PRIMARY KEY (kind, key)) WITHOUT ROWID")
    }

    deinit { sqlite3_close(db) }

    static var defaultURL: URL {
        #if DEBUG
        if Demo.isOn { return Demo.url }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Lilac/lilac.sqlite")
    }

    /// Moves an unreadable database out of the way, kept under a dated name, so a backup can be restored.
    static func setAside() throws {
        let stamp = Int(Date.now.timeIntervalSince1970)
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: defaultURL.path + suffix)
            guard FileManager.default.fileExists(atPath: from.path) else { continue }
            try FileManager.default.moveItem(at: from, to: URL(fileURLWithPath: defaultURL.path + ".unreadable-\(stamp)" + suffix))
        }
    }

    func put<T: Encodable>(_ kind: Kind, _ key: String, _ value: T) throws {
        let data = try encoder.encode(value)
        try statement("INSERT OR REPLACE INTO doc (kind, key, json) VALUES (?, ?, ?)") { s in
            sqlite3_bind_text(s, 1, kind.rawValue, -1, Self.transient)
            sqlite3_bind_text(s, 2, key, -1, Self.transient)
            _ = data.withUnsafeBytes { sqlite3_bind_blob(s, 3, $0.baseAddress, Int32(data.count), Self.transient) }
            guard sqlite3_step(s) == SQLITE_DONE else { throw failure() }
        }
    }

    func get<T: Decodable>(_ kind: Kind, _ key: String, as type: T.Type) throws -> T? {
        try rows("SELECT json FROM doc WHERE kind = ? AND key = ?", [kind.rawValue, key]).first.map { try decoder.decode(T.self, from: $0) }
    }

    func all<T: Decodable>(_ kind: Kind, as type: T.Type) throws -> [T] {
        try rows("SELECT json FROM doc WHERE kind = ? ORDER BY key", [kind.rawValue]).map { try decoder.decode(T.self, from: $0) }
    }

    func delete(_ kind: Kind, _ key: String) throws {
        try statement("DELETE FROM doc WHERE kind = ? AND key = ?") { s in
            sqlite3_bind_text(s, 1, kind.rawValue, -1, Self.transient)
            sqlite3_bind_text(s, 2, key, -1, Self.transient)
            guard sqlite3_step(s) == SQLITE_DONE else { throw failure() }
        }
    }

    /// All or nothing: a failure part way leaves the old rows in place.
    func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    func removeEverything() throws { try run("DELETE FROM doc") }

    private func run(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func rows(_ sql: String, _ args: [String]) throws -> [Data] {
        var out: [Data] = []
        try statement(sql) { s in
            for (i, a) in args.enumerated() { sqlite3_bind_text(s, Int32(i + 1), a, -1, Self.transient) }
            var code = sqlite3_step(s)
            while code == SQLITE_ROW {
                if let bytes = sqlite3_column_blob(s, 0) { out.append(Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 0)))) }
                code = sqlite3_step(s)
            }
            guard code == SQLITE_DONE else { throw failure() }
        }
        return out
    }

    private func statement(_ sql: String, _ body: (OpaquePointer?) throws -> Void) throws {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(s) }
        try body(s)
    }

    private func failure() -> Failure { Failure(message: String(cString: sqlite3_errmsg(db))) }
}
