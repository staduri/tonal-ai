import LilacCore
import SwiftUI
import UniformTypeIdentifiers

struct BackupRows: View {
    @State private var backup = BackupService.shared
    @State private var picking = false
    @State private var showKey = false
    @State private var existing: URL?
    @State private var typed = ""
    @State private var badKey = false

    /// A sheet asked for while the folder picker is still closing never appears.
    private func revealKey() {
        guard backup.isOn else { return }
        Task { try? await Task.sleep(for: .milliseconds(700)); showKey = true }
    }

    var body: some View {
        if let folder = backup.folderName {
            LabeledContent("Folder", value: folder)
            LabeledContent("Last backup", value: backup.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet")
            Button("Back up now") { backup.run() }
            Button("Show recovery key") { showKey = true }
        }
        Button(backup.isOn ? "Change folder" : "Choose a backup folder") { picking = true }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result {
                    if backup.turnOn(folder: url) { revealKey() } else { Task { try? await Task.sleep(for: .milliseconds(700)); existing = url } }
                }
            }
            .sheet(isPresented: $showKey) { RecoveryKeySheet() }
            .alert("This folder already has Lilac backups", isPresented: Binding(get: { existing != nil }, set: { if !$0 { existing = nil } }), presenting: existing) { url in
                TextField("Recovery key", text: $typed)
                Button("Use this key") {
                    if let k = RecoveryKey(typed) { backup.turnOn(folder: url, key: .use(k)); revealKey() } else { badKey = true }
                }
                Button("They're from another phone") { backup.turnOn(folder: url, key: .makeNew); revealKey() }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("If they're yours, enter the recovery key from before so all of them open with one key.") }
            .alert("That isn't a complete recovery key", isPresented: $badKey) { Button("OK") {} }
        if let e = backup.lastError { Text(e).font(.footnote).foregroundStyle(Color.rose) }
    }
}

struct RecoveryKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    private let key = BackupService.shared.recoveryKey()?.description

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("Backups are locked with this key. It's also in your iCloud Keychain, so a new iPhone normally finds it by itself. Keep a copy somewhere else in case it doesn't: without the key, nobody can open the backups.")
                if let key {
                    Text(key).font(.system(.title3, design: .monospaced, weight: .semibold)).textSelection(.enabled)
                        .frame(maxWidth: .infinity).padding().background(Color.card, in: .rect(cornerRadius: 14))
                    ShareLink("Save a copy", item: "Lilac recovery key: \(key)").buttonStyle(SoftButton())
                } else { Text("The keychain isn't available right now. Unlock your iPhone and try again.").foregroundStyle(Color.rose) }
                Spacer()
                Button("I've saved it") { dismiss() }.buttonStyle(FilledButton())
            }
            .padding(Space.edge).background(Color.canvas)
            .navigationTitle("Recovery key").navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }
}

/// Pick a backup file; asks for the key only when this phone doesn't already have it.
struct RestoreButton: View {
    var title = "Restore from a backup"
    var done: () -> Void = {}
    var offersUndo = false
    @State private var picking = false
    @State private var file: URL?
    @State private var typed = ""
    @State private var askKey = false
    @State private var confirm = false
    @State private var message: String?

    var body: some View {
        Button(title) { picking = true }
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType("com.nuvenapp.lilac.backup") ?? .data, .data]) { r in
                if case .success(let url) = r {
                    file = url
                    // An alert asked for while the picker is still closing never appears.
                    Task {
                        try? await Task.sleep(for: .milliseconds(700))
                        if AppStore.shared.onboarded { confirm = true } else { restore(nil) }
                    }
                }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} }
            .alert("Replace everything in Lilac?", isPresented: $confirm) {
                Button("Replace", role: .destructive) { restore(nil) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("What's here now is replaced by the backup.") }
            .alert("Enter the recovery key", isPresented: $askKey) {
                TextField("XXXX-XXXX-…", text: $typed)
                Button("Open") { restore(typed) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This backup was made with a key that isn't on this iPhone.") }
        if offersUndo, BackupService.shared.canUndoRestore {
            Button("Undo the last restore") {
                do { try BackupService.shared.undoRestore(); done(); message = "Your earlier data is back. Undo again to return to the backup." } catch { message = error.localizedDescription }
            }
        }
    }

    private func restore(_ key: String?) {
        guard let file else { return }
        do {
            try BackupService.shared.restore(from: file, typedKey: key)
            Task { if await Notifier.shared.canAsk() { _ = await Notifier.shared.askPermission(); await AppStore.shared.publish() } }
            AppStore.shared.notice = "Restored. Connect Tonal and Nuven again in Settings if this is a new iPhone."
            done()
        } catch BackupError.wrongKey where key == nil { askKey = true } catch { message = error.localizedDescription }
    }
}
