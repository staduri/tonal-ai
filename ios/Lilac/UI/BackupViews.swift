import LilacCore
import SwiftUI
import UniformTypeIdentifiers

/// An alert asked for while a picker, sheet or another alert is still closing never appears.
private func settle() async { try? await Task.sleep(for: .milliseconds(700)) }

extension BackupService {
    /// What Today and Settings say when backups need the person. Nil while one is running, and when all is well.
    var notice: (title: String, detail: String)? {
        guard !isBusy, isOn else { return nil }
        switch problem {
        case .needsKey: return ("Earlier backups found", "Enter your recovery key, or restore one of them.")
        case .folderLost: return ("Lilac can't reach your backup folder", "Choose it again, or use iCloud Drive.")
        case .failed(let why): return ("Backup needs a look", why)
        case .waiting, nil: break
        }
        if isLate {
            guard let last = lastSuccess.map({ DayKey($0).days(until: DayKey(.now)) }) else { return ("No backup yet", "Lilac hasn't been able to make one.") }
            return ("Your backup is late", "The last one was \(last) days ago.")
        }
        if isUploadLate {
            if case .failed(let why) = upload { return ("Your backup isn't in iCloud", why) }
            return ("Your backup isn't in iCloud", "It's waiting on this iPhone to upload.")
        }
        return nil
    }
}

/// Shown once Lilac has made a key and used it, until the person opens it or puts this away.
struct SaveKeyNotice: View {
    @State private var backup = BackupService.shared
    var open: () -> Void

    var body: some View {
        if backup.keyUnsaved, backup.lastSuccess != nil {
            HStack(spacing: 0) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        Image(systemName: "key").foregroundStyle(Color.lavender)
                        VStack(alignment: .leading) {
                            Text("Save your recovery key").font(.subheadline.weight(.semibold))
                            Text("It opens your backups if you lose this iPhone.").font(.footnote).foregroundStyle(Color.muted)
                        }
                        Spacer()
                    }
                    .contentShape(.rect)
                }
                Button { backup.keySeen() } label: { Image(systemName: "xmark").font(.footnote).foregroundStyle(Color.muted).frame(width: 44, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Hide this notice")
            }
            .buttonStyle(.plain)
        }
    }
}

struct BackupsPage: View {
    var body: some View {
        Form {
            BackupProblemSection()
            Section { BackupRows() } header: { Text("Backup") } footer: { BackupFooter() }
            RecoverySection()
            SharingSection()
        }
        .settingsPage("Backups and sharing")
        .task {
            // Follows an upload while the page is open.
            while !Task.isCancelled {
                await BackupService.shared.checkUpload()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }
}

/// How often, where, and how the last one went.
struct BackupRows: View {
    @State private var backup = BackupService.shared

    var body: some View {
        Picker("Back up", selection: Binding(get: { backup.cadence }, set: { backup.setCadence($0) })) {
            ForEach(BackupCadence.allCases) { Text($0.name).tag($0) }
        }
        LabeledContent("Last backup", value: backup.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet")
        if let place = backup.place { LabeledContent("Saved in", value: name(place)) }
        if backup.place == .icloud { LabeledContent("Uploaded to iCloud", value: uploaded) }
        if case .failed(let why) = backup.upload { Text(why).font(.footnote).foregroundStyle(Color.rose) }
        Button { backup.run() } label: {
            HStack {
                Text(backup.isBusy ? "Backing up" : "Back up now")
                if backup.isBusy { Spacer(); ProgressView() }
            }
        }
        .disabled(backup.isBusy)
    }

    private func name(_ place: BackupService.Place) -> String {
        switch place {
        case .icloud: "iCloud Drive"
        case .phone: "This iPhone"
        case .folder: backup.folderName ?? "Your folder"
        }
    }

    private var uploaded: String {
        switch backup.upload {
        case .done: "Yes"
        case .waiting: "Waiting"
        case .failed: "No"
        case .unknown: "Not checked yet"
        }
    }
}

private struct BackupFooter: View {
    @State private var backup = BackupService.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if backup.place == .phone { Text("Saved on this iPhone only. It won't survive losing the phone. Turn on iCloud Drive in iPhone Settings to keep a copy there.").foregroundStyle(Color.rose) }
            Text("Backups are encrypted and leave out anything read from Apple Health, which syncs back by itself. Progress photos aren't in them either: they stay only on this iPhone.")
        }
    }
}

/// What stopped the last backup, with the ways out of it.
private struct BackupProblemSection: View {
    @State private var backup = BackupService.shared
    @State private var picking = false

