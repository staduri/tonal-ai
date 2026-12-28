import LilacCore
import SwiftUI

struct TodayView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var sheet: Sheet?
    @State private var opened: MealSlot?
    /// The day a sheet was opened on, so one left open past midnight still belongs to that day.
    @State private var sheetDay = DayKey(.now)

    private func show(_ s: Sheet) { (sheetDay, sheet) = (store.today, s) }
    @State private var backup = BackupService.shared

    @State private var router = Router.shared

    /// Opens what a reminder asked for. Waits for a sheet that's already up, so nothing half typed is lost.
    private func showRequested() async {
        guard let r = router.request else { return }
        try? await Task.sleep(for: .milliseconds(300))
        for _ in 0..<120 where Self.isCovered && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) }
        guard !Task.isCancelled, router.request == r else { return }
        if !Self.isCovered {
            sheetDay = r.day
            switch r.place {
            case .meal(let slot): opened = slot
            case .measure: sheet = .measure
            case .sources: sheet = .sources
            case .tonalSignIn: if !TonalService.shared.isConnected { sheet = .tonal }
            // An empty day has nothing to close out, only things to add.
            case .closeOut: sheet = NextUpEngine.isEmpty(store.day(r.day)) ? .extras : .closeOut
            default: break
            }
        }
        router.request = nil
    }

    private static var isCovered: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).contains { $0.rootViewController?.presentedViewController != nil }
    }

    enum Sheet: String, Identifiable { case settings, sources, connections, backups, recoveryKey, tonal, extras, day, measure, weigh, closeOut, build, weekDone; var id: String { rawValue } }

    private var today: DayRecord { store.day(store.today) }

    /// Finished activities this week, once none are left to do. Nil before that.
    private var weekDone: Int? {
        let all = (0..<7).flatMap { store.day(store.today.weekStart.adding($0)).activities }
        let done = all.count { $0.status == .done }
        return done > 1 && all.allSatisfy { $0.status != .planned } ? done : nil
    }

    /// Once a week at most, and never on top of something else.
    private func celebrate() async {
        let week = store.today.weekStart.description
        guard weekDone != nil, UserDefaults.standard.string(forKey: "weekDone.shown") != week else { return }
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled, !Self.isCovered, weekDone != nil else { return }
        UserDefaults.standard.set(week, forKey: "weekDone.shown")
        show(.weekDone)
    }

    @Namespace private var zoom

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // The day belongs to the scene, so the thing to do is the biggest text.
                    NextUpCard(next: store.nextUp, day: today, open: { (sheetDay, opened) = (store.today, $0) }) { show($0) }.popIn()
                    notices
                    timeline.popIn(1)
                    food.popIn(2)
                    if store.health.steps != nil || store.health.sleepHours != nil { healthFacts(store.health).popIn(3) }
                }
                .padding(Space.edge)
                .sky(Sky(minute: store.minute))
            }
            .background(Color.canvas)
            .navigationTitle(store.today.weekday.name).navigationBarTitleDisplayMode(.inline)
            .refreshable { await store.refresh() }
            .task(id: router.request) { await showRequested() }
            .task(id: weekDone) { await celebrate() }
            .onChange(of: phase, initial: true) { if phase == .active { backup.cameForward() } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { NavigationLink { HistoryView() } label: { Label("History", systemImage: "clock.arrow.circlepath") } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { show(.settings) }
                }
            }
            .sheet(item: $opened) { MealSheet(day: sheetDay, slot: $0).navigationTransition(.zoom(sourceID: $0, in: zoom)) }
            .sheet(item: $sheet) { s in
                switch s {
                case .settings: SettingsView()
                case .sources: SettingsView(opensAt: .notifications, showsSources: true)
                case .connections: SettingsView(opensAt: .connections)
                case .backups: SettingsView(opensAt: .backups)
                case .recoveryKey: RecoveryKeySheet()
                case .tonal: SignInSheet(service: .tonal).onDisappear { Task { await store.refresh() } }
                case .extras: ExtrasSheet(day: sheetDay)
                case .day: EditDayView(day: sheetDay)
                case .measure: MeasureSheet()
                case .weigh: WeightSheet(day: sheetDay)
                case .closeOut: CloseOutSheet(day: sheetDay)
                case .build: BuildWorkoutsView(days: [sheetDay])
                case .weekDone: WeekDoneView(sessions: weekDone ?? 0)
                }
            }
        }
    }

    @ViewBuilder private var notices: some View {
        let _ = store.connectionsVersion
        if store.sources.tonalSignedOutOn != nil {
            notice("Tonal needs you to sign in again", "Lilac can't see your sessions until you do.", "dumbbell", opens: .tonal)
        }
        RemindersOffNotice()
        if let n = backup.notice {
            notice(n.title, n.detail, "externaldrive.badge.exclamationmark", opens: .backups)
        } else {
            SaveKeyNotice { show(.recoveryKey) }
        }
        if let e = NuvenService.shared.expires, e < .now.addingTimeInterval(3 * 86_400) {
            notice("Nuven sign-in ends soon", "Reconnect to keep importing meals.", "link", opens: .connections)
        }
    }

    private func notice(_ title: String, _ detail: String, _ symbol: String, opens: Sheet) -> some View {
        Button { show(opens) } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(Color.lavender)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.strong)
                    Text(detail).font(.small).foregroundStyle(Color.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.small).foregroundStyle(Color.muted)
            }
            .frame(minHeight: Space.touch).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private struct Entry: Identifiable {
        enum What { case meal(Meal), activity(PlannedActivity) }
        var id: String
        var start: Int
        var what: What
    }

    private var entries: [Entry] {
        let meals = today.meals.filter { !$0.items.isEmpty }.map { Entry(id: $0.id, start: store.schedule.start(of: $0.slot), what: .meal($0)) }
        let acts = today.activities.map { Entry(id: $0.id.uuidString, start: store.schedule.start(of: $0), what: .activity($0)) }
        return (meals + acts).sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle("Today's plan")
                Spacer()
                Button(entries.isEmpty ? "Add" : "Edit") { show(.day) }.font(.strong).frame(minWidth: Space.touch, minHeight: Space.touch, alignment: .trailing)
                    .accessibilityLabel(entries.isEmpty ? "Add to today's plan" : "Edit today's plan")
            }
            if entries.isEmpty { Text("Nothing planned today.").foregroundStyle(Color.muted) } else { Card {
                VStack(spacing: 0) {
                    ForEach(entries) { e in
                        switch e.what {
                        case .meal(let m): mealRow(m, e.start)
                        case .activity(let a): ActivityRow(day: store.today, activity: a, start: e.start)
                        }
                        if e.id != entries.last?.id { Divider() }
                    }
                }
            } }
        }
    }

    private func mealRow(_ m: Meal, _ start: Int) -> some View {
        Button { (sheetDay, opened) = (store.today, m.slot) } label: {
            HStack(spacing: 8) {
                CheckMark(on: m.isComplete, skipped: m.skipped)
                VStack(alignment: .leading, spacing: 0) {
                    Text(m.title ?? m.slot.name)
                    Text(mealDetail(m)).font(.small).foregroundStyle(Color.muted).lineLimit(1)
                }
                Spacer()
                Text(ReminderPlanner.clock(start)).font(.small).foregroundStyle(Color.muted)
                // An activity's circle ticks it. A meal opens, and this says so.
                Image(systemName: "chevron.right").font(.small).foregroundStyle(Color.muted).accessibilityHidden(true)
            }
            .frame(minHeight: 56).contentShape(.rect)
        }
        .buttonStyle(PopButton())
        .matchedTransitionSource(id: m.slot, in: zoom)
        .accessibilityHint("Shows the ingredients")
    }

    private func mealDetail(_ m: Meal) -> String {
        if m.skipped { return "Skipped" }
        let n = m.items.count(where: \.isChecked)
        if n > 0, n < m.items.count { return "\(n) of \(m.items.count) eaten, \(kcal(m.eaten.kcal))" }
        return m.isComplete ? kcal(m.eaten.kcal) : m.items.map(\.name).joined(separator: ", ")
    }

    private var food: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle("Food")
                Spacer()
                Button("Add extra", systemImage: "plus") { show(.extras) }.font(.strong).frame(minHeight: Space.touch)
            }
            Card { MacroBars(eaten: today.eaten, target: store.profile.target) }
        }
    }

    private func healthFacts(_ h: HealthService.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("From Apple Health")
            Card {
                HStack {
                    if let s = h.steps { fact(s.formatted(), "steps") }
                    if let s = h.sleepHours { fact(String(format: "%d:%02d", Int(s), Int(s * 60) % 60), "asleep") }
                    if let r = h.restingHeartRate { fact("\(r)", "resting bpm") }
                }
            }
        }
    }

    private func fact(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.heading)
            Text(label).font(.small).foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct ActivityRow: View {
    @Environment(AppStore.self) private var store
    var day: DayKey
    var activity: PlannedActivity
    var start: Int
    @State private var sharing: ShareSubject?

    private var isDone: Bool { activity.status == .done }
    /// Ticked off by a recording. Unticking it rejects that recording for good, so a tap never does.
    private var isSynced: Bool { isDone && activity.completion.map { $0.source != .manual } ?? false }

    private func share() { sharing = .activity(activity, day) }
    private func set(_ status: ActivityStatus) { store.edit(day) { $0.setStatus(status, activity: activity.id) } }

    var body: some View {
        HStack(spacing: 8) {
            Button { if isSynced { share() } else { set(isDone ? .planned : .done) } } label: {
                HStack(spacing: 8) {
                    CheckMark(on: isDone, skipped: activity.status == .skipped)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(activity.title)
                        Text(detail).font(.small).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Text(ReminderPlanner.clock(start)).font(.small).foregroundStyle(Color.muted)
                }
                .frame(minHeight: 56).contentShape(.rect)
            }
            .accessibilityHint(isSynced ? "Shares this activity" : isDone ? "Marks it as not done" : "Marks it as done")
            if isDone { ShareIcon(title: activity.title, action: share).transition(.scale.combined(with: .opacity)) }
        }
        .animation(Motion.pop, value: isDone)
        .buttonStyle(PopButton())
        .sheet(item: $sharing) { ShareCardView(subject: $0) }
        .contextMenu {
            if isDone { Button("Share", systemImage: "square.and.arrow.up", action: share) }
            if isSynced {
                Button("Didn't do this", systemImage: "xmark.circle") { set(.planned) }
            } else if activity.status == .skipped {
                Button("Not skipped", systemImage: "arrow.uturn.backward") { set(.planned) }
            } else {
                Button("Skip", systemImage: "minus.circle") { set(.skipped) }
            }
        }
        .sensoryFeedback(.success, trigger: activity.status == .done) { _, done in done }
    }

    private var detail: String {
        switch activity.status {
        case .skipped: return "Skipped"
        case .planned: return "\(activity.minutes) min" + (activity.workout?.tonalID != nil ? ", ready on your Tonal" : "")
        case .done:
            guard let c = activity.completion else { return "Done" }
            let parts = [c.minutes.map { "\(Int($0)) min" }, c.km.map { "\($0.formatted()) km" }, c.kcal.map { kcal($0) }].compactMap { $0 }
            let source = c.source == .tonal ? "From Tonal" : c.source == .health ? "From Apple Health" : "Done"
            return ([source] + parts).joined(separator: ", ")
        }
    }
}

