import Foundation
import LilacCore
import Observation
import UIKit

/// Encrypted backups that run by themselves: to Lilac's own iCloud Drive folder, to this iPhone when iCloud is off,
/// or to the folder picked in the first build. iOS promises no background time, so this runs when the app leaves the
/// screen, tries again on opening when that didn't work, and says plainly when the last one did.
@MainActor @Observable
final class BackupService {
    static let shared = BackupService()

    enum Place: String { case icloud, phone, folder }
    enum Problem: Codable, Equatable {
        /// Backups exist but the key that opens them isn't here.
        case needsKey
        /// Couldn't tell yet whether there are earlier backups.
        case waiting
        /// The folder picked in the first build can't be reached.
        case folderLost
        case failed(String)
    }

    @ObservationIgnored private let defaults = UserDefaults.standard

    private(set) var cadence: BackupCadence
    private(set) var place: Place?
    private(set) var lastSuccess: Date?
    private(set) var problem: Problem?
    private(set) var upload = BackupFolder.Upload.unknown
    private(set) var isBusy = false
    /// Set when Lilac makes a key, until the person has seen it or put the notice away.
    private(set) var keyUnsaved: Bool
    /// The folder picked in the first build. Nil for Lilac's own.
    private(set) var folderName: String?

    private init() {
        keyUnsaved = defaults.bool(forKey: "backup.keyUnsaved")
        cadence = defaults.string(forKey: "backup.every").flatMap(BackupCadence.init) ?? .weekly
        lastSuccess = defaults.object(forKey: "backup.last") as? Date
        folderName = defaults.string(forKey: "backup.folderName")
        place = defaults.string(forKey: "backup.place").flatMap(Place.init) ?? (folderName != nil && lastSuccess != nil ? .folder : nil)
        problem = defaults.data(forKey: "backup.problem").flatMap { try? JSONDecoder().decode(Problem.self, from: $0) }
        if defaults.string(forKey: "backup.since") == nil { since = DayKey(.now) }
    }

    // MARK: State

    var isOn: Bool { cadence != .off }

    /// The day the current schedule began.
    private var since: DayKey {
        get { defaults.string(forKey: "backup.since").flatMap { DayKey($0) } ?? DayKey(.now) }
        set { defaults.set(newValue.description, forKey: "backup.since") }
    }

    /// The last day a copy was known to be in iCloud, or the first day one was written for it.
    private var uploadedOn: DayKey? {
        get { defaults.string(forKey: "backup.uploadedOn").flatMap { DayKey($0) } }
        set { defaults.set(newValue?.description, forKey: "backup.uploadedOn") }
    }

    var isLate: Bool { cadence.isLate(last: lastSuccess.map { DayKey($0) }, since: since, today: DayKey(.now)) }

    /// Written on this phone, but nothing has reached iCloud for too long.
    var isUploadLate: Bool {
        guard place == .icloud, let uploadedOn else { return false }
        switch upload {
        case .unknown, .done: return false
        case .waiting, .failed: return cadence.isLate(last: uploadedOn, since: since, today: DayKey(.now))
        }
    }

    private var isDue: Bool {
        // Backups went to this iPhone only and iCloud has been turned on since.
        let moved = place == .phone && folderName == nil && BackupFolder.isICloudOn
        return problem != nil || cadence.isDue(last: lastSuccess.map { DayKey($0) }, today: DayKey(.now), moved: moved)
    }

    private func set(_ new: Problem?) {
        problem = new
        defaults.set(new.flatMap { try? JSONEncoder().encode($0) }, forKey: "backup.problem")
    }

    func setCadence(_ new: BackupCadence) {
        guard new != cadence else { return }
        cadence = new
        defaults.set(new.rawValue, forKey: "backup.every")
        since = DayKey(.now)
        if new == .off { set(nil) } else { runIfNeeded() }
    }

    func keySeen() {
        keyUnsaved = false
        defaults.set(false, forKey: "backup.keyUnsaved")
    }

    var phone: String {
        if let id = defaults.string(forKey: "backup.phone") { return id }
        let id = String(UUID().uuidString.prefix(4))
        defaults.set(id, forKey: "backup.phone")
        return id
    }

    /// Kept in iCloud Keychain so it reaches a new iPhone, and shown to the person to write down.
    /// Only reads: a key is made in one place, `perform`, after looking for earlier backups.
    var savedKey: RecoveryKey? { Keychain.get(.recoveryKey).flatMap { RecoveryKey($0) } }

    // MARK: Folder from the first build

    func choose(folder: URL) {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? folder.bookmarkData() else { return set(.folderLost) }
        // The top of "On My iPhone" has an internal name nobody would recognise.
        let name = folder.lastPathComponent == "File Provider Storage" ? "On My iPhone" : folder.lastPathComponent
        defaults.set(bookmark, forKey: "backup.folder")
        defaults.set(name, forKey: "backup.folderName")
        folderName = name
        run()
    }

    func useOwnFolder() {
        defaults.removeObject(forKey: "backup.folder")
        defaults.removeObject(forKey: "backup.folderName")
        folderName = nil
        run()
    }

