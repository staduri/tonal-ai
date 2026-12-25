import AuthenticationServices
import LilacCore
import SwiftUI
import UniformTypeIdentifiers

struct SignInSheet: View {
    enum Service: String, Identifiable { case tonal = "Tonal", nuven = "Nuven"; var id: String { rawValue } }
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var service: Service
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password).textContentType(.password)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let problem { Text(problem).foregroundStyle(Color.rose) }
                        Text(service == .tonal
                             ? "Your password goes straight to Tonal and isn't saved. Tonal has no official way for other apps to connect, so this can break if Tonal changes something."
                             : "This works for Nuven accounts with a password. If you use Apple or Google to sign in to Nuven, it can't connect yet. Your password goes straight to Nuven and isn't saved, and you'll sign in again every 30 days.")
                    }
                }
                Button { connect() } label: { HStack { Text(busy ? "Connecting" : "Connect"); if busy { Spacer(); ProgressView() } } }
                    .disabled(email.isEmpty || password.isEmpty || busy)
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle("Connect \(service.rawValue)").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func connect() {
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                let mail = email.trimmingCharacters(in: .whitespaces)
                switch service {
                case .tonal: try await TonalService.shared.connect(email: mail, password: password)
                case .nuven: try await NuvenService.shared.connect(email: mail, password: password)
                }
                password = ""
                store.connectionsChanged()
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}

struct DeepSeekSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("API key", text: $key).autocorrectionDisabled().textInputAutocapitalization(.never)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let problem { Text(problem).foregroundStyle(Color.rose) }
                        Text("Saved in this iPhone's keychain. When you use a feature that needs it, DeepSeek gets the foods you type, photos you take of packs and labels, ingredient lists, the focus, length and movements for a workout, how ready your muscles are and whether to keep it light, your week's food and activity totals, and from your usuals the food names, typical amounts and how often each food and activity came up. Never your name, weight or measurements. Set a spending limit or a small balance on the key at DeepSeek.")
                    }
                }
                Button { save() } label: { HStack { Text(busy ? "Checking" : "Save key"); if busy { Spacer(); ProgressView() } } }.disabled(key.isEmpty || busy)
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle("DeepSeek").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func save() {
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                try await DeepSeekService.shared.save(key: key)
                store.connectionsChanged()
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}

/// Apple Health, Tonal and Nuven rows, shared by onboarding and Settings.
struct ConnectionRows: View {
    @Environment(AppStore.self) private var store
    @AppStorage("health.asked") private var healthAsked = false
    @State private var signIn: SignInSheet.Service?
    @State private var deepSeek = false
    @State private var problem: String?

    var body: some View {
        let _ = store.connectionsVersion
        row("Apple Health", "Weight from your Hume scale, sleep, steps and Watch workouts", "heart.fill", healthAsked ? "Set up" : nil) {
            Task {
                do {
                    try await HealthService.shared.connect()
                    healthAsked = true
                    AppDelegate.watchHealth()
                    await store.refresh()
                } catch { problem = error.localizedDescription }
            }
        }
        row("Tonal", "Build workouts and see finished sessions", "dumbbell.fill", TonalService.shared.isConnected ? "Connected" : nil, disconnect: {
            Task { await TonalService.shared.disconnect(); store.connectionsChanged() }
        }) { signIn = .tonal }
        row("Nuven", "Bring in the meals you've planned", "fork.knife", NuvenService.shared.isConnected ? "Connected" : nil, disconnect: {
            NuvenService.shared.disconnect(); store.connectionsChanged()
        }) { signIn = .nuven }
        .sheet(item: $signIn) { SignInSheet(service: $0) }
        row("DeepSeek", "Reads label photos and estimates calories. Needs your own API key", "sparkles", DeepSeekService.shared.isConnected ? "Connected" : nil, disconnect: {
            DeepSeekService.shared.disconnect(); store.connectionsChanged()
        }) { deepSeek = true }
        .sheet(isPresented: $deepSeek) { DeepSeekSheet() }
        if let problem { Text(problem).font(.footnote).foregroundStyle(Color.rose) }
    }

    private func row(_ name: String, _ detail: String, _ symbol: String, _ state: String?, disconnect: (() -> Void)? = nil, connect: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Color.lavender).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(detail).font(.footnote).foregroundStyle(Color.muted)
            }
            Spacer()
            if let state {
                if let disconnect {
                    Menu(state) { Button("Disconnect \(name)", role: .destructive, action: disconnect) }.font(.subheadline)
                } else {
                    Button(state, action: connect).font(.subheadline)
                }
            } else {
                Button("Connect", action: connect).font(.subheadline.weight(.semibold)).accessibilityLabel("Connect \(name)")
            }
        }
        .buttonStyle(.borderless)
        .frame(minHeight: 52)
    }
}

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
            AppStore.shared.notice = "Restored. Connect Tonal, Nuven and DeepSeek again in Settings if this is a new iPhone."
            done()
        } catch BackupError.wrongKey where key == nil { askKey = true } catch { message = error.localizedDescription }
    }
}