/// On every finished activity, here and in History.
struct ShareIcon: View {
    var title: String
    var action: () -> Void
    var body: some View {
        Button("Share \(title)", systemImage: "square.and.arrow.up", action: action)
            .labelStyle(.iconOnly).foregroundStyle(Color.lavender).frame(width: Space.touch, height: Space.touch).contentShape(.rect)
    }
}

/// `SoftButton` has the same colour as the next-up card, so it would disappear on it.
private struct CardButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.strong).padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: Space.touch).foregroundStyle(Color.lavender)
            .background(Color.card.opacity(configuration.isPressed ? 0.6 : 1), in: .rect(cornerRadius: 16))
            .modifier(Pressed(isPressed: configuration.isPressed))
    }
}

struct NextUpCard: View {
    @Environment(AppStore.self) private var store
    var next: NextUp
    var day: DayRecord
    var open: (MealSlot) -> Void
    var present: (TodayView.Sheet) -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var checking = false
    @State private var step: CardStep?
    /// The card that has been on screen long enough to be meant. Nil until the first one is.
    @State private var settledKey: String?

    @Environment(\.accessibilityReduceMotion) private var still
    private var text: NextUpText { NextUpText(next, day: day, schedule: store.schedule) }

    private var mealSlot: MealSlot? {
        if case .meal(let s) = next { s } else { nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // A new card for each new thing to do; ticking one ingredient keeps the card where it is.
            ZStack { card.id(next.key).transition(.card(still: still)) }
                // The next card's button lands under the same finger, so the second half of a double tap must not press it.
                .allowsHitTesting(settledKey == nil || settledKey == next.key)
            if let step, step.canUndo(in: store.day(step.day)) { undoRow(step).transition(.opacity) }
        }
        .animation(still ? .default : Motion.pop, value: next)
        .animation(.default, value: step)
        .task(id: next.key) {
            if settledKey != nil {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
            }
            settledKey = next.key
        }
        .task(id: step?.id) {
            guard step != nil, !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            step = nil
        }
    }