    var body: some View {
        switch backup.problem {
        case .needsKey: MissingKeySection(text: "Lilac found earlier backups, but not the key that opens them. It may still be on its way from iCloud Keychain.", canType: true)
        case .waiting: MissingKeySection(text: "Lilac first needs to check iCloud for earlier backups. Try again when you're online.", canType: false)
        case .folderLost:
            Section {
                Text("Lilac can't reach the folder you chose\(backup.folderName.map { ", \($0)" } ?? "").")
                Button("Use iCloud Drive instead") { backup.useOwnFolder() }
                Button("Choose the folder again") { picking = true }
                    .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { if case .success(let url) = $0 { backup.choose(folder: url) } }
            }
            .disabled(backup.isBusy)
        case .failed(let why):
            Section {
                Text(why).foregroundStyle(Color.rose)
                if backup.folderName != nil { Button("Use iCloud Drive instead") { backup.useOwnFolder() }.disabled(backup.isBusy) }
            }
        case nil: EmptyView()
        }
    }
}

private struct MissingKeySection: View {
    @State private var backup = BackupService.shared
    @State private var asking = false
    @State private var confirming = false
    @State private var typed = ""
    @State private var checking = false
    @State private var message: String?
    var text: String
    var canType: Bool

    var body: some View {
        Section {
            Text(text)
            Button("Check again") { backup.run() }
            if canType {
                Button { asking = true } label: { HStack { Text(checking ? "Checking the key" : "Enter the recovery key"); if checking { Spacer(); ProgressView() } } }
            }
            Button("Start with a new key") { confirming = true }
        } footer: { if canType { Text("You can also restore one of them below.") } }
        .disabled(backup.isBusy || checking)
        .alert("Enter the recovery key", isPresented: $asking) {
            TextField("XXXX-XXXX-…", text: $typed)
            Button("Use this key") { check() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The one you saved when Lilac first made a backup.") }
        .alert("Make a new key?", isPresented: $confirming) {
            Button("Make a new key") { backup.run(newKey: true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Earlier backups still need their own key. If that key hasn't reached this iPhone yet, the new one replaces it, so only do this if you have it written down or don't need those backups.") }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} }
    }

    private func check() {
        checking = true
        Task {
            defer { checking = false }
            await settle()
            guard let key = RecoveryKey(typed) else { return message = "That isn't a complete recovery key." }
            do { try await backup.useKey(key) } catch BackupError.wrongKey { message = "That key doesn't open any of these backups." } catch { message = error.localizedDescription }
        }
    }
}

private struct RecoverySection: View {
    @State private var showKey = false
    @State private var undoing = false
    @State private var message: String?
    @State private var backup = BackupService.shared

    var body: some View {
        // Read again after a backup, which may have made the key.
        let _ = backup.lastSuccess
        let copies = backup.safetyCopies
        Section("Restore") {
            RestoreButton()
            if !copies.isEmpty {
                Menu("Undo a restore") {
                    ForEach(copies) { c in Button("Data from before \(c.date.formatted(date: .abbreviated, time: .shortened))") { undo(c) } }
                }
                .disabled(undoing)
            }
            if backup.savedKey != nil { Button("Show recovery key") { showKey = true } }
        }
        .sheet(isPresented: $showKey) { RecoveryKeySheet() }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} }
    }

    private func undo(_ copy: BackupService.SafetyCopy) {
        undoing = true
        Task {
            defer { undoing = false }
            do {
                try await backup.undoRestore(copy)
                message = "Your earlier data is back. What was here just now is under Undo a restore too."
            } catch { message = error.localizedDescription }
        }
    }
}

private struct SharingSection: View {
    @Environment(AppStore.self) private var store
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        Section {
            if let data = try? PlanFile(usualWeek: store.usualWeek, foods: store.foods).data() {
                ShareLink("Send my usual week", item: SharedPlan(data: data), preview: SharePreview("Lilac plan"))
            }
            Button("Open a plan or history file") { importing = true }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { open($0) }
        } header: { Text("Share") } footer: { Text("A plan file holds meals, foods and workouts only. AirDrop it to the other iPhone.") }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} }
    }

    private func open(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let said: String
        do { said = store.importPlan(try PlanFile.read(try Data(contentsOf: url))) } catch { said = "Lilac couldn't read that file." }
        Task { await settle(); message = said }
    }
}

struct SharedPlan: Transferable {
    var data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { $0.data }.suggestedFileName("Lilac plan.json")
    }
}

struct RecoveryKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    private let key = BackupService.shared.savedKey?.description

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Backups are locked with this key. It's also in your iCloud Keychain, so a new iPhone normally finds it by itself. Keep a copy somewhere else in case it doesn't: without the key, nobody can open the backups.")
                    if let key {
                        Text(key).font(.system(.title3, design: .monospaced, weight: .semibold)).textSelection(.enabled)
                            .frame(maxWidth: .infinity).padding().background(Color.card, in: .rect(cornerRadius: 14))
                        ShareLink("Save a copy", item: "Lilac recovery key: \(key)").buttonStyle(SoftButton())
                    } else { Text("The keychain isn't available right now. Unlock your iPhone and try again.").foregroundStyle(Color.rose) }
                }
                .padding(Space.edge)
            }
            .background(Color.canvas)
            .safeAreaInset(edge: .bottom) {
                Button(key == nil ? "Close" : "I've saved it") {
                    if key != nil { BackupService.shared.keySeen() }
                    dismiss()
                }
                .buttonStyle(FilledButton()).padding(Space.edge).background(Color.canvas)
            }
            .navigationTitle("Recovery key").navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }
}

