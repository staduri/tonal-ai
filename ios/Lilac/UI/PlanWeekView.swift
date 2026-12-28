import LilacCore
import Observation
import SwiftUI

/// "Plan my week": two questions the first time, then a draft to change and accept. Nothing is saved until "Use this week".
struct PlanWeekView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var plan: WeekPlan

    init(week: DayKey) { _plan = State(initialValue: WeekPlan(week: week)) }

    /// This week while enough of it is left, otherwise the next.
    static func first(today: DayKey, minute: Int) -> DayKey {
        WeekPlanner.days(for: today.weekStart, today: today, minute: minute).first?.weekStart ?? today.weekStart
    }

    var body: some View {
        NavigationStack {
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.canvas)
                .navigationTitle("Plan my week").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(plan.isSaved ? "Done" : "Cancel") { dismiss() } }
                    if plan.step == .draft {
                        ToolbarItem(placement: .primaryAction) { Button("What to include", systemImage: "slider.horizontal.3") { plan.askAgain() } }
                    }
                }
        }
        .interactiveDismissDisabled(plan.draft != nil)
        .task { await plan.start() }
        .onDisappear { plan.close() }
        .onChange(of: plan.isFinished) { _, done in if done { dismiss() } }
    }

    @ViewBuilder private var page: some View {
        switch plan.step {
        case .looking: PlanWaiting(text: "Looking at your last 4 weeks")
        case .questions: PlanQuestions(plan: plan)
        case .drafting: PlanWaiting(text: "Planning your week", skip: plan.isAsking ? { plan.stopAsking() } : nil)
        case .draft: PlanDraft(plan: plan)
        case .saved(let skipped): PlanSkipped(plan: plan, skipped: skipped)
        }
    }
}

// MARK: - State

@MainActor @Observable
final class WeekPlan {
    enum Step: Equatable { case looking, questions, drafting, draft, saved(skipped: [DayKey]) }

    let week: DayKey
    private(set) var step = Step.looking
    private(set) var isFinished = false
    var include: Set<ActivityKind> = []
    var avoids = ""
    private(set) var draft: WeekDraft?
    private(set) var mode = WeekPlanner.Mode.fill
    private(set) var note: String?
    private(set) var problem: String?
    /// Days whose meals are being chosen again.
    private(set) var busy: Set<DayKey> = []
    private(set) var isAsking = false
    var makeUsual = false
    var isSaved: Bool { if case .saved = step { true } else { false } }

    private var history = PlanHistory()
    private var planner: WeekPlanner?
    private var meals: MealPlanner?
    /// Answers for an earlier draft are dropped.
    private var version = 0
    private var cleared: Set<DayKey> = []
    private var asking: Task<[DayKey: MealChoice], Error>?
    private var redoing: [DayKey: Task<Void, Never>] = [:]
    private var store: AppStore { .shared }

    /// What was picked last time. A choice, not data from anywhere, so it stays out of the database.
    private static let includeKey = "plan.include"

    init(week: DayKey) { self.week = week }

    // MARK: Questions