    private func undoRow(_ s: CardStep) -> some View {
        HStack {
            Text(s.text).foregroundStyle(Color.muted)
            Spacer()
            Button("Undo") {
                store.edit(s.day) { s.undo(in: &$0) }
                step = nil
            }
            .fontWeight(.semibold).foregroundStyle(Color.lavender).frame(minWidth: Space.touch, minHeight: Space.touch).contentShape(.rect)
            .accessibilityLabel("Undo, \(s.text)")
        }
        .padding(.horizontal, 16)
    }

    private func log(_ slot: MealSlot, _ change: (inout DayRecord) -> Void) {
        let old = store.day(day.day)
        store.edit(day.day, change)
        noted(CardStep(meal: slot, from: old, to: store.day(day.day)))
    }

    private func set(_ status: ActivityStatus, _ a: PlannedActivity) {
        let old = store.day(day.day)
        store.edit(day.day) { $0.setStatus(status, activity: a.id) }
        noted(CardStep(activity: a.id, from: old, to: store.day(day.day)))
    }

    private func noted(_ s: CardStep?) {
        step = s
        if let s { AccessibilityNotification.Announcement("\(s.text). Undo is below the card.").post() }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: text.symbol)
                    .font(.title2)
                    .frame(width: 48, height: 48)
                    .foregroundStyle(Color.lavender)
                    .background(Color.card, in: .circle)
                VStack(alignment: .leading, spacing: 0) {
                    Text(isLater ? "Coming up" : "Next up").font(.small.weight(.semibold)).foregroundStyle(Color.lavender)
                    Text(text.title).font(.hero)
                    if mealSlot == nil { Text(text.detail).foregroundStyle(Color.muted) }
                }
                if next == .allDone, !NextUpEngine.isEmpty(day), !textSize.isAccessibilitySize {
                    Spacer(minLength: 0)
                    Image("Buddy").resizable().scaledToFit().frame(height: 96).accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)