    // MARK: Backing up

    /// When Lilac leaves the screen.
    func runIfNeeded() {
        if isOn, isDue { run() }
    }

    /// When Lilac comes to the front. The normal backup waits for the way out, when the day's changes are in.
    func cameForward() {
        if isOn, problem != nil || isLate { run() } else { Task { await checkUpload() } }
    }

    /// `newKey` is only true after the person chose to start over with a new key.
    func run(newKey: Bool = false) {
        // An unread or unfinished database would replace a good backup with an empty one.
        guard !isBusy, AppStore.shared.isOpen, AppStore.shared.onboarded else { return }
        isBusy = true
        var background = UIBackgroundTaskIdentifier.invalid
        func finish() {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        background = UIApplication.shared.beginBackgroundTask { finish() }
        Task {
            do {
                set(try await perform(allowNewKey: newKey))
            } catch {
                set(.failed((error as? ServiceError)?.localizedDescription ?? "The last backup failed. \(error.localizedDescription)"))
            }
            isBusy = false
            await checkUpload()
            finish()
        }
    }

    /// Returns what stopped it, or nil when a backup was written.
    private func perform(allowNewKey: Bool) async throws -> Problem? {
        let to: (place: Place, folder: URL)
        var scoped: URL?
        defer { scoped?.stopAccessingSecurityScopedResource() }
        if let bookmark = defaults.data(forKey: "backup.folder") {
            var stale = false
            guard let folder = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale), folder.startAccessingSecurityScopedResource() else { return .folderLost }
            scoped = folder
            guard FileManager.default.fileExists(atPath: folder.path) else { return .folderLost }
            if stale, let fresh = try? folder.bookmarkData() { defaults.set(fresh, forKey: "backup.folder") }
            to = (.folder, folder)
        } else if let folder = await BackupFolder.iCloud() {
            to = (.icloud, folder)
        } else {
            // Signed in, but iCloud didn't answer. Without a key this isn't the moment to make one.
            if BackupFolder.isICloudOn, Keychain.isMissing(.recoveryKey), !allowNewKey { return .waiting }
            to = (.phone, BackupFolder.onPhone)
        }

        // Only a phone without a key needs to know what's there, and only then is the slow look at iCloud worth it.
        var existing: Int?
        if savedKey == nil, !allowNewKey {
            existing = to.place == .icloud ? await BackupFolder.search()?.count
                                           : await BackupFolder.names(in: to.folder)?.count(where: BackupFile.isBackup)
        }
        // Asked again now: the key may have arrived meanwhile.
        let hasKey: Bool? = savedKey != nil ? true : Keychain.isMissing(.recoveryKey) ? false : nil
        switch BackupKeyAction.decide(hasKey: hasKey, existing: existing, allowNew: allowNewKey) {
        case .useSaved: break
        case .askForKey: return .needsKey
        case .wait: return .waiting
        case .makeNew:
            guard Keychain.set(.recoveryKey, RecoveryKey().description) else { throw ServiceError.rejected("The recovery key couldn't be saved to the keychain.") }
            keyUnsaved = true
            defaults.set(true, forKey: "backup.keyUnsaved")
        }
        guard let key = savedKey else { return .waiting }

        guard AppStore.shared.isOpen, AppStore.shared.onboarded else { return problem }
        let archive = AppStore.shared.archive()
        let data = try await BackupFolder.offMain { try BackupFile.seal(archive, key: key) }
        let name = BackupFile.name(for: DayKey(.now), phone: phone)
        try await BackupFolder.write(data, to: to.folder.appending(path: name))

        // The first copy for iCloud starts its own clock.
        if to.place == .icloud, place != .icloud || uploadedOn == nil { uploadedOn = DayKey(.now) }
        place = to.place
        lastSuccess = .now
        upload = to.place == .icloud ? .waiting : .unknown
        defaults.set(to.place.rawValue, forKey: "backup.place")
        defaults.set(lastSuccess, forKey: "backup.last")
        defaults.set(name, forKey: "backup.file")

        // Never let a nearly empty phone push out good backups.
        let most = defaults.integer(forKey: "backup.days")
        let old = BackupFile.toPrune(await BackupFolder.names(in: to.folder) ?? [], phone: phone, days: archive.days.count, most: most)
        defaults.set(max(most, archive.days.count), forKey: "backup.days")
        await BackupFolder.delete(old, in: to.folder)
        return nil
    }

    /// Written on this phone and safe in iCloud are two different things.
    func checkUpload() async {
        guard place == .icloud, let name = defaults.string(forKey: "backup.file") else { return }
        let state = await BackupFolder.upload(of: name)
        // A newer backup may have been written while iCloud answered.
        guard name == defaults.string(forKey: "backup.file"), place == .icloud else { return }
        upload = state
        if state == .done, let lastSuccess { uploadedOn = DayKey(lastSuccess) }
    }

    // MARK: Restoring