    func start() async {
        guard step == .looking else { return }
        // Held in memory for the Trends tab too. Tonal can be slow, so this doesn't wait for it forever.
        let load = Task { await TrendsHealth.shared.load(today: store.today) }
        for _ in 0..<60 where !TrendsHealth.shared.finished {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return load.cancel() }
        }
        let read = TrendsHealth.shared.readings
        history = PlanHistory(days: store.days.values, recorded: read.workouts, steps: read.steps, today: store.today)
        avoids = (store.profile.avoids ?? []).joined(separator: ", ")
        if let last = UserDefaults.standard.stringArray(forKey: Self.includeKey) {
            include = Set(last.compactMap(ActivityKind.init(rawValue:)))
            if store.profile.avoids != nil { return await makeDraft(.fill) }
        } else {
            include = Set(WeekPlanner.choices.filter { history.counts[$0] != nil })
        }
        step = .questions
    }

    var fromHistory: Bool { WeekPlanner.choices.contains { history.counts[$0] != nil } }

    func askAgain() {
        cancelWork()
        (draft, step) = (nil, .questions)
    }

    func answer() async {
        UserDefaults.standard.set(WeekPlanner.choices.filter(include.contains).map(\.rawValue), forKey: Self.includeKey)
        // Only this field, on whatever the profile is now.
        var profile = store.profile
        profile.avoids = FoodAvoidance.list(avoids)
        if profile != store.profile { store.setProfile(profile) }
        await makeDraft(.fill)
    }

    // MARK: Draft

    private func cancelWork() {
        version += 1
        stopAsking()
        redoing.values.forEach { $0.cancel() }
        (redoing, busy, cleared) = ([:], [], [])
    }

    func close() {
        stopAsking()
        redoing.values.forEach { $0.cancel() }
    }

    /// Goes on with Lilac's own rules.
    func stopAsking() { asking?.cancel() }

    func makeDraft(_ mode: WeekPlanner.Mode) async {
        cancelWork()
        let mine = version, now = Date.now, today = DayKey(now), minute = now.minuteOfDay()
        self.mode = mode
        (step, note, problem) = (.drafting, nil, nil)
        let p = WeekPlanner(include: include, level: store.profile.activity, stepTarget: store.profile.stepTarget, history: history,
                            usual: store.usualWeek, schedule: store.schedule, today: today, minute: minute)
        // The list of avoided foods as typed, in case saving it failed.
        let m = store.mealPlanner(avoids: FoodAvoidance.list(avoids), today: today)
        var d = p.draft(WeekPlanner.days(for: week, today: today, minute: minute), mode: mode, record: store.day)
        for i in d.days.indices { d.days[i].turn = i }
        (planner, meals) = (p, m)
        let tasks = d.days.compactMap { m.task(for: $0.now, open: $0.slots) }
        let choices = await choose(tasks, with: m)
        guard mine == version else { return }
        let filled = await Self.fill(d, with: m, choices: choices ?? [:])
        guard mine == version else { return }
        if choices == nil, !tasks.isEmpty, DeepSeekService.shared.isConnected { note = "Lilac picked these meals with its own rules, without DeepSeek." }
        (draft, step) = (filled, .draft)
    }

    /// Nil when DeepSeek is off, out of reach, skipped or made no sense.
    private func choose(_ tasks: [MealTask], with m: MealPlanner, not used: [String] = []) async -> [DayKey: MealChoice]? {
        guard !tasks.isEmpty, DeepSeekService.shared.isConnected else { return nil }
        let prompt = AI.weekMealsPrompt(tasks, foods: m.foods, avoids: FoodAvoidance.list(avoids), not: used), foods = m.foods
        let task = Task { try await DeepSeekService.shared.ask(prompt) { try AI.parseWeekMeals($0, tasks: tasks, foods: foods) } }
        (asking, isAsking) = (task, true)
        defer { isAsking = false }
        return try? await task.value
    }

    private nonisolated static func fill(_ draft: WeekDraft, with m: MealPlanner, choices: [DayKey: MealChoice]) async -> WeekDraft {
        await Task.detached {
            var d = draft
            for i in d.days.indices { m.fill(&d.days[i], choice: choices[d.days[i].id]) }
            return d
        }.value
    }

    // MARK: Changing it

    /// Why there are no meals at all, or nil.
    var mealProblem: String? { meals?.problem }

    var canReplaceMore: Bool { mode == .fill && draft.map { planner?.canReplaceMore($0) ?? false } ?? false }

    func fit(_ d: WeekDraft.Day) -> MealPlanner.Fit? {
        guard !d.drafted.isEmpty else { return nil }
        return meals?.fit(d.now, open: d.slots)
    }

    private func edit(_ day: DayKey, _ change: (inout WeekDraft.Day) -> Void) {
        guard let i = draft?.days.firstIndex(where: { $0.id == day }) else { return }
        change(&draft!.days[i])
    }

    func otherMeals(_ day: DayKey) {
        guard let m = meals, let d = draft?.days.first(where: { $0.id == day }), !busy.contains(day), let task = m.task(for: d.now, open: d.slots) else { return }
        let mine = version, used = Set(d.drafted.flatMap(\.items).map(\.name)).sorted()
        busy.insert(day)
        cleared.remove(day)
        redoing[day] = Task {
            let choice = await redo(task, with: m, not: used)
            guard mine == version else { return }
            busy.remove(day)
            // Onto the day as it is now: its activities may have changed while waiting.
            guard var next = draft?.days.first(where: { $0.id == day }) else { return }
            next.turn += 7
            m.fill(&next, choice: choice)
            edit(day) { $0 = next }
        }
    }

    private func redo(_ task: MealTask, with m: MealPlanner, not used: [String]) async -> MealChoice? {
        guard DeepSeekService.shared.isConnected else { return nil }
        let foods = m.foods
        return try? await DeepSeekService.shared.ask(AI.weekMealsPrompt([task], foods: foods, avoids: FoodAvoidance.list(avoids), not: used)) {
            try AI.parseWeekMeals($0, tasks: [task], foods: foods)
        }[task.day]
    }

    func noMeals(_ day: DayKey) {
        edit(day) { $0.clearMeals() }
        cleared.insert(day)
    }

    /// Why a day with open meals has none planned, unless the person took them off.
    func whyNoMeals(_ d: WeekDraft.Day) -> String? {
        guard let meals, meals.problem == nil, d.drafted.isEmpty, !d.slots.isEmpty, !cleared.contains(d.id), !busy.contains(d.id) else { return nil }
        return meals.task(for: d.now, open: d.slots) == nil ? "There's no room left for more meals on this day." : "Your foods don't add up to a full day, so no meals are planned."
    }
    func remove(_ activity: UUID, on day: DayKey) { edit(day) { $0.remove(activity: activity) } }
    func swap(_ a: DayKey, _ b: DayKey) { if draft != nil { planner?.swap(a, b, in: &draft!) } }
    func setSession(_ kind: ActivityKind?, focus: Focus? = nil, on day: DayKey) { if draft != nil { planner?.setSession(kind, focus: focus, on: day, in: &draft!) } }

    /// The workout creator saves onto the real day, so the draft has to follow it.
    func catchUp(_ day: DayKey) { draft?.catchUp(on: store.day(day), usual: store.usualWeek) }

    // MARK: Accepting

    func accept() {
        guard step == .draft, !isFinished, let draft, busy.isEmpty else { return }
        let earlier = store.problem
        store.problem = nil
        let skipped = store.applyPlan(draft.changes, together: draft.links, week: draft.week)
        let failed = store.problem
        store.problem = earlier
        if let problem = failed {
            // The app's own alert would open under this sheet and never show.
            self.problem = "This week wasn't saved. \(problem)"
            return
        }
        if makeUsual { store.setUsualWeek(draft.usual(store.usualWeek, except: skipped)) }
        if skipped.isEmpty { isFinished = true } else { step = .saved(skipped: skipped.sorted()) }
    }

    /// Back to the days that were left out, on top of what they hold now.
    func reviewSkipped(_ skipped: [DayKey]) {
        draft?.keep { skipped.contains($0) && $0 >= store.today }
        for day in skipped { catchUp(day) }
        (note, problem) = (nil, nil)
        if draft?.changes.isEmpty ?? true { isFinished = true } else { step = .draft }
    }
}