            if let slot = mealSlot, let meal = day.meal(slot) {
                IngredientList(day: day.day, meal: meal)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.card, in: .rect(cornerRadius: 16))
            }
            if case .activity(let a, _) = next, a.kind == .strength, store.shortSleep {
                Label("You slept under 6 hours. A lighter session is fine today.", systemImage: "bed.double.fill")
                    .font(.small).foregroundStyle(Color.muted)
            }
            actions
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var isLater: Bool {
        switch next {
        case .upcomingMeal, .upcomingActivity: true
        default: false
        }
    }

    @ViewBuilder private var actions: some View {
        switch next {
        case .weighIn: buttons(checking ? "Checking Apple Health" : "I weighed in", action: weighedIn).disabled(checking)
        case .measure: buttons("Add measurements") { present(.measure) }
        case .meal(let slot):
            buttons("Ate all of it", skip: { log(slot) { $0.update(slot) { $0.skipped = true } } }) { log(slot) { $0.eatAll(slot) } }
        case .activity(let a, _):
            VStack(spacing: 8) {
                if a.kind == .strength, a.workout?.tonalID == nil, TonalService.shared.isConnected {
                    Button("Build this workout on Tonal") { present(.build) }.buttonStyle(CardButton()).frame(maxWidth: .infinity, alignment: .leading)
                }
                buttons("Done", skip: { set(.skipped, a) }) { set(.done, a) }
            }
        case .planNextWeek: buttons("Plan next week") { Router.shared.open(kind: Reminder.Kind.planWeek.rawValue) }
        case .closeDay: buttons("Close out today") { present(.closeOut) }
        case .upcomingMeal(let slot, _):
            Button("Already ate it") { open(slot) }.buttonStyle(CardButton())
        case .upcomingActivity(let a, _):
            HStack(spacing: 8) {
                Button("Done early") { set(.done, a) }.buttonStyle(CardButton())
                if a.kind == .strength, a.workout?.tonalID == nil, TonalService.shared.isConnected {
                    Button("Build on Tonal") { present(.build) }.buttonStyle(CardButton())
                }
            }
        case .emptyPlan:
            HStack(spacing: 8) {
                Button("Add a meal") { Router.shared.tab = .meals }.buttonStyle(FilledButton())
                Button("Add a workout") { present(.day) }.buttonStyle(CardButton())
            }
        case .allDone: EmptyView()
        }
    }

    /// The scale's reading may be in Apple Health already, and then the card goes away by itself. Otherwise asks for the weight.
    private func weighedIn() {
        checking = true
        Task {
            await store.readHealth()
            checking = false
            if store.context(for: store.today).lastWeighIn == nil { present(.weigh) }
        }
    }

    private func buttons(_ title: String, skip: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button(title, action: action).buttonStyle(FilledButton())
            Menu {
                Button("Later today", systemImage: "clock") { store.pushBack(next) }
                if let skip { Button("Skip it", systemImage: "minus.circle", action: skip) }
            } label: {
                Image(systemName: "ellipsis").font(.strong).frame(width: Space.touch, height: Space.touch)
                    .foregroundStyle(Color.lavender).background(Color.card, in: .rect(cornerRadius: 16))
            }
            .accessibilityLabel("Later or skip")
        }
    }
}

