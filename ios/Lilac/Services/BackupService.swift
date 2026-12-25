import Foundation
import LilacCore
import Observation
import UIKit

/// Encrypted backups in a folder the user picked in Files. iOS gives no guarantee about background
/// time, so this runs whenever the app leaves the screen and says plainly when the last one worked.
@MainActor @Observable
final class BackupService {
    static let shared = BackupService()
    private let defaults = UserDefaults.standard

    private(set) var folderName: String?
    private(set) var lastSuccess: Date?
    private(set) var lastError: String?

    private init() {
        folderName = defaults.string(forKey: "backup.folderName")
        lastSuccess = defaults.object(forKey: "backup.last") as? Date
    }

    var isOn: Bool { folderName != nil }
    var isLate: Bool { isOn && (lastSuccess ?? .distantPast) < .now.addingTimeInterval(-3 * 86_400) }

    /// Kept in iCloud Keychain so it reaches a new iPhone, and shown to the user to write down.
    func recoveryKey() -> RecoveryKey? {
        if let saved = Keychain.get(.recoveryKey).flatMap({ RecoveryKey($0) }) { return saved }
        guard Keychain.isMissing(.recoveryKey) else { return nil }
        let key = RecoveryKey()
        return Keychain.set(.recoveryKey, key.description) ? key : nil
    }

    private var phone: String {
        if let id = defaults.string(forKey: "backup.phone") { return id }
        let id = String(UUID().uuidString.prefix(4))
        defaults.set(id, forKey: "backup.phone")
        return id
    }

    enum KeyChoice { case ask, makeNew, use(RecoveryKey) }

    /// False when the folder already holds backups and this phone has no key: ask before making a second one,
    /// since the first may still be on its way from iCloud Keychain.
    @discardableResult
    func turnOn(folder: URL, key: KeyChoice = .ask) -> Bool {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        do {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            switch key {
            case .ask: if Keychain.isMissing(.recoveryKey), names.contains(where: { $0.hasSuffix(".lilacbackup") }) { return false }
            case .use(let k): Keychain.set(.recoveryKey, k.description)
            case .makeNew: break
            }
            defaults.set(try folder.bookmarkData(), forKey: "backup.folder")
            // The top of "On My iPhone" has an internal name nobody would recognise.
            let name = folder.lastPathComponent == "File Provider Storage" ? "On My iPhone" : folder.lastPathComponent
            defaults.set(name, forKey: "backup.folderName")
            folderName = name
            run()
        } catch {
            lastError = "Lilac can't write to that folder. Pick another one."
        }
        return true
    }

    func turnOff() {
        defaults.removeObject(forKey: "backup.folder")
        defaults.removeObject(forKey: "backup.folderName")
        folderName = nil
        lastError = nil
    }

    func runIfNeeded() {
        guard isOn, (lastSuccess ?? .distantPast) < .now.addingTimeInterval(-3600) else { return }
        let task = UIApplication.shared.beginBackgroundTask()
        run()
        UIApplication.shared.endBackgroundTask(task)
    }

    func run() {
        // An unread or unfinished database would replace a good backup with an empty one.
        guard isOn, AppStore.shared.isOpen, AppStore.shared.onboarded else { return }
        do {
            guard let bookmark = defaults.data(forKey: "backup.folder") else { return }
            guard let key = recoveryKey() else { throw ServiceError.rejected("The recovery key couldn't be saved to the keychain.") }
            var stale = false
            let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
            guard folder.startAccessingSecurityScopedResource() else { throw ServiceError.rejected("Lilac lost access to the backup folder. Choose it again.") }
            defer { folder.stopAccessingSecurityScopedResource() }
            if stale { defaults.set(try folder.bookmarkData(), forKey: "backup.folder") }

            let archive = AppStore.shared.archive()
            let data = try BackupFile.seal(archive, key: key)
            let file = folder.appending(path: BackupFile.name(for: DayKey(.now), phone: phone))
            var coordination: NSError?
            var failure: Error?
            NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordination) { url in
                do { try data.write(to: url, options: .atomic) } catch { failure = error }
            }
            if let error = coordination ?? failure { throw error }

            // Never let a nearly empty phone push out good backups.
            let size = archive.days.count
            if size >= defaults.integer(forKey: "backup.days") {
                defaults.set(size, forKey: "backup.days")
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                for name in BackupFile.expired(names, phone: phone) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
            }
            lastSuccess = .now
            lastError = nil
            defaults.set(lastSuccess, forKey: "backup.last")
        } catch {
            lastError = (error as? ServiceError)?.localizedDescription ?? "The last backup failed: \(error.localizedDescription)"
        }
    }

    /// Reads and checks the whole file before touching anything, then keeps a copy of what is being replaced.
    func restore(from file: URL, typedKey: String?) throws {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        // Coordinated, so a backup still in iCloud is downloaded first.
        var coordination: NSError?
        var read: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: file, error: &coordination) { url in read = Result { try Data(contentsOf: url) } }
        if let coordination { throw coordination }
        guard let data = try read?.get() else { throw BackupError.notABackup }
        guard let key = typedKey.map({ RecoveryKey($0) }) ?? Keychain.get(.recoveryKey).flatMap({ RecoveryKey($0) }) else { throw BackupError.wrongKey }
        let archive = try BackupFile.open(data, key: key)
        // This phone's own key stays: its earlier backups need it.
        if Keychain.isMissing(.recoveryKey) { Keychain.set(.recoveryKey, key.description) }
        if AppStore.shared.isOpen, AppStore.shared.onboarded, let current = recoveryKey() {
            try BackupFile.seal(AppStore.shared.archive(), key: current).write(to: Self.safetyCopy, options: .atomic)
        }
        try AppStore.shared.restore(archive)
    }

    private static let safetyCopy = URL.applicationSupportDirectory.appending(path: "Lilac/before-restore.lilacbackup")
    var canUndoRestore: Bool { FileManager.default.fileExists(atPath: Self.safetyCopy.path) }
    func undoRestore() throws { try restore(from: Self.safetyCopy, typedKey: nil) }
}

extension BackupError: @retroactive LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notABackup: "That file isn't a Lilac backup, or it's damaged."
        case .wrongKey: "That recovery key doesn't open this backup."
        case .tooNew: "That file was made by a newer version of Lilac. Update the app first."
        }
    }
}
