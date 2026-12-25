import AuthenticationServices
import LilacCore
import SwiftUI

struct OnboardingView: View {
    @Environment(AppStore.self) private var store
    @State private var step = 0
    @State private var profile = Profile(heightCm: 0, kcalTarget: 0)
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            if step > 0 {
                HStack {
                    Button { withAnimation { step -= 1 } } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Back")
                    ProgressView(value: Double(step), total: 4).accessibilityLabel("Step \(step) of 4")
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal, 8)
            }
            switch step {
            case 0: welcome
            case 1: about
            case 2: connections
            case 3: backup
            default: reminders
            }
        }
        .background(Color.canvas)
    }

    private func page<C: View>(_ title: String, _ detail: String, next: String = "Continue", enabled: Bool = true, action: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        Form {
            Section { content() } header: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.title.weight(.bold)).fontDesign(.rounded).foregroundStyle(Color.ink)
                    Text(detail).font(.body).foregroundStyle(Color.muted)
                }
                .textCase(nil).padding(.bottom, 12).listRowInsets(.init())
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(next, action: action).buttonStyle(FilledButton()).disabled(!enabled).padding(Space.edge).background(Color.canvas)
        }
    }

    private func go() { withAnimation { step += 1 } }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Image("Mark").resizable().scaledToFit().frame(width: 96).clipShape(.rect(cornerRadius: 22)).accessibilityHidden(true)
            Text("Lilac").font(.system(size: 52, weight: .bold, design: .rounded))
            Text("Your week of training and meals, and the one thing to do next.").font(.title3).foregroundStyle(Color.muted)
            Spacer()
            SignInWithAppleButton(.continue) { $0.requestedScopes = [.fullName] } onCompletion: { result in
                switch result {
                case .success(let auth):
                    if let c = auth.credential as? ASAuthorizationAppleIDCredential {
                        Keychain.set(.appleUser, c.user)
                        if let name = c.fullName?.givenName { profile.name = name }
                    }
                    go()
                case .failure(let e as ASAuthorizationError) where e.code == .canceled: break
                case .failure: problem = "Apple sign-in isn't available right now. You can carry on without it."
                }
            }
            .signInWithAppleButtonStyle(.black).frame(height: 50).clipShape(.rect(cornerRadius: 14))
            Button("Continue without it", action: go).buttonStyle(SoftButton()).frame(maxWidth: .infinity)
            RestoreButton(title: "I have a Lilac backup").frame(maxWidth: .infinity, minHeight: 44)
            Text(problem ?? "Your log stays on this iPhone. Signing in only fills in your name.").font(.footnote).foregroundStyle(problem == nil ? Color.muted : Color.rose)
        }
        .padding(24)
    }

    private var about: some View {
        page("About you", "For your targets and the body fat formula. Height and calories are needed.", enabled: (90...250).contains(profile.heightCm) && (1000...6000).contains(profile.kcalTarget), action: go) {
            ProfileFields(profile: $profile)
        }
    }

    private var connections: some View {
        page("Connect", "Skip any of these and add them later in Settings.", action: go) { ConnectionRows() }
    }

    private var backup: some View {
        page("Backup", "Pick a folder in Files. Lilac saves an encrypted copy there when you leave the app.",
             next: BackupService.shared.isOn ? "Continue" : "Not now", action: go) { BackupRows() }
    }

    private var reminders: some View {
        page("Reminders", "Workouts, walks, lunch, dinner, logging your day, measuring, and when your scale, Watch or Tonal goes quiet. Change any of them in Settings.", next: "Turn on reminders", action: { finish(ask: true) }) {
            Button("No reminders") {
                // They just said no, so Today doesn't bring it up. Settings still offers it.
                UserDefaults.standard.set(true, forKey: "notifications.noticeHidden")
                finish(ask: false)
            }
        }
    }

    private func finish(ask: Bool) {
        store.setProfile(profile)
        Task {
            if ask { _ = await Notifier.shared.askPermission() }
            store.finishOnboarding()
        }
    }
}
