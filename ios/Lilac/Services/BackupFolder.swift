import Foundation
import LilacCore
import Network

/// The slow file work behind backups. Everything here runs away from the main thread, because iCloud can take seconds to answer.
enum BackupFolder {
    private static let containerID = "iCloud.com.nuvenapp.lilac"
    static let onPhone = URL.documentsDirectory.appending(path: "Backups", directoryHint: .isDirectory)

    /// Cheap enough for the main thread. True when the phone is signed in to iCloud Drive.
    static var isICloudOn: Bool { FileManager.default.ubiquityIdentityToken != nil }

    static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            DispatchQueue.global(qos: .utility).async { c.resume(with: Result { try work() }) }
        }
    }

    /// Lilac's own folder in iCloud Drive, which Files shows as "Lilac". Nil when iCloud Drive is off.
    static func iCloud() async -> URL? {
        try? await offMain {
            guard let container = FileManager.default.url(forUbiquityContainerIdentifier: containerID) else { return nil }
            let documents = container.appending(path: "Documents", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
            return documents
        }
    }

    /// Nil when the folder couldn't be read, which isn't the same as empty.
    static func names(in folder: URL) async -> [String]? {
        try? await offMain {
            guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(atPath: folder.path).map(BackupFile.realName)
        }
    }

    static func write(_ data: Data, to file: URL) async throws {
        try await offMain {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            var coordination: NSError?
            var failure: Error?
            NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordination) { url in
                do { try data.write(to: url, options: .atomic) } catch { failure = error }
            }
            if let error = coordination ?? failure { throw error }
        }
    }

    static func delete(_ names: [String], in folder: URL) async {
        try? await offMain {
            for name in names {
                NSFileCoordinator().coordinate(writingItemAt: folder.appending(path: name), options: .forDeleting, error: nil) { try? FileManager.default.removeItem(at: $0) }
            }
        }
    }

    /// Coordinated, so a backup still in iCloud is downloaded first. Cancelling stops the wait.
    static func read(_ file: URL, inside scope: URL?) async throws -> Data {
        let coordinator = NSFileCoordinator()
        // `cancel` is documented as safe from any thread.
        nonisolated(unsafe) let shared = coordinator
        return try await withTaskCancellationHandler {
            try await offMain {
                let outer = scope?.startAccessingSecurityScopedResource() ?? false
                let inner = file.startAccessingSecurityScopedResource()
                defer {
                    if inner { file.stopAccessingSecurityScopedResource() }
                    if outer { scope?.stopAccessingSecurityScopedResource() }
                }
                var coordination: NSError?
                var result: Result<Data, Error>?
                shared.coordinate(readingItemAt: file, error: &coordination) { url in result = Result { try Data(contentsOf: url) } }
                if let coordination { throw coordination }
                guard let data = try result?.get() else { throw BackupError.notABackup }
                return data
            }
        } onCancel: { shared.cancel() }
    }

    enum Upload: Equatable { case unknown, waiting, done, failed(String) }

    static func upload(of name: String) async -> Upload {
        guard let folder = await iCloud() else { return .unknown }
        return (try? await offMain {
            let values = try folder.appending(path: name).resourceValues(forKeys: [.ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey])
            if values.ubiquitousItemIsUploaded == true { return .done }
            guard let error = values.ubiquitousItemUploadingError else { return .waiting }
            switch error.code {
            case NSUbiquitousFileNotUploadedDueToQuotaError: return .failed("Your iCloud storage is full, so the backup can't upload.")
            // No connection. It goes up by itself later.
            case NSUbiquitousFileUbiquityServerNotAvailable: return .waiting
            default: return .failed("iCloud couldn't take the backup. \(error.localizedDescription)")
            }
        }) ?? .unknown
    }

    private static func isOnline() async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        let paths = AsyncStream<Bool> { c in
            monitor.pathUpdateHandler = { c.yield($0.status == .satisfied) }
            monitor.start(queue: .global(qos: .utility))
        }
        for await online in paths { return online }
        return false
    }

    /// Asks iCloud which backups exist, including ones this phone hasn't downloaded. A new phone sees an empty folder
    /// at first, so "none" is only believed when online and after `settle` seconds. Nil means it couldn't be checked.
    @MainActor static func search(settle: Double = 12) async -> [URL]? {
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K LIKE %@", NSMetadataItemFSNameKey, "*" + BackupFile.suffix)
        var gathered = false
        let token = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { _ in
            MainActor.assumeIsolated { gathered = true }
        }
        defer { query.stop(); NotificationCenter.default.removeObserver(token) }
        guard query.start() else { return nil }

        func files() -> [URL] {
            query.disableUpdates()
            defer { query.enableUpdates() }
            return (0..<query.resultCount).compactMap { (query.result(at: $0) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemURLKey) as? URL }
        }
        let began = ContinuousClock.now
        while began.duration(to: .now) < .seconds(settle) {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return nil }
            if gathered, query.resultCount > 0 {
                // The first few names are rarely all of them.
                try? await Task.sleep(for: .seconds(1))
                return files()
            }
        }
        let found = files()
        if !found.isEmpty { return found }
        guard gathered, await isOnline() else { return nil }
        return []
    }
}
