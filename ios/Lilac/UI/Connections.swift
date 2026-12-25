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

/// Apple Health, Tonal and Nuven rows, shared by onboarding and Settings.
struct ConnectionRows: View {
    @Environment(AppStore.self) private var store
    @AppStorage("health.asked") private var healthAsked = false
    @State private var signIn: SignInSheet.Service?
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
