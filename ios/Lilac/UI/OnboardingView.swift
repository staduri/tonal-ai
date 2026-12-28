import AuthenticationServices
import LilacCore
import SwiftUI

/// Setup. Everything typed or read stays in `draft` until the last step.
struct OnboardingView: View {
    private enum Step: Int, CaseIterable { case welcome, health, about, activity, goal, targets, connections, reminders }

    @Environment(AppStore.self) private var store
    #if DEBUG
    @State private var step = Step(rawValue: Demo.setupStep) ?? .welcome
    #else
    @State private var step = Step.welcome
    #endif
    @State private var draft = TargetDraft()
    @State private var health: HealthService.About?
    /// The numbers Lilac filled in, to tell them from typed ones.
    @State private var filled: TargetNumbers?
    @State private var setsOwn = false
    @State private var finishing = false
    @State private var forward = true
    @Environment(\.accessibilityReduceMotion) private var still

    private var suggestion: TargetSuggestion? { draft.suggestion(averages: health?.averages, thisYear: store.today.year) }

    var body: some View {
        VStack(spacing: 0) {
            if step != .welcome { SetupProgress(step: step.rawValue, total: Step.allCases.count - 1) { move(-1) } }
            // The page that leaves and the one that arrives overlap, so they must not share the height.
            ZStack {
                page
                    .id(step)
                    .transition(still ? .opacity : .asymmetric(insertion: .offset(x: forward ? 60 : -60).combined(with: .opacity), removal: .opacity))
            }
        }
        .background(Color.canvas)
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .welcome: WelcomeStep(name: $draft.name) { move(1) }
        case .health:
            HealthStep(connected: health != nil, found: fill) { move(1) }
        case .about:
            SetupPage(title: "About you", detail: "Height and sex are needed for the body fat formula. Weight and birth year are only for suggesting your targets.",
                      enabled: aboutIsReady, action: { move(1) }) {
                AboutSection(draft: $draft, health: health, thisYear: store.today.year)
            }
        case .activity:
            SetupPage(title: "How active are you?", detail: activityDetail, next: draft.activity == nil ? "Skip" : "Continue", skips: draft.activity == nil, action: { move(1) }) {
                Section {
                    ForEach(ActivityLevel.allCases, id: \.self) { level in
                        ChoiceRow(title: level.title, detail: level.detail, on: draft.activity == level) { draft.activity = level }
                    }
                }
            }
        case .goal:
            SetupPage(title: "Your goal", detail: "You can change this whenever you like.", next: draft.goal == nil ? "Skip" : "Continue", skips: draft.goal == nil, enabled: draft.goalProblem == nil, action: { move(1) }) {
                GoalSections(draft: $draft)
            }
        case .targets:
            SetupPage(title: "Your targets", detail: targetsDetail, enabled: draft.numbers.isValid, action: { move(1) }) {
                DailyTargetRows(numbers: $draft.numbers, sex: draft.sex, suggestion: setsOwn ? nil : suggestion)
                if suggestion != nil { suggestionSection }
            }
            .onAppear(perform: suggest)
        case .connections:
            SetupPage(title: "Tonal and Nuven", detail: "Skip either one and add it later in Settings.", action: { move(1) }) {
                Section { ConnectionRows(showsHealth: false) }
            }
        case .reminders:
            SetupPage(title: "Reminders", detail: "Workouts, walks, lunch, dinner, logging your day, measuring, and when your scale, Watch or Tonal goes quiet. Change any of them in Settings.",
                      next: "Turn on reminders", enabled: !finishing, action: { finish(ask: true) }) {
                Section {
                    Button("No reminders") {
                        // They just said no, so Today doesn't bring it up. Settings still offers it.
                        UserDefaults.standard.set(true, forKey: "notifications.noticeHidden")
                        finish(ask: false)
                    }
                    .disabled(finishing)
                } footer: { Text("Lilac backs up weekly. Change this in Settings.") }
            }
        }
    }

    private func move(_ by: Int) {
        forward = by > 0
        withAnimation(Motion.pop) { step = Step(rawValue: step.rawValue + by) ?? step }
    }

    // MARK: About, activity and goal

    /// Fills blanks only, so going back never undoes something typed.
    private func fill(_ found: HealthService.About) {
        health = found
        if draft.heightCm == nil { draft.heightCm = found.heightCm }
        if draft.weightKg == nil { draft.weightKg = found.weight?.value }
        if draft.birthYear == nil { draft.birthYear = found.birthYear }
        if draft.sex == nil { draft.sex = found.sex }
        if draft.activity == nil { draft.activity = found.averages.level }
    }

    private var aboutIsReady: Bool { draft.heightCm != nil && draft.sex != nil && draft.problem(thisYear: store.today.year) == nil }

    private var activityDetail: String {
        guard let a = health?.averages else { return "Pick what sounds like a normal week." }
        let parts = [a.steps.map { "\(Int(($0 / 100).rounded() * 100).formatted()) steps" }, a.exerciseMinutes.map { "\(Int($0.rounded())) exercise minutes" }].compactMap { $0 }
        guard !parts.isEmpty else { return "There isn't a full week in Apple Health to go by. Pick what sounds like a normal week." }
        return "Your last 30 days in Apple Health: about \(parts.formatted(.list(type: .and))) a day."
    }

    // MARK: Targets

    private var targetsDetail: String {
        if suggestion != nil { return setsOwn ? "Type the numbers you want to use." : "Lilac's suggestion. Change any number." }
        let gaps = draft.missing(thisYear: store.today.year).map(\.rawValue).formatted(.list(type: .and))
        return "Type your own. For a suggestion, go back and add your \(gaps)."
    }

    private var suggestionSection: some View {
        Section {
            if setsOwn || draft.numbers != suggestion?.numbers {
                Button("Use Lilac's suggestion") {
                    setsOwn = false
                    use(suggestion?.numbers)
                }
            }
            if !setsOwn {
                Button("Set my own") {
                    setsOwn = true
                    draft.numbers = TargetNumbers()
                }
            }
        } footer: { EstimateNote() }
    }

    /// Follows the answers until the person types a number of their own.
    private func suggest() {
        guard !setsOwn, draft.numbers == filled ?? TargetNumbers() else { return }
        use(suggestion?.numbers)
    }

    private func use(_ numbers: TargetNumbers?) {
        filled = numbers
        draft.numbers = numbers ?? TargetNumbers()
    }

    private func finish(ask: Bool) {
        guard !finishing else { return }
        finishing = true
        var p = Profile(heightCm: 0, kcalTarget: 0)
        draft.apply(to: &p, from: TargetDraft(), thisYear: store.today.year)
        store.setProfile(p)
        // A weight from Apple Health is never saved, only one typed here.
        if draft.weightKg != health?.weight?.value { store.addWeight(draft.weightKg) }
        Task {
            if ask { _ = await Notifier.shared.askPermission() }
            store.finishOnboarding()
            Router.shared.planFirstWeek = store.onboarded
            finishing = false
        }
    }
}