// MARK: - Pages

private struct PlanWaiting: View {
    var text: String
    var skip: (() -> Void)?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(text).font(.heading)
                    if let skip { Button("Don't wait for DeepSeek", action: skip).font(.strong).frame(minHeight: Space.touch) }
                }
                // The shape of the draft that is coming.
                ForEach(0..<3, id: \.self) { _ in
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Monday, January 4").font(.heading)
                            Text("Strength, full body, 40 min")
                            Text("Breakfast, lunch, snack and dinner").font(.small)
                        }
                    }
                    .skeleton()
                }
            }
            .padding(Space.edge)
        }
        .scrollDisabled(true)
    }
}

private struct PlanQuestions: View {
    @Environment(AppStore.self) private var store
    @Bindable var plan: WeekPlan

    var body: some View {
        CardForm {
            // Someone who set up before Lilac asked about this.
            if store.profile.activity == nil {
                Section {
                    NavigationLink { TargetsView() } label: { Label("Set your activity and goal", systemImage: "figure.walk.motion").foregroundStyle(Color.lavender) }
                } footer: { Text("Lilac doesn't know how active you are yet, so it starts light.") }
            }
            Section {
                ForEach(WeekPlanner.choices) { kind in
                    Toggle(isOn: Binding(get: { plan.include.contains(kind) }, set: { on in
                        if on { plan.include.insert(kind) } else { plan.include.remove(kind) }
                    })) { Label { Text(kind.name) } icon: { Image(systemName: kind.symbol).foregroundStyle(Color.muted) } }
                }
            } header: { Text("What should I include?") } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if plan.fromHistory { Text("Switched on from what you've done in the last 4 weeks.") }
                }
            }
            Section {
                TextField("Peanuts, pork, mushrooms", text: $plan.avoids, axis: .vertical).accessibilityLabel("Foods you don't eat")
            } header: { Text("Anything you don't eat?") } footer: {
                Text("Lilac leaves out foods with these words in their name. Lilac can't check for allergens. Read the label.")
            }
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Button("Make a plan") { Task { await plan.answer() } }.buttonStyle(FilledButton()).padding(Space.edge).background(Color.canvas)
        }
    }
}

