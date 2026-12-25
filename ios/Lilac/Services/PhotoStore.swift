import CryptoKit
import LilacCore
import LocalAuthentication
import Observation
import SwiftUI
import UIKit

/// Progress photos: encrypted files in Lilac's own container, with their key in this iPhone's keychain.
/// They go nowhere else. Backups, plan files, the widget, notifications and every network call never see this type.
@MainActor @Observable
final class PhotoStore {
    static let shared = PhotoStore()
    private let folder = PhotoFolder(url: URL.applicationSupportDirectory.appending(path: "Lilac/Photos"))
    /// Newest first, including photos whose measurement a restore has replaced.
    private(set) var photos: [PhotoFile] = []

    private init() { reload() }

    private func reload() { photos = folder.files().filter { $0.state != .partial } }

    /// The newest photo of each angle on one measurement.
    func current(_ measurement: UUID) -> [PhotoAngle: PhotoFile] {
        Dictionary(photos.filter { $0.measurement == measurement }.map { ($0.angle, $0) }, uniquingKeysWith: { $0.added > $1.added ? $0 : $1 })
    }

    // MARK: Saving

    /// Photos first, then the measurement, so a crash in between can only leave files that the next open tidies up.
    /// Returns what went wrong, with nothing saved.
    func save(_ m: BodyMeasurement, photos new: [PhotoAngle: Data], in store: AppStore) -> String? {
        var added: [PhotoFile] = []
        if !new.isEmpty {
            do {
                guard let key = key(making: true) else { throw CocoaError(.fileWriteNoPermission) }
                for (angle, jpeg) in new { added.append(try folder.add(jpeg, measurement: m.id, angle: angle, day: m.day, key: key)) }
            } catch {
                folder.remove(added)
                return "Lilac couldn't save the photos to this iPhone. Check that it has free space, then try again."
            }
        }
        store.setMeasurement(m)
        guard store.measurements.contains(m) else {
            folder.remove(added)
            let problem = store.problem
            store.problem = nil
            return problem ?? "Lilac couldn't save this. Try again."
        }
        settle(known: store.measurements)
        return nil
    }

    func delete(_ photo: PhotoFile) -> Bool {
        defer { reload() }
        return folder.remove([photo])
    }

    func hold(_ measurement: UUID) { folder.hold(measurement: measurement) }

    /// `known` is nil when the database can't be read. Then nothing is removed.
    func settle(known: [BodyMeasurement]?) {
        folder.settle(known: known.map { Dictionary($0.map { ($0.id, $0.day) }, uniquingKeysWith: { a, _ in a }) })
        reload()
    }

    // MARK: Reading

    /// A new key is made only when iOS says there is none, never when it couldn't look.
    private func key(making: Bool) -> SymmetricKey? {
        if let saved = Keychain.get(.photoKey) { return Data(base64Encoded: saved).map { SymmetricKey(data: $0) } }
        guard making, Keychain.isMissing(.photoKey) else { return nil }
        let new = SymmetricKey(size: .bits256)
        return Keychain.set(.photoKey, new.withUnsafeBytes { Data($0).base64EncodedString() }) ? new : nil
    }

    func image(_ photo: PhotoFile) async -> UIImage? {
        guard let key = key(making: false) else { return nil }
        let folder = folder
        return await Task.detached { (try? folder.open(photo, key: key)).flatMap(UIImage.init(data:))?.preparingForDisplay() }.value
    }
}

/// Face ID, or the passcode when that isn't available.
enum PhotoLock {
    enum Answer { case open, openWithoutPasscode, closed }

    static func ask() async -> Answer {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Nothing to check against. Refusing would lock the owner out of their own photos.
            return error?.code == LAError.passcodeNotSet.rawValue ? .openWithoutPasscode : .closed
        }
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open your progress photos")) ?? false
        return ok ? .open : .closed
    }
}

/// Covers every window, sheets and camera included, the moment Lilac stops being the active app,
/// so photos don't show in the app switcher or in the picture iOS keeps of the screen.
@MainActor
final class PrivacyShield {
    static let shared = PrivacyShield()
    private var holders: Set<UUID> = []
    private var cover: UIWindow?

    private init() {
        // No queue: the cover must be up before iOS takes its picture.
        NotificationCenter.default.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated { PrivacyShield.shared.show(on: note.object as? UIWindowScene) }
        }
        NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { PrivacyShield.shared.hide() }
        }
    }

    func add(_ id: UUID) { holders.insert(id) }
    func remove(_ id: UUID) { holders.remove(id) }

    private func show(on scene: UIWindowScene?) {
        guard !holders.isEmpty, cover == nil, let scene else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: ZStack {
            Color.canvas.ignoresSafeArea()
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(Color.lavender).accessibilityLabel("Hidden while Lilac isn't in use")
        })
        window.isHidden = false
        cover = window
    }

    private func hide() {
        cover?.isHidden = true
        cover = nil
    }
}

private struct ShieldedModifier: ViewModifier {
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content.onAppear { PrivacyShield.shared.add(id) }.onDisappear { PrivacyShield.shared.remove(id) }
    }
}

extension View {
    /// Hides the whole app in the app switcher for as long as this view is on screen.
    func shieldsScreen() -> some View { modifier(ShieldedModifier()) }
}
