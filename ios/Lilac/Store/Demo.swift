#if DEBUG
import LilacCore
import SwiftUI

/// A made-up person for screenshots and the tour, in a throwaway database. Started with `-demo`, never in a release build.
/// `-demoMinute 765` holds the clock at 12:45.
enum Demo {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-demo")
    static let url = URL.temporaryDirectory.appending(path: "demo-\(ProcessInfo.processInfo.processIdentifier)/lilac.sqlite")

    static var now: Date {
        guard isOn, UserDefaults.standard.object(forKey: "demoMinute") != nil else { return .now }
        return DayKey(.now).date(minute: UserDefaults.standard.integer(forKey: "demoMinute"))
    }

    static var archive: Archive {
        let today = DayKey(.now), week = SampleWeek.usualWeek
        var days: [DayRecord] = (1...84).reversed().map { back in
            var d = week.makeDay(today.adding(-back))
            for slot in MealSlot.allCases where !(slot == .snack && back % 5 == 0) { d.eatAll(slot) }
            for a in d.activities where back % 9 != 0 { d.setStatus(.done, activity: a.id) }
            if back % 6 == 0 { d.extras = [ExtraFood(name: "Dark chocolate", amount: "2 squares", macros: Macros(kcal: 120, protein: 2, carbs: 9, fat: 8))] }
            return d
        }
        var now = week.makeDay(today)
        now.eatAll(.breakfast)
        var walk = PlannedActivity(kind: .walk, minutes: 20, startMinute: 7 * 60)
        (walk.status, walk.completion) = (.done, Completion(source: .manual))
        now.activities = [walk, PlannedActivity(kind: .run, minutes: 30, startMinute: 12 * 60), PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40, startMinute: 18 * 60)]
        days.append(now)
        var p = Profile(name: "Sam", heightCm: 170, goalWeightKg: 70, kcalTarget: 2000)
        (p.activity, p.goal) = (.active, .lose)
        let tape = (0..<12).map { w in
            BodyMeasurement(day: today.adding(-7 * w - 1), neck: 38, chest: 100, stomach: 86 + Double(w) * 0.3, hip: 98, weightKg: 74 + Double(w) * 0.25)
        }
        return Archive(createdAt: .now, profile: p, schedule: Schedule(), usualWeek: week, foods: SampleWeek.foods, days: days, measurements: tape,
                       plannedWeeks: [today.weekStart], savedWorkouts: [], followedProgram: nil, hiddenHomeFoods: [])
    }
}
#endif

#if DEBUG

extension Demo {
    /// `-demoScreen history` opens one screen by itself, for the ones that take many taps to reach.
    static var screen: String? { isOn ? UserDefaults.standard.string(forKey: "demoScreen") : nil }
    static var setupStep: Int { isOn ? UserDefaults.standard.integer(forKey: "demoStep") : 0 }

    static let exercises = [
        ExercisePick(movement: TonalMovement(id: "a", name: "Bench Press", muscleGroups: ["Chest", "Triceps"]), sets: 4, amount: 10, block: 1),
        ExercisePick(movement: TonalMovement(id: "b", name: "Seated Row", muscleGroups: ["Back", "Biceps"]), sets: 4, amount: 10, block: 1),
        ExercisePick(movement: TonalMovement(id: "c", name: "Goblet Squat", muscleGroups: ["Quads", "Glutes"]), sets: 3, amount: 12, block: 2),
        ExercisePick(movement: TonalMovement(id: "d", name: "Plank", muscleGroups: ["Abs"], countReps: false), sets: 3, amount: 40, block: 3),
    ]
}

struct DemoScreen: View {
    @Environment(AppStore.self) private var store
    var name: String

    var body: some View {
        let today = store.today
        switch name {
        case "setup": OnboardingView()
        case "settings": SettingsView()
        case "settings-targets": SettingsView(opensAt: .targets)
        case "settings-connections": SettingsView(opensAt: .connections)
        case "settings-notifications": SettingsView(opensAt: .notifications)
        case "settings-times": SettingsView(opensAt: .times)
        case "settings-backups": SettingsView(opensAt: .backups)
        case "settings-ai": SettingsView(opensAt: .ai)
        case "settings-about": SettingsView(opensAt: .about)
        case "recovery-key": RecoveryKeySheet()
        case "restore": RestoreSheet {}
        case "sign-in": SignInSheet(service: .tonal)
        case "sign-in-nuven": SignInSheet(service: .nuven)
        case "history": NavigationStack { HistoryView() }
        case "history-day": NavigationStack { HistoryDayView(day: today.adding(-2)) }
        case "summary": NavigationStack { WeeklySummaryView(week: today.weekStart.adding(-7)) }
        case "share": ShareCardView(subject: .week(today.weekStart.adding(-7)))
        case "plan": PlanWeekView(week: today.weekStart.adding(7))
        case "usuals": NavigationStack { UsualsView() }
        case "add-food": AddFoodSheet(title: "Add to lunch", slot: .lunch, day: today) { _, _ in }
        case "meal-fit":
            // Tomorrow's lunch with a heavy hand on the pasta, so it is over its share.
            MealSheet(day: today.adding(1), slot: .lunch).task {
                store.edit(today.adding(1)) { $0.update(.lunch) { if !$0.items.isEmpty, $0.items[0].quantity == 90 { $0.items[0].setQuantity(150) } } }
            }
        case "meals-empty":
            // Today's later meals emptied, as on a new install that only plans meals.
            MealsView().task {
                store.edit(today) { d in for s in [MealSlot.lunch, .snack, .dinner] { d.update(s) { $0.items = [] } } }
            }
        case "food-form": NavigationStack { FoodForm(draft: FoodDraft(name: "Greek yogurt", quantity: 100, kcal: 59, protein: 10, carbs: 4, fat: 0.4)) { _ in } }
        case "amount": AmountSheet(item: store.day(today).meals[1].items[0], plan: { _ in }) { _ in }
        case "weight": WeightSheet(day: today)
        case "nuven": NuvenImportView(day: today)
        case "day-meals": NavigationStack { DayMealsView(day: today.adding(1)) }
        case "workout-editor": WorkoutEditorView(edit: WorkoutEdit(name: "Push and pull", target: WorkoutTarget(.fullBody), minutes: 40, exercises: Demo.exercises), day: today, isOnTonal: false) { _ in }
        case "creator": WorkoutCreatorView(day: today)
        case "tonal-browse": NavigationStack { TonalBrowseView(day: today) { _ in } }
        case "build": BuildWorkoutsView(days: [today])
        case "photo": PhotoCaptureView(angle: .front, shot: nil) { _ in }
        case "week-done": WeekDoneView(sessions: 5)
        case "cannot-open": CouldNotOpenView()
        // Loading placeholders, which real data replaces too quickly to photograph.
        case "loading":
            ScrollView {
                VStack(alignment: .leading, spacing: 24) { TrendsPlaceholder(); SummaryPlaceholder(); OptionPlaceholders() }.padding(Space.edge)
            }
            .background(Color.canvas)
        case "loading-list": NavigationStack { CardList { Section("Suggested by Tonal") { LoadingRow {} } }.scrollContentBackground(.hidden).background(Color.canvas) }
        default: Text("No screen called \(name)")
        }
    }
}
#endif