// MARK: - Page parts

private struct SetupProgress: View {
    var step: Int
    var total: Int
    var back: () -> Void
    var body: some View {
        HStack {
            Button(action: back) { Image(systemName: "chevron.left").frame(width: Space.touch, height: Space.touch) }.accessibilityLabel("Back")
            ProgressView(value: Double(step), total: Double(total)).accessibilityLabel("Step \(step) of \(total)")
            Color.clear.frame(width: Space.touch, height: Space.touch)
        }
        .padding(.horizontal, 8)
    }
}

private struct SetupPage<Content: View>: View {
    var title: String
    var detail: String
    var next = "Continue"
    /// Nothing is chosen yet, so the button only skips.
    var skips = false
    var enabled = true
    var action: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        CardForm {
            // A header, not a row: a row's rounded corners clip the first letters.
            Section {} header: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.hero).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    Text(detail).font(.body).foregroundStyle(Color.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .textCase(nil).listRowInsets(.init())
            }
            content
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Group {
                // Skipping is the quiet way on; the fill is for going on with an answer.
                if skips {
                    Button(action: action) { Text(next).frame(maxWidth: .infinity) }.buttonStyle(SoftButton())
                } else {
                    Button(next, action: action).buttonStyle(FilledButton())
                }
            }
            .disabled(!enabled).padding(Space.edge).background(Color.canvas)
        }
    }
}

private struct ChoiceRow: View {
    var title: String
    var detail: String?
    var on: Bool
    var pick: () -> Void
    var body: some View {
        Button(action: pick) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).foregroundStyle(Color.ink)
                    if let detail { Text(detail).font(.small).foregroundStyle(Color.muted) }
                }
                Spacer(minLength: 0)
                CheckMark(on: on).accessibilityHidden(true)
            }
            // The row is already 48 tall (CardForm). The tap area reaches into its insets instead of adding to them.
            .padding(.vertical, Space.tight)
            .contentShape(.rect)
            .padding(.vertical, -Space.tight)
        }
        .buttonStyle(PopButton())
        .accessibilityAddTraits(on ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: on)
    }
}