private struct PlanSkipped: View {
    var plan: WeekPlan
    var skipped: [DayKey]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionTitle("Saved, except \(skipped.map(\.weekday.name).formatted())")
            Text("\(skipped.count == 1 ? "That day" : "Those days") changed after this draft was made, so Lilac left \(skipped.count == 1 ? "it" : "them") as \(skipped.count == 1 ? "it is" : "they are").")
            Button("Look at \(skipped.count == 1 ? "it" : "them") again") { plan.reviewSkipped(skipped) }.buttonStyle(SoftButton())
            Spacer()
        }
        .padding(Space.edge).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PlanDraft: View {
    @Bindable var plan: WeekPlan
    @State private var creating: DayKey?

    var body: some View {
        let days = plan.draft?.days ?? [], changed = !(plan.draft?.changes.isEmpty ?? true)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    if let first = days.first, let last = days.last { SectionTitle(first.id == last.id ? first.id.long : "\(first.id.brief) to \(last.id.brief)") }
                    Text(changed ? "A draft. Nothing is saved until you use it." : "There is nothing to add. These days are already planned.").font(.small).foregroundStyle(Color.muted)
                    ForEach([plan.note, plan.mealProblem].compactMap { $0 }, id: \.self) { Text($0).font(.small).foregroundStyle(Color.muted) }
                }
                ForEach(Array(days.enumerated()), id: \.element.id) { i, d in PlanDayCard(plan: plan, day: d) { creating = d.id }.popIn(i) }
                if plan.canReplaceMore {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("Replace unlogged days", systemImage: "arrow.triangle.2.circlepath") { Task { await plan.makeDraft(.replace) } }.buttonStyle(SoftButton())
                        Text("Plans over earlier plans and your usual activities. Your usual meals, and anything you logged or made yourself, stay.").font(.small).foregroundStyle(Color.muted)
                    }
                } else if plan.mode == .replace {
                    Button("Only fill the gaps") { Task { await plan.makeDraft(.fill) } }.font(.strong).frame(minHeight: Space.touch)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Make this my usual", isOn: $plan.makeUsual)
                    Text("These activities then fill in every week. Meals stay as they are in your usual week.").font(.small).foregroundStyle(Color.muted)
                }
                if days.contains(where: { !$0.drafted.isEmpty }) {
                    Text("Lilac can't check for allergens. Read the label.").font(.small).foregroundStyle(Color.muted)
                }
            }
            .padding(Space.edge)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                if let problem = plan.problem { Text(problem).font(.small).foregroundStyle(Color.rose) }
                Button("Use this week") { plan.accept() }.buttonStyle(FilledButton()).disabled(!plan.busy.isEmpty || !changed && !plan.makeUsual)
            }
            .padding(Space.edge).background(Color.canvas)
        }
        .fullScreenCover(item: $creating, onDismiss: catchUp) { WorkoutCreatorView(day: $0) }
    }

    /// The day isn't known any more once the cover has closed, and checking an unchanged one costs nothing.
    private func catchUp() { for d in plan.draft?.days ?? [] { plan.catchUp(d.id) } }
}