    struct Found: Identifiable, Hashable {
        var entry: BackupEntry
        var place: Place
        var url: URL
        /// The picked folder that has to be opened first.
        var scope: URL?
        var id: String { place.rawValue + entry.name }
    }

    /// Backups in every place Lilac may have put them, newest first. `sure` is false when iCloud couldn't be checked.
    func findBackups() async -> (backups: [Found], sure: Bool) {
        var found: [Found] = []
        var sure = true
        if await BackupFolder.iCloud() != nil {
            let files = await BackupFolder.search()
            sure = files != nil
            for url in files ?? [] {
                if let entry = BackupEntry(name: url.lastPathComponent) { found.append(Found(entry: entry, place: .icloud, url: url)) }
            }
        } else if BackupFolder.isICloudOn { sure = false }
        for name in await BackupFolder.names(in: BackupFolder.onPhone) ?? [] {
            if let entry = BackupEntry(name: name) { found.append(Found(entry: entry, place: .phone, url: BackupFolder.onPhone.appending(path: name))) }
        }
        var stale = false
        if let folder = defaults.data(forKey: "backup.folder").flatMap({ try? URL(resolvingBookmarkData: $0, bookmarkDataIsStale: &stale) }), folder.startAccessingSecurityScopedResource() {
            defer { folder.stopAccessingSecurityScopedResource() }
            for name in await BackupFolder.names(in: folder) ?? [] {
                if let entry = BackupEntry(name: name) { found.append(Found(entry: entry, place: .folder, url: folder.appending(path: name), scope: folder)) }
            }
        }
        let byName = Dictionary(grouping: found, by: \.entry)
        return (BackupEntry.newestFirst(Array(byName.keys), phone: phone).flatMap { byName[$0] ?? [] }, sure)
    }

    /// A backup that was read and checked. Nothing has been replaced yet.
    struct Opened { var archive: Archive; var key: RecoveryKey }

    /// Without a typed key, tries the one on this phone. Throws `wrongKey` when a key has to be asked for.
    func open(_ file: URL, scope: URL? = nil, typed: RecoveryKey? = nil) async throws -> Opened {
        let data = try await BackupFolder.read(file, inside: scope)
        guard let key = typed ?? savedKey else {
            // Says so at once when the file isn't a backup at all, instead of asking for its key first.
            _ = try BackupFile.open(data, key: RecoveryKey())
            throw BackupError.wrongKey
        }
        return Opened(archive: try await BackupFolder.offMain { try BackupFile.open(data, key: key) }, key: key)
    }

    /// Keeps a copy of what is being replaced, then replaces it.
    func restore(_ opened: Opened) throws {
        // This phone's own key stays: its earlier backups need it.
        if Keychain.isMissing(.recoveryKey) { Keychain.set(.recoveryKey, opened.key.description) }
        if AppStore.shared.isOpen, AppStore.shared.onboarded {
            guard let current = savedKey else { throw ServiceError.rejected("Lilac couldn't keep a copy of what's here now, so nothing was replaced. Unlock your iPhone and try again.") }
            try BackupFile.seal(AppStore.shared.archive(), key: current).write(to: Self.newSafetyCopy(), options: .atomic)
        }
        try AppStore.shared.restore(opened.archive)
        for old in safetyCopies.dropFirst(10) { try? FileManager.default.removeItem(at: old.url) }
        if problem == .needsKey || problem == .waiting { set(nil) }
    }

    /// What was here before a restore.
    struct SafetyCopy: Identifiable { var url: URL; var date: Date; var id: URL { url } }

    /// One for each restore, so trying a second backup never replaces the copy of the real data.
    private static let safetyFolder = URL.applicationSupportDirectory.appending(path: "Lilac")
    private static func newSafetyCopy() -> URL {
        safetyFolder.appending(path: "before-restore-\(Int(Date.now.timeIntervalSince1970 * 1000)).lilacbackup")
    }

    /// Newest first.
    var safetyCopies: [SafetyCopy] {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.safetyFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("before-restore") && $0.pathExtension == "lilacbackup" }
            .map { SafetyCopy(url: $0, date: (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.date > $1.date }
    }
    func undoRestore(_ copy: SafetyCopy) async throws { try restore(try await open(copy.url)) }

    /// Keeps a typed recovery key, once it has opened one of the backups found.
    func useKey(_ key: RecoveryKey) async throws {
        let all = await findBackups().backups
        let newest = Set(BackupEntry.newestOfEachPhone(all.map(\.entry)))
        var refused = false
        for file in all where newest.contains(file.entry) {
            do {
                _ = try await open(file.url, scope: file.scope, typed: key)
                // iCloud Keychain may have delivered one while the person typed.
                if Keychain.isMissing(.recoveryKey), !Keychain.set(.recoveryKey, key.description) {
                    throw ServiceError.rejected("The recovery key couldn't be saved to the keychain.")
                }
                return run()
            } catch BackupError.wrongKey { refused = true } catch let error as ServiceError { throw error } catch { continue }
        }
        throw refused ? BackupError.wrongKey : ServiceError.rejected("Lilac couldn't read your backups to check the key. Try again when you're online.")
    }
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
