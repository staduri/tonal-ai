import LilacCore
import Observation
import SwiftUI

@main
struct LilacApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    @State private var store = AppStore.shared

    @ViewBuilder private var root: some View {
        #if DEBUG
        if let name = Demo.screen { DemoScreen(name: name) } else { RootView() }
        #else
        RootView()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            root
                .environment(store)
                .tint(.lavender)
                .onOpenURL { _ in Router.shared.tab = .today }
        }
        .backgroundTask(.appRefresh(WeeklyRefresh.id)) { await AppStore.shared.weeklyRefresh() }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active:
                store.open()
                Task { await store.checkNotifications() }
                Task { await store.refresh() }
            case .background: BackupService.shared.runIfNeeded()
            default: break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Notifier.shared.start()
        // The first build asked for a DeepSeek key. It ships with the app now.
        Keychain.set(.deepSeekKey, nil)
        if UserDefaults.standard.bool(forKey: "health.asked") { Self.watchHealth() }
        NotificationCenter.default.addObserver(forName: UIApplication.significantTimeChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await AppStore.shared.refresh() }
        }
        return true
    }

    @MainActor static func watchHealth() {
        HealthService.shared.observe { await AppStore.shared.refresh() }
        HealthFreshness.shared.observe { await AppStore.shared.sourcesChanged(watch: $0) }
    }
}

@MainActor @Observable
final class Router {
    static let shared = Router()
    enum Tab: Hashable { case today, week, meals, progress, trends }
    var tab = Tab.today
    /// The week the Week tab should open on, set by the planning reminder.
    var planNextWeek = false
    /// Set by the end of setup: opens the first drafted week.
    var planFirstWeek = false

    /// A sheet Today should show, asked for by a reminder.
    struct Request: Equatable { var place: ReminderPlace; var day: DayKey; var id = UUID() }
    var request: Request?

    /// The week Progress should open the summary on.
    struct SummaryRequest: Hashable { var week: DayKey; var id = UUID() }
    var summary: SummaryRequest?

    func open(kind: String, target: String? = nil, day: DayKey = DayKey(.now)) {
        let place = ReminderPlace(kind: kind, target: target)
        request = nil
        switch place {
        case .planWeek:
            // Opened a day late, "next week" is already this week.
            planNextWeek = day.weekStart == DayKey(.now).weekStart
            tab = .week
        case .week: tab = .week
        case .progress: tab = .progress
        case .today: tab = .today
        case .summary(let week):
            summary = SummaryRequest(week: week ?? day.weekStart)
            tab = .progress
        case .measure, .sources, .tonalSignIn, .meal, .closeOut:
            request = Request(place: place, day: day)
            tab = .today
        }
    }
}

struct RootView: View {
    @Environment(AppStore.self) private var store
    @State private var router = Router.shared
    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        @Bindable var store = store
        Group {
            if !store.isOpen {
                CouldNotOpenView()
            } else if store.onboarded {
                TabView(selection: $router.tab) {
                    Tab("Today", systemImage: "checklist", value: Router.Tab.today) { TodayView() }
                    Tab("Week", systemImage: "calendar", value: Router.Tab.week) { WeekView() }
                    Tab("Meals", systemImage: "fork.knife", value: Router.Tab.meals) { MealsView() }
                    Tab("Progress", systemImage: "chart.line.uptrend.xyaxis", value: Router.Tab.progress) { ProgressTab() }
                    Tab("Trends", systemImage: "chart.dots.scatter", value: Router.Tab.trends) { TrendsView() }
                }
            } else {
                OnboardingView()
            }
        }
        .sheet(isPresented: $router.planFirstWeek) { PlanWeekView(week: PlanWeekView.first(today: store.today, minute: store.minute)) }
        .onReceive(clock) { _ in store.tick() }
        .alert("Something went wrong", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) {
            Button("OK") {}
        } message: { Text(store.problem ?? "") }
        .alert(store.notice ?? "", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) { Button("OK") {} }
    }
}

/// Shown instead of onboarding when the saved data can't be read, so it never looks as if everything is gone.
struct CouldNotOpenView: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text("Lilac can't open your data").font(.title.weight(.bold)).fontDesign(.rounded)
            Text("Nothing has been deleted. Try again first. If that doesn't help, restore your latest backup; the unreadable file is kept.")
            if let p = store.openProblem { Text(p).font(.footnote).foregroundStyle(Color.muted) }
            Spacer()
            Button("Try again") { store.open(); Task { await store.refresh() } }.buttonStyle(FilledButton())
            RestoreButton().frame(maxWidth: .infinity, minHeight: 44)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(Color.canvas)
    }
}