private struct WelcomeStep: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var name: String
    var next: () -> Void
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Spacer()
            Image("Buddy").resizable().scaledToFit().frame(minHeight: 64, maxHeight: 190).accessibilityHidden(true).popIn()
            VStack(alignment: .leading, spacing: 8) {
                Text("Lilac").font(.hero)
                Text("Your week of training and meals, and the one thing to do next.").foregroundStyle(Color.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .popIn(1)
            Spacer()
            SignInWithAppleButton(.continue) { $0.requestedScopes = [.fullName] } onCompletion: { result in
                switch result {
                case .success(let auth):
                    if let c = auth.credential as? ASAuthorizationAppleIDCredential {
                        Keychain.set(.appleUser, c.user)
                        if let given = c.fullName?.givenName { name = given }
                    }
                    next()
                case .failure(let e as ASAuthorizationError) where e.code == .canceled: break
                case .failure: problem = "Apple sign-in isn't available right now. You can carry on without it."
                }
            }
            .signInWithAppleButtonStyle(scheme == .dark ? .white : .black).id(scheme).frame(height: 56).clipShape(.rect(cornerRadius: 12))
            Button("Continue without it", action: next).buttonStyle(SoftButton()).frame(maxWidth: .infinity)
            RestoreButton(title: "I have a Lilac backup").frame(maxWidth: .infinity, minHeight: Space.touch)
            Text(problem ?? "Your log stays on this iPhone. Signing in only fills in your name.").font(.small).foregroundStyle(problem == nil ? Color.muted : Color.rose)
        }
        .padding(Space.edge)
        .background(Color.canvas)
    }
}

private struct HealthStep: View {
    @Environment(AppStore.self) private var store
    var connected: Bool
    var found: (HealthService.About) -> Void
    var next: () -> Void
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        SetupPage(title: "Start with what your iPhone already knows",
                  detail: "Lilac can fill in your height, weight, birth year and sex from Apple Health, and see how active you are.",
                  next: connected ? "Continue" : busy ? "Reading Apple Health" : "Connect Apple Health", enabled: !busy && (connected || HealthService.shared.isAvailable), action: connected ? next : connect) {
            Section {
                if !connected { Button("Type it in instead", action: next).disabled(busy) }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let problem { Text(problem).foregroundStyle(Color.rose) }
                    if !HealthService.shared.isAvailable { Text("Apple Health isn't available on this device.") }
                    Text("Lilac only reads from Apple Health. Height, birth year and sex are saved once you confirm them. Your weight and activity readings aren't saved or sent anywhere.")
                }
            }
        }
    }

    private func connect() {
        (busy, problem) = (true, nil)
        Task {
            defer { busy = false }
            do {
                try await HealthService.shared.setUp()
                found(await HealthService.shared.about(today: store.today))
                next()
            } catch { problem = error.localizedDescription }
        }
    }
}

private struct AboutSection: View {
    @Binding var draft: TargetDraft
    var health: HealthService.About?
    var thisYear: Int

    var body: some View {
        Section {
            TextField("Name", text: $draft.name).textContentType(.givenName)
            field(source(draft.heightCm, health?.heightCm)) { OptionalNumber(title: "Height", unit: "cm", value: $draft.heightCm) }
            field(weightSource) { OptionalNumber(title: "Weight", unit: "kg", value: $draft.weightKg) }
            field(source(draft.birthYear, health?.birthYear)) { BirthYearRow(year: $draft.birthYear) }
            field(source(draft.sex, health?.sex)) { SexPicker(sex: $draft.sex) }
        } footer: {
            if let bad = draft.problem(thisYear: thisYear) { Text(bad).foregroundStyle(Color.rose) }
        }
    }

    private func field<C: View>(_ source: String?, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
            if let source { Text(source).font(.small).foregroundStyle(Color.muted) }
        }
    }

    /// iOS never says whether reading was allowed, so an empty answer is only ever "Nothing found".
    private func source<T: Equatable>(_ value: T?, _ read: T?) -> String? {
        guard health != nil else { return nil }
        guard let read else { return value == nil ? "Nothing found in Apple Health" : nil }
        return value == read ? "From Apple Health" : nil
    }

    private var weightSource: String? {
        let text = source(draft.weightKg, health?.weight?.value)
        guard text == "From Apple Health", let day = health?.weight?.day else { return text }
        return "From Apple Health, \(day.date(minute: 720).formatted(date: .abbreviated, time: .omitted))"
    }
}

private struct GoalSections: View {
    @Binding var draft: TargetDraft

    var body: some View {
        Section {
            ForEach(GoalKind.allCases, id: \.self) { goal in
                ChoiceRow(title: goal.title, on: draft.goal == goal) {
                    draft.goal = goal
                    // Hidden for this goal, so it mustn't be saved unseen.
                    if goal == .keep { draft.goalWeightKg = nil }
                }
            }
        }
        if let goal = draft.goal, goal != .keep {
            Section { OptionalNumber(title: "Goal weight", unit: "kg", value: $draft.goalWeightKg) } footer: {
                if let bad = draft.goalProblem { Text(bad).foregroundStyle(Color.rose) }
                else if goal == .gain { Text("Lilac suggests a slow gain, about a quarter of a percent of your weight a week.") }
                else { Text("You can leave this empty.") }
            }
        }
        if draft.goal == .lose {
            Section("Pace") {
                ForEach(Pace.allCases, id: \.self) { pace in
                    ChoiceRow(title: pace.title(for: draft.weightKg), on: draft.pace == pace) { draft.pace = pace }
                }
            }
        }
    }
}