struct CloseOutSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var day: DayKey
    @State private var water: Double?
    @State private var stress: String?
    @State private var feeling: String?
    @State private var slots: Set<MealSlot> = []
    @State private var activities: Set<UUID> = []

    private var record: DayRecord { store.day(day) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Rows stay after they're ticked, so a slip can be put right here.
                    let open = record.meals.filter { slots.contains($0.slot) }
                    let undone = record.activities.filter { activities.contains($0.id) }
                    if open.isEmpty, undone.isEmpty, !NextUpEngine.isEmpty(record) {
                        Text("Everything is logged.").foregroundStyle(Color.muted)
                    }
                    ForEach(open) { meal in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 16) {
                                SectionTitle(meal.title ?? meal.slot.name)
                                Spacer()
                                Button(meal.skipped ? "Not skipped" : "Skipped") { store.edit(day) { $0.update(meal.slot) { $0.skipped.toggle() } } }.frame(minHeight: Space.touch)
                                if !meal.isSettled { Button("Ate all") { store.edit(day) { $0.eatAll(meal.slot) } }.fontWeight(.semibold).frame(minHeight: Space.touch) }
                            }
                            Card { IngredientList(day: day, meal: meal) }.opacity(meal.skipped ? 0.5 : 1)
                        }
                    }
                    if !undone.isEmpty {
                        Card {
                            VStack(spacing: 0) {
                                ForEach(undone) { ActivityRow(day: day, activity: $0, start: store.schedule.start(of: $0)) }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(day == store.today ? "How was today?" : "How was this day?")
                    Card {
                        VStack(alignment: .leading, spacing: 16) {
                            picks("Feeling", ["Rough", "Okay", "Good", "Great"], $feeling)
                            picks("Stress", ["Low", "Medium", "High"], $stress)
                            HStack {
                                Text("Water")
                                Spacer()
                                Stepper(water.map { "\($0.formatted()) L" } ?? "Not set", value: Binding(get: { water ?? 0 }, set: { water = $0 }), in: 0...6, step: 0.5).fixedSize()
                            }
                        }
                    }
                    }
                }
                .padding(Space.edge)
            }
            .background(Color.canvas)
            .safeAreaInset(edge: .bottom) {
                Button("Close the day") {
                    store.edit(day) { d in
                        d.checkIn = CheckIn(waterLiters: water, sleep: d.checkIn?.sleep, stress: stress, feeling: feeling)
                        d.closed = true
                    }
                    dismiss()
                }
                .buttonStyle(FilledButton()).padding(Space.edge).background(Color.canvas)
            }
            .navigationTitle(day == store.today ? "Close out today" : day.long)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear {
            (water, stress, feeling) = (record.checkIn?.waterLiters, record.checkIn?.stress, record.checkIn?.feeling)
            slots.formUnion(record.meals.filter { !$0.isSettled }.map(\.slot))
            activities.formUnion(record.activities.filter { $0.status == .planned }.map(\.id))
        }
    }

    private func picks(_ title: String, _ options: [String], _ value: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            Picker(title, selection: value) {
                ForEach(options, id: \.self) { Text($0).tag(Optional($0)) }
            }
            .pickerStyle(.segmented)
        }
    }
}