struct RestoreButton: View {
    var title = "Restore from a backup"
    @State private var showing = false
    @State private var restored = false
    var body: some View {
        Button(title) { showing = true }
            .sheet(isPresented: $showing) { RestoreSheet { restored = true } }
            .alert("Restored", isPresented: $restored) { Button("OK") {} } message: { Text("Your data is back. Undo is in Backups and sharing.") }
    }
}

/// Lists the backups Lilac can find, or takes a file. Asks for the key only when this phone doesn't already have it.
struct RestoreSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Called when the screen behind this one is still there to say so. In setup it's replaced by the app itself.
    var restored: () -> Void
    @State private var found: [BackupService.Found] = []
    @State private var sure = true
    @State private var looking = true
    @State private var picking = false
    /// The backup being read, kept to try again with a typed key.
    @State private var chosen: (url: URL, scope: URL?)?
    @State private var work: Task<Void, Never>?
    @State private var opened: BackupService.Opened?
    @State private var typed = ""
    @State private var askKey = false
    @State private var confirm = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(found) { f in
                        Button { read(f.url, scope: f.scope) } label: { FoundRow(found: f) }
                    }
                    if looking {
                        HStack(spacing: 12) { ProgressView(); Text("Looking for backups").foregroundStyle(Color.muted) }
                    } else if !sure {
                        Text("Lilac couldn't check iCloud. Try again when you're online.").foregroundStyle(Color.muted)
                    } else if found.isEmpty {
                        Text("No backups found.").foregroundStyle(Color.muted)
                    }
                    if !looking { Button("Look again") { Task { await look() } } }
                }
                Section { Button("Choose a file") { picking = true } } footer: { Text("For a backup kept in another folder.") }
            }
            .disabled(work != nil)
            .overlay { if work != nil { ProgressView("Getting the backup").padding(20).background(Color.card, in: .rect(cornerRadius: 14)) } }
            .settingsPage("Restore a backup")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await look() }
        // Closed while a backup was still downloading: nothing gets replaced after that.
        .onDisappear { work?.cancel() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType("com.nuvenapp.lilac.backup") ?? .data, .data]) {
            if case .success(let url) = $0 { read(url, scope: nil) }
        }
        .alert("Replace everything in Lilac?", isPresented: $confirm) {
            Button("Replace", role: .destructive, action: restore)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let a = opened?.archive { Text("What's here now is replaced by the backup from \(a.createdAt.formatted(date: .abbreviated, time: .shortened)), which has \(a.days.count) days. You can undo this in Settings.") }
        }
        .alert("Enter the recovery key", isPresented: $askKey) {
            TextField("XXXX-XXXX-…", text: $typed)
            Button("Open") {
                guard let chosen else { return }
                if let key = RecoveryKey(typed) { read(chosen.url, scope: chosen.scope, key: key) } else { Task { await settle(); message = "That isn't a complete recovery key." } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This backup was made with a key that isn't on this iPhone.") }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} }
    }

    private func look() async {
        looking = true
        let result = await BackupService.shared.findBackups()
        guard !Task.isCancelled else { return }
        (found, sure, looking) = (result.backups, result.sure, false)
    }

    private func read(_ url: URL, scope: URL?, key: RecoveryKey? = nil) {
        chosen = (url, scope)
        work = Task {
            defer { work = nil }
            await settle()
            do {
                let result = try await BackupService.shared.open(url, scope: scope, typed: key)
                guard !Task.isCancelled else { return }
                opened = result
                // An empty phone has nothing to lose, so it isn't asked.
                if AppStore.shared.onboarded { confirm = true } else { restore() }
            } catch BackupError.wrongKey where key == nil {
                if !Task.isCancelled { askKey = true }
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }

    private func restore() {
        guard let opened else { return }
        let inSettings = AppStore.shared.onboarded
        do {
            try BackupService.shared.restore(opened)
            dismiss()
            Task {
                await settle()
                if inSettings { return restored() }
                AppStore.shared.notice = "Restored. Connect Tonal and Nuven again in Settings if this is a new iPhone."
                if await Notifier.shared.canAsk() { _ = await Notifier.shared.askPermission(); await AppStore.shared.publish() }
            }
        } catch { Task { await settle(); message = error.localizedDescription } }
    }
}

private struct FoundRow: View {
    var found: BackupService.Found

    private var detail: String {
        let phone = found.entry.phone == BackupService.shared.phone ? "This iPhone" : "Another iPhone, or Lilac before it was reinstalled"
        return switch found.place {
        case .icloud: phone
        case .phone: phone + ". Saved on this iPhone only"
        case .folder: phone + ". In \(BackupService.shared.folderName ?? "your folder")"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(found.entry.day.date(minute: 720).formatted(date: .long, time: .omitted)).foregroundStyle(Color.ink)
            Text(detail).font(.footnote).foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .combine)
    }
}
