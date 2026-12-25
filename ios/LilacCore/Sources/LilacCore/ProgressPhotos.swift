import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Which side of the body a photo shows. A name from a newer version is kept as it is.
public struct PhotoAngle: RawRepresentable, Hashable, Sendable, Identifiable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var id: String { rawValue }
    public var name: String { rawValue.capitalized }

    public static let front = PhotoAngle(rawValue: "front")
    public static let side = PhotoAngle(rawValue: "side")
    public static let back = PhotoAngle(rawValue: "back")
    public static let all = [front, side, back]
}

/// One photo on disk. Everything needed to find it again is in the file's name, so photos never depend on
/// the database being readable, and nothing about them is in a measurement, a backup or a plan file.
public struct PhotoFile: Hashable, Sendable, Identifiable {
    public enum State: String, Sendable {
        /// Still being written. Never a whole photo.
        case partial
        /// Being saved or deleted together with its measurement. The database decides which one happened.
        case pending
        /// Saved. Only the person deletes it.
        case kept
    }

    public var id: UUID
    public var measurement: UUID
    public var angle: PhotoAngle
    /// The measurement's date, so the photo still has one if a restore takes the measurement away.
    public var day: DayKey
    /// Milliseconds. The newest photo of an angle is the current one.
    public var added: Int64
    public var state: State

    public init(id: UUID = UUID(), measurement: UUID, angle: PhotoAngle, day: DayKey, added: Int64, state: State = .pending) {
        self.id = id
        self.measurement = measurement
        self.angle = angle
        self.day = day
        self.added = added
        self.state = state
    }

    public var name: String { "\(day)~\(added)~\(measurement.uuidString)~\(angle.rawValue)~\(id.uuidString).\(state.rawValue)" }

    public init?(name: String) {
        let halves = name.split(separator: ".")
        guard halves.count == 2, let state = State(rawValue: String(halves[1])) else { return nil }
        let p = halves[0].split(separator: "~").map(String.init)
        guard p.count == 5, let day = DayKey(p[0]), let added = Int64(p[1]), let measurement = UUID(uuidString: p[2]), let id = UUID(uuidString: p[4]) else { return nil }
        self.init(id: id, measurement: measurement, angle: PhotoAngle(rawValue: p[3]), day: day, added: added, state: state)
    }

    /// Ties the contents to this photo, so one file can't stand in for another.
    var seal: Data { Data("lilac.photo.1~\(id.uuidString)~\(measurement.uuidString)~\(angle.rawValue)".utf8) }
}

/// What to do with the files once the database has opened. A kept photo is never removed because its measurement
/// is missing: a restore can take a measurement away, and undoing the restore brings it back.
public struct PhotoCleanup: Hashable, Sendable {
    public var remove: [PhotoFile] = []
    public var rename: [(from: PhotoFile, to: PhotoFile)] { changes.map { ($0.from, $0.to) } }
    private struct Change: Hashable, Sendable { var from: PhotoFile, to: PhotoFile }
    private var changes: [Change] = []

    /// `known` is every saved measurement, or nil when the database can't say, and then nothing whole is removed.
    public init(_ files: [PhotoFile], known: [UUID: DayKey]?) {
        for f in files {
            if f.state == .partial { remove.append(f); continue }
            var to = f
            to.state = .kept
            if let known {
                if let day = known[f.measurement] {
                    // The person replaced it with a newer photo of the same angle.
                    if files.contains(where: { $0.state != .partial && $0.measurement == f.measurement && $0.angle == f.angle && $0.added > f.added }) {
                        remove.append(f)
                        continue
                    }
                    to.day = day
                } else if f.state == .pending {
                    remove.append(f)
                    continue
                }
            }
            if to != f { changes.append(Change(from: f, to: to)) }
        }
    }
}

/// The encrypted photos in one folder of the app's own container.
public struct PhotoFolder: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    private func path(_ f: PhotoFile) -> URL { url.appending(path: f.name) }

    /// Newest first. Files Lilac doesn't recognise are left alone.
    public func files() -> [PhotoFile] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).compactMap(PhotoFile.init(name:))
            .sorted { ($0.day, $0.added) > ($1.day, $1.added) }
    }

    /// Out of iCloud and computer backups, and unreadable while the phone is locked.
    private func prepare() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
        try leaveOutOfBackup(url)
    }

    private func leaveOutOfBackup(_ url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    /// Stays pending until `settle` runs after the measurement itself is saved.
    public func add(_ jpeg: Data, measurement: UUID, angle: PhotoAngle, day: DayKey, key: SymmetricKey, now: Date = .now) throws -> PhotoFile {
        try prepare()
        // A clock set back must not make the new photo look older than the one it replaces.
        let last = files().filter { $0.measurement == measurement && $0.angle == angle }.map(\.added).max() ?? 0
        var file = PhotoFile(measurement: measurement, angle: angle, day: day, added: max(Int64(now.timeIntervalSince1970 * 1000), last + 1), state: .partial)
        guard let box = try AES.GCM.seal(jpeg, using: key, authenticating: file.seal).combined else { throw CocoaError(.fileWriteUnknown) }
        let partial = path(file)
        do {
            #if os(iOS)
            try box.write(to: partial, options: .completeFileProtection)
            #else
            try box.write(to: partial)
            #endif
            try leaveOutOfBackup(partial)
            file.state = .pending
            try FileManager.default.moveItem(at: partial, to: path(file))
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        return file
    }

    public func open(_ file: PhotoFile, key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: path(file))), using: key, authenticating: file.seal)
    }

    /// False when any of them is still there.
    @discardableResult
    public func remove(_ files: [PhotoFile]) -> Bool {
        var all = true
        for f in files {
            try? FileManager.default.removeItem(at: path(f))
            if FileManager.default.fileExists(atPath: path(f).path) { all = false }
        }
        return all
    }

    /// Call just before a measurement is deleted, then `settle` once the database has answered.
    public func hold(measurement: UUID) {
        for f in files() where f.measurement == measurement && f.state == .kept {
            var to = f
            to.state = .pending
            try? FileManager.default.moveItem(at: path(f), to: path(to))
        }
    }

    /// Finishes whatever was interrupted. Safe to run at any time and as often as you like.
    public func settle(known: [UUID: DayKey]?) {
        let plan = PhotoCleanup(files(), known: known)
        remove(plan.remove)
        for (from, to) in plan.rename { try? FileManager.default.moveItem(at: path(from), to: path(to)) }
    }
}

public enum PhotoImage {
    /// Draws the picture again at a sensible size. Only pixels are copied, so location, camera and time are gone.
    public static func clean(_ data: Data, longSide: Int = 2048) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: longSide, kCGImageSourceShouldCacheImmediately: true]
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? out as Data : nil
    }
}
