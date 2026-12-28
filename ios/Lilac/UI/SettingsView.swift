import LilacCore
import SwiftUI

struct SettingsView: View {
    enum Page: Hashable { case targets, connections, notifications, times, backups, ai, about }

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Page]
    private let showsSources: Bool

    /// `showsSources` scrolls Notifications to "When nothing arrives".
    init(opensAt page: Page? = nil, showsSources: Bool = false) {
        _path = State(initialValue: page.map { [$0] } ?? [])
        self.showsSources = showsSources
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsList()
                .navigationDestination(for: Page.self) { page in
                    Group {
                        switch page {
                        case .targets: TargetsView()
                        case .connections: ConnectionsPage()
                        case .notifications: NotificationsPage(showsSources: showsSources)
                        case .times: UsualTimesPage()
                        case .backups: BackupsPage()
                        case .ai: AIPage()
                        case .about: AboutPage()
                        }
                    }
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { await store.checkNotifications() }
        // "Last received" should be current. Its own task, so closing Settings doesn't cut a sync short.
        .onChange(of: store.connectionsVersion, initial: true) { Task { await store.refresh() } }
    }
}

private struct SettingsList: View {
    @Environment(AppStore.self) private var store
    @AppStorage(DeepSeekService.offKey) private var aiOff = false
    @State private var backup = BackupService.shared

    var body: some View {
        CardForm {
            Section {
                row(.targets, "You and targets", "person.fill")
                row(.connections, "Connections", "link", store.sources.tonalSignedOutOn != nil ? "Sign in to Tonal" : nil)
            }
            Section {
                row(.notifications, "Notifications", "bell.fill", store.sources.notifications.map { $0 == .allowed ? nil : "Off" } ?? nil)
                row(.times, "Usual times", "clock.fill")
            }
            Section {
                row(.backups, "Backups and sharing", "externaldrive.fill", backup.notice != nil ? "Needs a look" : backup.isOn ? nil : "Off")
                row(.ai, "Food and AI", "sparkles", aiOff ? "AI off" : nil)
                row(.about, "About", "info.circle.fill")
            }
        }
        .settingsPage("Settings")
    }

    private func row(_ page: SettingsView.Page, _ title: String, _ symbol: String, _ state: String? = nil) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(Color.muted).frame(width: 28).accessibilityHidden(true)
                Text(title)
                Spacer(minLength: 8)
                if let state { Text(state).font(.small).foregroundStyle(Color.muted).multilineTextAlignment(.trailing) }
            }
            .frame(minHeight: Space.touch)
        }
    }
}

extension View {
    func settingsPage(_ title: String) -> some View {
        scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct ConnectionsPage: View {
    @Environment(AppStore.self) private var store
    @State private var signIn: SignInSheet.Service?

    var body: some View {
        let _ = store.connectionsVersion
        CardForm {
            Section {
                TonalSignedOutRows { signIn = .tonal }
                ConnectionRows()
            }
        }
        .settingsPage("Connections")
        .sheet(item: $signIn) { SignInSheet(service: $0) }
    }
}

private struct UsualTimesPage: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        CardForm {
            Section("Meals") {
                MinutePicker(title: "Breakfast", minute: store.scheduled(\.breakfast))
                MinutePicker(title: "Lunch", minute: store.scheduled(\.lunch))
                MinutePicker(title: "Snack", minute: store.scheduled(\.snack))
                MinutePicker(title: "Dinner", minute: store.scheduled(\.dinner))
            }
            Section("Activities") {
                MinutePicker(title: "Strength", minute: store.scheduled(\.strength))
                MinutePicker(title: "Cardio", minute: store.scheduled(\.cardio))
                MinutePicker(title: "Dog walk", minute: store.scheduled(\.walk))
            }
            Section { MinutePicker(title: "Log your day", minute: store.scheduled(\.closeOut)) } footer: {
                Text("Today and your reminders follow these times. An activity can have its own time in Week.")
            }
        }
        .settingsPage("Usual times")
    }
}

private struct AIPage: View {
    @Environment(AppStore.self) private var store
    @AppStorage(DeepSeekService.offKey) private var off = false

    var body: some View {
        CardForm {
            Section {
                Toggle("Use AI", isOn: Binding(get: { !off }, set: { off = !$0; store.connectionsChanged() }))
                if !off, !DeepSeekService.shared.isConnected {
                    Text("This copy of Lilac was built without its DeepSeek key, so AI doesn't work in it.").font(.small).foregroundStyle(Color.muted)
                }
            } footer: {
                Text("With AI off, Lilac uses its own rules. It can't read photos of packs and labels or estimate foods from words, so you type those numbers yourself.")
            }
            Section("What DeepSeek receives") {
                Text("When you use a feature that needs it, DeepSeek gets the foods you type, photos you take of packs and labels, ingredient lists, your daily calorie and macro targets, foods you avoid, what you ask for in a workout, its focus, length and movements, how ready your muscles are, and food and activity totals. Never your name, weight or measurements.")
            }
        }
        .settingsPage("Food and AI")
    }
}

private struct AboutPage: View {
    private var version: String {
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        return "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))"
    }

    var body: some View {
        CardForm {
            Section {
                LabeledContent("Version", value: version)
                if let e = BuildInfo.expires { LabeledContent("This build works until", value: e.formatted(date: .abbreviated, time: .omitted)) }
            } footer: { Text("Lilac has no server of its own. Your log is kept on this iPhone and in your encrypted backups.") }
        }
        .settingsPage("About")
    }
}
