import AuthenticationServices
import LilacCore
import SwiftUI
import UniformTypeIdentifiers

struct SignInSheet: View {
    enum Service: String, Identifiable { case tonal = "Tonal", nuven = "Nuven"; var id: String { rawValue } }
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webSession
    var service: Service
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var problem: String?
    /// Signed in to Google, not yet sent to Nuven.
    @State private var google: GoogleOAuth.Account?
    @State private var googleTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            CardForm {
                if let google {
                    GoogleConfirmSection(email: google.email, busy: busy, problem: problem, connect: { connect(google) }, another: chooseGoogle)
                } else {
                    if service == .nuven, GoogleSignIn.isAvailable { googleSection }
                    passwordSection
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .safeAreaInset(edge: .bottom) {
                if google == nil { connectButton.padding(Space.edge).background(Color.canvas) }
            }
            .navigationTitle("Connect \(service.rawValue)").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { googleTask?.cancel(); dismiss() } } }
        }
        .interactiveDismissDisabled(busy)
    }

    /// The sheet's one filled button, at the bottom like the weight sheet's Save. With Google offered, Google is the filled one.
    @ViewBuilder private var connectButton: some View {
        let button = Button { connect() } label: {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(googleOffered ? Color.lavender : Color.onLavender) }
                Text(busy ? "Connecting" : "Connect")
            }
            .frame(maxWidth: .infinity)
        }
        .disabled(email.isEmpty || password.isEmpty || busy)
        if googleOffered { button.buttonStyle(SoftButton()) } else { button.buttonStyle(FilledButton()) }
    }

    private var googleOffered: Bool { service == .nuven && GoogleSignIn.isAvailable }

    private var googleSection: some View {
        Section {
            Button("Continue with Google", action: chooseGoogle).buttonStyle(FilledButton()).disabled(busy)
                .listRowInsets(.init()).listRowBackground(Color.clear)
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if let problem { Text(problem).foregroundStyle(Color.rose) }
                Text("Use the Google account you already use with Nuven. A different one creates a new Nuven account.")
            }
        }
    }

    private var passwordSection: some View {
        Section {
            TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password).textContentType(.password)
        } header: {
            if service == .nuven, GoogleSignIn.isAvailable { Text("Or with a password") }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if let problem, service == .tonal || !GoogleSignIn.isAvailable { Text(problem).foregroundStyle(Color.rose) }
                Text(note)
            }
        }
    }

    private var note: String {
        guard service == .nuven else {
            return "Your password goes straight to Tonal and isn't saved. Tonal has no official way for other apps to connect, so this can break if Tonal changes something."
        }
        return "This works for Nuven accounts with a password. If you use \(GoogleSignIn.isAvailable ? "Apple" : "Apple or Google") to sign in to Nuven, it can't connect yet. Your password goes straight to Nuven and isn't saved, and you'll sign in again every 30 days."
    }

    private func chooseGoogle() {
        run {
            guard let account = try await GoogleSignIn.account(using: webSession) else { return }
            try Task.checkCancellation()
            google = account
        }
    }

    private func connect(_ account: GoogleOAuth.Account) {
        run {
            guard try await NuvenService.shared.connect(google: account) else {
                google = nil
                problem = "Nuven had no account for \(account.email), so it made a new, empty one. Lilac didn't connect to it. Choose the Google account you already use with Nuven."
                return
            }
            store.connectionsChanged()
            dismiss()
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        (busy, problem) = (true, nil)
        googleTask = Task {
            defer { busy = false }
            do { try await work() } catch is CancellationError {} catch { problem = error.localizedDescription }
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

private struct BusyLabel: View {
    var text: String
    var busy: Bool
    var body: some View {
        HStack { Text(text); if busy { Spacer(); ProgressView() } }
    }
}

/// Nuven makes an account for any address it doesn't know, so the person checks it first.
private struct GoogleConfirmSection: View {
    var email: String
    var busy: Bool
    var problem: String?
    var connect: () -> Void
    var another: () -> Void

    var body: some View {
        Section {
            Text(email).font(.strong).textSelection(.enabled)
            Button(action: connect) { BusyLabel(text: busy ? "Connecting" : "Connect this account", busy: busy) }.disabled(busy)
            Button("Choose a different account", action: another).disabled(busy)
        } header: { Text("Is this the account you use with Nuven?") } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if let problem { Text(problem).foregroundStyle(Color.rose) }
                Text("If Nuven doesn't know this address, it creates a new account and sends it a welcome email. You'll sign in again every 30 days.")
            }
        }
    }
}

/// Apple Health, Tonal and Nuven rows, shared by onboarding and Settings.
struct ConnectionRows: View {
    /// Setup has its own Apple Health step.
    var showsHealth = true
    @Environment(AppStore.self) private var store
    @AppStorage("health.asked") private var healthAsked = false
    @State private var signIn: SignInSheet.Service?
    @State private var problem: String?

    var body: some View {
        let _ = store.connectionsVersion
        if showsHealth {
            row("Apple Health", "Weight from your Hume scale, sleep, steps and Watch workouts", "heart.fill", healthAsked ? "Set up" : nil) {
                Task {
                    do {
                        try await HealthService.shared.setUp()
                        await store.refresh()
                    } catch { problem = error.localizedDescription }
                }
            }
        }
        row("Tonal", "Build workouts and see finished sessions", "dumbbell.fill", TonalService.shared.isConnected ? "Connected" : nil, disconnect: {
            Task { await TonalService.shared.disconnect(); store.connectionsChanged() }
        }) { signIn = .tonal }
        row("Nuven", "Bring in the meals you've planned", "fork.knife", NuvenService.shared.isConnected ? "Connected" : nil, disconnect: {
            NuvenService.shared.disconnect(); store.connectionsChanged()
        }) { signIn = .nuven }
        .sheet(item: $signIn) { SignInSheet(service: $0) }
        if let problem { Text(problem).font(.small).foregroundStyle(Color.rose) }
    }

    private func row(_ name: String, _ detail: String, _ symbol: String, _ state: String?, disconnect: (() -> Void)? = nil, connect: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Color.muted).frame(width: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                Text(detail).font(.small).foregroundStyle(Color.muted)
            }
            Spacer()
            if let state {
                if let disconnect {
                    Menu(state) { Button("Disconnect \(name)", role: .destructive, action: disconnect) }.font(.body)
                } else {
                    Button(state, action: connect).font(.body)
                }
            } else {
                Button("Connect", action: connect).font(.strong).accessibilityLabel("Connect \(name)")
            }
        }
        .buttonStyle(.borderless)
        .frame(minHeight: 56)
    }
}
