import LilacCore
import SwiftUI

struct WeekView: View {
    @ScaledMetric(relativeTo: .title3) private var dayWidth = 40.0
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(AppStore.self) private var store
    @State private var router = Router.shared
    @State private var start = DayKey(.now).weekStart
    @State private var editing: DayKey?
    @State private var building = false
    @State private var shopping = false
    @State private var library = false
    @State private var planning = false
    @State private var sharing: ShareSubject?

    private var records: [DayRecord] { start.week.map(store.day) }
    private var toBuild: [DayRecord] {
        records.filter { d in d.day >= store.today && d.activities.contains { $0.kind == .strength && $0.status == .planned && $0.workout?.tonalID == nil } }
    }
    private var unbuilt: Int { toBuild.flatMap(\.activities).count { $0.kind == .strength && $0.status == .planned && $0.workout?.tonalID == nil } }
    private var reviewed: Bool { store.plannedWeeks.contains(start) }
    /// Nobody has planned anything yet, so these aren't rest days.
    private var isEmpty: Bool { !reviewed && records.allSatisfy(NextUpEngine.isEmpty) }
    private var isPast: Bool { start < store.today.weekStart }
    /// The days "Plan my week" would cover: next week's when this one is nearly over.
    private var planDays: [DayKey] { WeekPlanner.days(for: start, today: store.today, minute: store.minute) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack {
                        Button { start = start.adding(-7) } label: { Image(systemName: "chevron.left").frame(width: Space.touch, height: Space.touch) }.accessibilityLabel("Previous week")
                        Spacer()
                        VStack(spacing: 0) {
                            Text("\(start.brief) to \(start.adding(6).brief)").font(.hero).lineLimit(textSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.6)
                            Text(reviewed ? "Planned" : isPast ? "Past week" : isEmpty ? "Nothing planned yet" : "Your usual week, not checked yet").font(.small).foregroundStyle(Color.muted)
                        }
                        .multilineTextAlignment(.center)
                        Spacer()
                        Button { start = start.adding(7) } label: { Image(systemName: "chevron.right").frame(width: Space.touch, height: Space.touch) }.accessibilityLabel("Next week")
                            .disabled(start > store.today.weekStart)
                    }
                    Card {
                        VStack(spacing: 0) {
                            ForEach(records) { d in
                                Button { editing = d.day } label: { row(d) }.buttonStyle(PopButton())
                                if d.day != records.last?.day { Divider().opacity(d.day == store.today || d.day.adding(1) == store.today ? 0 : 1) }
                            }
                        }
                    }
                    if !isPast { footer }
                    if ShareStats.hasWeek(records, today: store.today) {
                        Button("Share your week", systemImage: "square.and.arrow.up") { sharing = .week(start) }.font(.strong).frame(minHeight: Space.touch)
                    }
                }
                .padding(Space.edge)
            }
            .background(Color.canvas)
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(start == store.today.weekStart ? "This week" : start == store.today.weekStart.adding(7) ? "Next week" : "Week")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { NavigationLink { UsualsView() } label: { Label("Your usuals", systemImage: "repeat") } } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Saved workouts", systemImage: "dumbbell") { library = true } }
                ToolbarItem(placement: .topBarTrailing) { Button("Shopping list", systemImage: "cart") { shopping = true }.disabled(isPast) }
            }
            .sheet(item: $sharing) { ShareCardView(subject: $0) }
            .sheet(isPresented: $library) { WorkoutLibraryView() }
            .sheet(isPresented: $shopping) { ShoppingListView(days: records.filter { $0.day >= store.today }).id(start) }
            .sheet(item: $editing) { EditDayView(day: $0) }
            .sheet(isPresented: $building) { BuildWorkoutsView(days: toBuild.map(\.day)) }
            .sheet(isPresented: $planning) { PlanWeekView(week: start) }
        }
        .onAppear(perform: jump)
        .onChange(of: router.planNextWeek) { jump() }
        .onChange(of: store.today) { old, new in if start == old.weekStart { start = new.weekStart } }
    }

    private func jump() {
        guard router.planNextWeek else { return }
        router.planNextWeek = false
        start = store.today.weekStart.adding(7)
    }

    @ViewBuilder private var footer: some View {
        if isEmpty {
            planButton.buttonStyle(FilledButton())
            Text("Lilac drafts sessions, walks and meals for you to check. Or tap a day to add things yourself.").font(.small).foregroundStyle(Color.muted)
        } else if !reviewed {
            Button("Looks good") {
                store.confirmWeek(start)
                if unbuilt > 0, TonalService.shared.isConnected { building = true }
            }
            .buttonStyle(FilledButton())
            planButton.buttonStyle(SoftButton())
            Text("Tap a day to change its workouts or meals.").font(.small).foregroundStyle(Color.muted)
        } else {
            if unbuilt > 0, TonalService.shared.isConnected {
                Button("Review and send \(unbuilt) workout\(unbuilt == 1 ? "" : "s")") { building = true }.buttonStyle(SoftButton())
            }
            planButton.font(.strong).frame(minHeight: Space.touch)
        }
    }

    private var planButton: some View {
        Button(planDays.first?.weekStart == start ? "Plan my week" : "Plan next week", systemImage: "wand.and.stars") {
            // Show the week that is being planned, so it's on screen when the plan is accepted.
            start = planDays.first?.weekStart ?? start
            planning = true
        }
    }

    /// Meals that differ from the usual week, so a changed day stands out.
    private func changedMeals(_ d: DayRecord) -> [String] {
        // A planned day is new all over, so its total says more.
        if let auto = d.autoMeals, auto.count > 2, auto.allSatisfy({ m in d.meal(m.slot)?.samePlan(as: m) == true }) { return ["\(kcal(d.planned.kcal)) of meals"] }
        let changed = d.meals.filter { m in
            !m.samePlan(as: store.usualWeek.meals.first { $0.slot == m.slot } ?? Meal(slot: m.slot, items: []))
        }
        let unnamed = changed.filter { $0.title == nil && !$0.items.isEmpty }
        let named = changed.compactMap { m in m.title ?? (m.items.isEmpty ? "No \(m.slot.name.lowercased())" : nil) }
        // Listing three or four slots says nothing more than this does.
        if unnamed.count > 2 { return named + ["Different meals"] }
        return named + unnamed.map { "Different \($0.slot.name.lowercased())" }
    }

    private func row(_ d: DayRecord) -> some View {
        // Next to the date, very large text would have to break inside words.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
        return HStack(spacing: 16) {
            layout {
                VStack(spacing: 0) {
                    Text(d.day.weekday.short).font(.small).lineLimit(1).foregroundStyle(d.day == store.today ? Color.ink : Color.muted)
                    Text("\(d.day.day)").font(.heading).fontWeight(d.day == store.today ? .bold : .semibold).foregroundStyle(Color.ink)
                }
                .fixedSize().frame(width: textSize.isAccessibilitySize ? nil : dayWidth)
                VStack(alignment: .leading, spacing: 8) {
                    if d.activities.isEmpty { Text(isEmpty ? "Nothing planned" : "Rest day").foregroundStyle(Color.muted) }
                    ForEach(d.activities) { a in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: a.status == .done ? "checkmark.circle.fill" : a.kind.symbol).font(.small).frame(width: dayWidth / 2).foregroundStyle(a.status == .done ? Color.lavender : Color.muted)
                            planned(a)
                            if a.workout?.tonalID != nil { Image(systemName: "checkmark.icloud").font(.small).foregroundStyle(Color.muted).accessibilityLabel("On Tonal") }
                        }
                    }
                    let named = changedMeals(d)
                    if !named.isEmpty { Text(named.joined(separator: ", ")).font(.small).foregroundStyle(Color.muted).lineLimit(1) }
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.small).foregroundStyle(Color.muted)
        }
        .padding(.vertical, 8)
        // Today reaches a little past the text, so it reads as the row to look at. Neutral, because lavender means a tap or a tick.
        .background { if d.day == store.today { RoundedRectangle(cornerRadius: 12).fill(Color.canvas).padding(.horizontal, -8) } }
        .contentShape(.rect)
    }

    /// The minutes follow the name like words in a sentence, so a long name wraps instead of being squeezed beside them.
    @ViewBuilder private func planned(_ a: PlannedActivity) -> some View {
        let name = Text(a.title).strikethrough(a.status == .skipped)
        let minutes = Text("\(a.minutes)\u{00A0}min").font(.small).foregroundStyle(Color.muted)
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) { name; minutes }
        } else {
            Text("\(name)  \(minutes)")
        }
    }
}