private struct PlanDayCard: View {
    var plan: WeekPlan
    var day: WeekDraft.Day
    var create: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(day.id.long).font(.strong).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if plan.busy.contains(day.id) { ProgressView().accessibilityLabel("Choosing other meals") } else { PlanDayMenu(plan: plan, day: day) }
                }
                if day.now.activities.isEmpty { Text("Rest day").foregroundStyle(Color.muted) }
                ForEach(day.now.activities) { a in PlanActivityRow(activity: a, create: a.kind == .strength && a.status == .planned && a.workout == nil && day.linked.isEmpty ? create : nil) }
                // The creator works on the saved day, which doesn't have the swap yet.
                if !day.linked.isEmpty { Text("Swapped. Use this week first, then create workouts from Week.").font(.small).foregroundStyle(Color.muted) }
                if !day.now.meals.allSatisfy(\.items.isEmpty) {
                    Divider()
                    ForEach(day.now.meals.filter { !$0.items.isEmpty }) { PlanMealRow(meal: $0) }
                }
                if let summary { Text(summary).font(.small).foregroundStyle(Color.muted) }
            }
        }
    }

    private var summary: String? {
        switch plan.fit(day) {
        case .good: "\(kcal(day.now.planned.kcal)), \(Int(day.now.planned.protein.rounded())) g protein"
        case .closest(let got): "Closest I could get: \(kcal(got.kcal)), \(Int(got.protein.rounded())) g protein"
        case .tooLittle, nil: plan.whyNoMeals(day)
        }
    }
}

private struct PlanActivityRow: View {
    var activity: PlannedActivity
    var create: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: activity.status == .done ? "checkmark.circle.fill" : activity.kind.symbol).font(.small).foregroundStyle(activity.status == .done ? Color.lavender : Color.muted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(activity.title)  \(Text("\(activity.minutes)\u{00A0}min").font(.small).foregroundStyle(Color.muted))")
                    .accessibilityLabel("\(activity.title), \(activity.minutes) minutes\(activity.status == .done ? ", done" : "")")
                if let create { Button("Create a workout for this", action: create).font(.strong).multilineTextAlignment(.leading).frame(minHeight: Space.touch) }
            }
        }
    }
}

private struct PlanMealRow: View {
    var meal: Meal
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(meal.title ?? meal.slot.name)  \(Text(kcal(meal.planned.kcal)).font(.small).foregroundStyle(Color.muted))")
            Text(meal.items.map { "\($0.name) \(amount($0.quantity, $0.unit))" }.joined(separator: ", ")).font(.small).foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PlanDayMenu: View {
    var plan: WeekPlan
    var day: WeekDraft.Day

    var body: some View {
        let others = (plan.draft?.days ?? []).filter { $0.isOpen && $0.id != day.id }
        let mine = day.now.activities.filter { day.added.contains($0.id) }
        if day.isOpen || !day.slots.isEmpty || !mine.isEmpty {
            Menu {
                if !day.slots.isEmpty, plan.mealProblem == nil {
                    Button(day.drafted.isEmpty ? "Plan meals" : "Different meals", systemImage: "fork.knife") { plan.otherMeals(day.id) }
                    if !day.drafted.isEmpty { Button("No planned meals", systemImage: "minus.circle") { plan.noMeals(day.id) } }
                }
                if day.isOpen {
                    Menu("Change the session", systemImage: "dumbbell") {
                        ForEach(Focus.allCases) { f in Button(f.name) { plan.setSession(.strength, focus: f, on: day.id) } }
                        ForEach([ActivityKind.run, .bike, .swim]) { k in Button(k.name, systemImage: k.symbol) { plan.setSession(k, on: day.id) } }
                        Button("Rest day", systemImage: "moon") { plan.setSession(nil, on: day.id) }
                    }
                    if !others.isEmpty {
                        Menu("Swap activities with", systemImage: "arrow.left.arrow.right") {
                            ForEach(others) { o in Button(o.id.long) { plan.swap(day.id, o.id) } }
                        }
                    }
                }
                ForEach(mine) { a in Button("Remove \(a.title)", systemImage: "trash", role: .destructive) { plan.remove(a.id, on: day.id) } }
            } label: { Image(systemName: "ellipsis").frame(width: Space.touch, height: Space.touch).contentShape(.rect) }
                .accessibilityLabel("Change \(day.id.long)")
        }
    }
}