struct EditDayView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var day: DayKey
    @State private var editing: PlannedActivity?
    @State private var sending: PlannedActivity?
    @State private var connecting = false
    @State private var creating = false

    private var record: DayRecord { store.day(day) }

    var body: some View {
        NavigationStack {
            CardList {
                ForEach(record.activities) { a in
                    ActivityEditor(activity: a, usual: store.schedule.start(of: a), move: { to in move(a, to: to) }, day: day) { new in
                        store.edit(day) { d in
                            guard let i = d.activities.firstIndex(where: { $0.id == a.id }) else { return }
                            d.activities[i] = d.activities[i].changed(to: new)
                        }
                    } setStatus: { s in
                        store.edit(day) { $0.setStatus(s, activity: a.id) }
                    } remove: {
                        store.edit(day) { $0.remove(activity: a.id) }
                    } editWorkout: {
                        editing = a
                    } send: {
                        if TonalService.shared.isConnected { sending = a } else { connecting = true }
                    }
                }
                Section {
                    Menu {
                        ForEach([ActivityKind.strength, .walk, .run, .bike, .swim], content: addButton)
                        if !store.savedWorkouts.isEmpty {
                            Menu("Saved workout", systemImage: "bookmark") {
                                ForEach(store.savedWorkouts) { w in
                                    Button(w.name) {
                                        var a = PlannedActivity(kind: .strength, minutes: w.minutes)
                                        a.apply(WorkoutEdit(w))
                                        store.edit(day) { $0.activities.append(a) }
                                    }
                                }
                            }
                        }
                        Menu("More", systemImage: "ellipsis") {
                            ForEach([ActivityKind.hike, .row, .elliptical, .stairs, .hiit, .dance, .yoga, .pilates, .stretch, .other], content: addButton)
                        }
                    } label: { Label("Add an activity", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                    if day >= store.today { Button("Create a Tonal workout", systemImage: "wand.and.stars") { creating = true } }
                } footer: { if record.activities.isEmpty { Text("Nothing planned, so this is a rest day.") } }
                Section("Meals") {
                    ForEach(record.meals) { m in
                        NavigationLink { DayMealsView(day: day) } label: {
                            LabeledContent(m.title ?? m.slot.name, value: m.items.isEmpty ? "Nothing planned" : kcal(m.planned.kcal))
                        }
                    }
                    LabeledContent("Planned", value: kcal(record.planned.kcal)).fontWeight(.semibold)
                }
                Section {
                    Button("Make these my usual \(day.weekday.name) activities") {
                        var week = store.usualWeek
                        week.days.removeAll { $0.weekday == day.weekday }
                        week.days.append(ActivityTemplate(weekday: day.weekday, activities: record.activities.map { $0.freshCopy() }))
                        store.setUsualWeek(week)
                        dismiss()
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle(day.long).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $sending) { BuildWorkoutsView(days: [day], only: $0.id) }
            .sheet(isPresented: $connecting) { SignInSheet(service: .tonal) }
            .fullScreenCover(isPresented: $creating) { WorkoutCreatorView(day: day) }
            .sheet(item: $editing) { a in
                WorkoutEditorView(edit: WorkoutEdit(name: a.name ?? "", target: a.target, minutes: a.minutes, exercises: a.workout?.exercises ?? []),
                                  day: day, isOnTonal: a.isOnTonal) { edit in
                    store.edit(day) { d in
                        guard let i = d.activities.firstIndex(where: { $0.id == a.id }) else { return }
                        d.activities[i].apply(edit)
                    }
                }
            }
        }
    }

    private func addButton(_ k: ActivityKind) -> some View {
        Button(k.name, systemImage: k.symbol) {
            store.edit(day) {
                $0.activities.append(PlannedActivity(kind: k, focus: k == .strength ? .fullBody : nil, minutes: k == .strength ? 40 : 30))
            }
        }
    }

    private func move(_ a: PlannedActivity, to: DayKey) {
        store.edit(to) { $0.activities.append(a) }
        store.edit(day) { $0.remove(activity: a.id) }
    }
}

private struct ActivityEditor: View {
    @Environment(AppStore.self) private var store
    var activity: PlannedActivity
    var usual: Int
    var move: (DayKey) -> Void
    var day: DayKey
    var change: (PlannedActivity) -> Void
    var setStatus: (ActivityStatus) -> Void
    var remove: () -> Void
    @State private var sharing: ShareSubject?
    var editWorkout: () -> Void
    var send: () -> Void
    @State private var choosing: SavedWorkout?
    @State private var goingBack = false
    @State private var removing = false

    private var isUnsettled: Bool { activity.isUnsettled }
    private var isHandMade: Bool { activity.workout?.custom == true }
    private var canPrepare: Bool { activity.kind == .strength && activity.status == .planned && day >= DayKey(.now) && !isUnsettled }

    /// Nil when there is nothing to send. Without a Tonal, only a workout that exists is worth connecting for.
    private var sendTitle: String? {
        _ = store.connectionsVersion
        guard activity.kind == .strength, activity.workout?.tonalID == nil, canPrepare || isUnsettled else { return nil }
        guard TonalService.shared.isConnected else { return activity.workout == nil ? nil : "Connect Tonal to send this" }
        return isUnsettled ? "Send to Tonal again" : activity.workout == nil ? "Draft and send to Tonal" : "Send to Tonal"
    }

    private var lost: String {
        "The workout you made is taken off this day." + (activity.isOnTonal ? " The copy on your Tonal stays there." : "")
    }

    /// Nil when it was only planned, and adding it again takes two taps.
    private var removalLoses: String? {
        if activity.status == .done {
            let synced = activity.completion.map { $0.source != .manual } ?? false
            return synced ? "It's taken off this day, and its recording won't come back to Lilac." : "What you logged is taken off this day."
        }
        return isHandMade ? lost : nil
    }

    private func use(_ w: SavedWorkout) {
        var a = activity
        a.apply(WorkoutEdit(w))
        change(a)
    }

    var body: some View {
        Section {
            if isUnsettled { Text("Tonal never confirmed this workout. Send it again before changing it.").font(.small).foregroundStyle(Color.muted) }
            if activity.kind == .strength {
                if isHandMade {
                    LabeledContent("Workout", value: activity.title)
                } else {
                    TargetRows(target: bind(\.target)).disabled(isUnsettled)
                }
            } else {
                Picker("Activity", selection: bind(\.kind)) { ForEach(ActivityKind.allCases.filter { $0 != .strength }) { Text($0.name).tag($0) } }
                if activity.kind == .other {
                    TextField("Name, such as Tennis", text: Binding(get: { activity.name ?? "" }, set: { t in
                        var a = activity
                        a.name = t.isEmpty ? nil : String(t.prefix(40))
                        change(a)
                    }))
                    .accessibilityLabel("Activity name")
                }
            }
            if day <= DayKey(.now) {
                Picker("Status", selection: Binding(get: { activity.status }, set: setStatus)) {
                    Text(day < DayKey(.now) ? "Not done" : "Planned").tag(ActivityStatus.planned)
                    Text("Done").tag(ActivityStatus.done)
                    Text("Skipped").tag(ActivityStatus.skipped)
                }
            }
            if activity.status == .done {
                Button("Share", systemImage: "square.and.arrow.up") { sharing = .activity(activity, day) }.sheet(item: $sharing) { ShareCardView(subject: $0) }
            }
            Stepper("\(activity.minutes) minutes", value: bind(\.minutes), in: 10...180, step: 5).disabled(isUnsettled)
            MinutePicker(title: "Starts", minute: Binding(get: { usual }, set: { var a = activity; a.startMinute = $0; change(a) }))
            if let w = activity.workout {
                DisclosureGroup(w.tonalID == nil ? "Draft workout" : "On your Tonal") {
                    let groups = w.exercises.groupNames
                    ForEach(w.exercises) { ExerciseLine(pick: $0, group: groups[$0.id]) }
                }
            }
            if canPrepare {
                Button(activity.workout == nil ? "Build a workout" : "Edit workout", action: editWorkout)
                if !store.savedWorkouts.isEmpty {
                    Menu {
                        ForEach(store.savedWorkouts) { w in
                            Button(w.name) { if isHandMade { choosing = w } else { use(w) } }
                        }
                    } label: { Text("Use a saved workout").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                        .confirmationDialog("Replace \(activity.title)?", isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }),
                                            titleVisibility: .visible, presenting: choosing) { w in
                            Button("Use \(w.name)", role: .destructive) { use(w) }
                        } message: { _ in Text(lost) }
                }
                if isHandMade {
                    Button("Go back to an automatic workout") { goingBack = true }
                        .confirmationDialog("Remove \(activity.title)?", isPresented: $goingBack, titleVisibility: .visible) {
                            Button("Use an automatic workout", role: .destructive) {
                                var a = activity
                                (a.workout, a.name) = (nil, nil)
                                change(a)
                            }
                        } message: { Text(lost) }
                }
            }
            if let sendTitle { Button(sendTitle, action: send) }
            HStack {
                Menu("Move to") {
                    ForEach(day.week.filter { $0 != day && ($0 >= DayKey(.now) || day < DayKey(.now)) }) { d in Button(d.long) { move(d) } }
                }
                Spacer()
                Button("Remove", role: .destructive) { if removalLoses == nil { remove() } else { removing = true } }
                    .confirmationDialog("Remove \(activity.title)?", isPresented: $removing, titleVisibility: .visible) {
                        Button("Remove", role: .destructive, action: remove)
                    } message: { Text(removalLoses ?? "") }
            }
            .buttonStyle(.borderless)
        } header: { Label(activity.kind == .other ? activity.title : activity.kind.name, systemImage: activity.kind.symbol) }
    }

    private func bind<V>(_ path: WritableKeyPath<PlannedActivity, V>) -> Binding<V> {
        Binding(get: { activity[keyPath: path] }, set: { var a = activity; a[keyPath: path] = $0; change(a) })
    }
}

/// Everything the rest of the week's meals need. Ticks stay on this phone until that week ends.
struct ShoppingListView: View {
    @Environment(\.dismiss) private var dismiss
    var days: [DayRecord]
    /// What was ticked and how much of it, so needing more later brings it back.
    @State private var have: [String: Double]

    /// One entry per week.
    private static let key = "shopping.have"
    private static var saved: [String: [String: Double]] { UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Double]] ?? [:] }
    private let week: String

    init(days: [DayRecord]) {
        self.days = days
        week = days.first?.day.weekStart.description ?? ""
        _have = State(initialValue: Self.saved[week] ?? [:])
    }

    private var items: [ShoppingItem] { ShoppingItem.list(for: days) }
    private var needed: [ShoppingItem] { items.filter { !has($0) } }
    private func has(_ i: ShoppingItem) -> Bool { have[i.id].map { i.quantity <= $0 } ?? false }
    private func toggle(_ i: ShoppingItem) {
        have[i.id] = has(i) ? nil : i.quantity
        // ISO dates sort by time, so this drops the weeks that are over.
        let now = DayKey(.now).weekStart.description
        var all = Self.saved.filter { $0.key >= now }
        all[week] = have
        UserDefaults.standard.set(all, forKey: Self.key)
    }

    var body: some View {
        NavigationStack {
            CardList {
                if items.isEmpty { Text("No meals are planned for the rest of this week.").foregroundStyle(Color.muted) }
                Section {
                    ForEach(items) { i in
                        Button { toggle(i) } label: {
                            HStack(spacing: 8) {
                                CheckMark(on: has(i))
                                Text(i.name).strikethrough(has(i))
                                Spacer()
                                Text(i.amount).foregroundStyle(Color.muted).monospacedDigit()
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(has(i) ? "Have it" : "Needed")
                    }
                } footer: { if !items.isEmpty { Text("For one person, \(days.first?.day.brief ?? "") to \(days.last?.day.brief ?? ""). Tick what you already have, then share the rest.") } }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle("Shopping list").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: needed.map { "\($0.name), \($0.amount)" }.joined(separator: "\n")).disabled(needed.isEmpty)
                }
            }
        }
    }
}
