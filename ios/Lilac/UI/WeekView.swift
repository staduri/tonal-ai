import LilacCore
import SwiftUI

struct WeekView: View {
    @ScaledMetric(relativeTo: .title3) private var dayWidth = 40.0
    @Environment(AppStore.self) private var store
    @State private var router = Router.shared
    @State private var start = DayKey(.now).weekStart
    @State private var editing: DayKey?
    @State private var building = false
    @State private var shopping = false

    private var records: [DayRecord] { start.week.map(store.day) }
    private var toBuild: [DayRecord] {
        records.filter { d in d.day >= store.today && d.activities.contains { $0.kind == .strength && $0.status == .planned && $0.workout?.tonalID == nil } }
    }
    private var unbuilt: Int { toBuild.flatMap(\.activities).count { $0.kind == .strength && $0.status == .planned && $0.workout?.tonalID == nil } }
    private var reviewed: Bool { store.plannedWeeks.contains(start) }
    /// Nobody has planned anything yet, so these aren't rest days.
    private var isEmpty: Bool { !reviewed && records.allSatisfy(NextUpEngine.isEmpty) }
    private var isPast: Bool { start < store.today.weekStart }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Button { start = start.adding(-7) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Previous week")
                        Spacer()
                        VStack(spacing: 2) {
                            Text("\(start.brief) to \(start.adding(6).brief)").font(.headline)
                            Text(reviewed ? "Planned" : isPast ? "Past week" : isEmpty ? "Nothing planned yet" : "Your usual week, not checked yet").font(.footnote).foregroundStyle(Color.muted)
                        }
                        Spacer()
                        Button { start = start.adding(7) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("Next week")
                            .disabled(start > store.today.weekStart)
                    }
                    Card {
                        VStack(spacing: 0) {
                            ForEach(records) { d in
                                Button { editing = d.day } label: { row(d) }.buttonStyle(.plain)
                                if d.day != records.last?.day { Divider() }
                            }
                        }
                    }
                    if !isPast { footer }
                }
                .padding(.horizontal, Space.edge)
                .padding(.bottom, 32)
            }
            .background(Color.canvas)
            .navigationTitle(start == store.today.weekStart ? "This week" : start == store.today.weekStart.adding(7) ? "Next week" : "Week")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { NavigationLink { UsualsView() } label: { Label("Your usuals", systemImage: "repeat") } } }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Shopping list", systemImage: "cart") { shopping = true }.disabled(isPast) } }
            .sheet(isPresented: $shopping) { ShoppingListView(days: records.filter { $0.day >= store.today }) }
            .sheet(item: $editing) { EditDayView(day: $0) }
            .sheet(isPresented: $building) { BuildWorkoutsView(days: toBuild.map(\.day)) }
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
            Text("Tap a day to add workouts, cardio, walks or meals. Then make it your usual, and it fills in every week.").font(.footnote).foregroundStyle(Color.muted)
        } else if !reviewed {
            Button("Looks good") {
                store.confirmWeek(start)
                if unbuilt > 0, TonalService.shared.isConnected { building = true }
            }
            .buttonStyle(FilledButton())
            Text("Tap a day to change its workouts or meals.").font(.footnote).foregroundStyle(Color.muted)
        } else if unbuilt > 0 {
            if TonalService.shared.isConnected {
                Button("Build \(unbuilt) Tonal workout\(unbuilt == 1 ? "" : "s")") { building = true }.buttonStyle(SoftButton())
            }
        }
    }

    /// Meals that differ from the usual week, so a changed day stands out.
    private func changedMeals(_ d: DayRecord) -> [String] {
        d.meals.compactMap { m in
            let usual = store.usualWeek.meals.first { $0.slot == m.slot } ?? Meal(slot: m.slot, items: [])
            guard !m.samePlan(as: usual) else { return nil }
            return m.title ?? (m.items.isEmpty ? "No \(m.slot.name.lowercased())" : "Own \(m.slot.name.lowercased())")
        }
    }

    private func row(_ d: DayRecord) -> some View {
        HStack(spacing: 14) {
            VStack(spacing: 0) {
                Text(d.day.weekday.short).font(.footnote).lineLimit(1).foregroundStyle(d.day == store.today ? Color.lavender : Color.muted)
                Text("\(d.day.day)").font(.title3.weight(.semibold)).fontDesign(.rounded).foregroundStyle(d.day == store.today ? Color.lavender : Color.ink)
            }
            .fixedSize().frame(width: dayWidth)
            VStack(alignment: .leading, spacing: 4) {
                if d.activities.isEmpty { Text(isEmpty ? "Nothing planned" : "Rest day").foregroundStyle(Color.muted) }
                ForEach(d.activities) { a in
                    HStack(spacing: 6) {
                        Image(systemName: a.status == .done ? "checkmark.circle.fill" : a.kind.symbol).font(.footnote).frame(width: dayWidth / 2).foregroundStyle(Color.lavender)
                        Text(a.title).strikethrough(a.status == .skipped)
                        Text("\(a.minutes) min").font(.footnote).foregroundStyle(Color.muted)
                        if a.workout?.tonalID != nil { Image(systemName: "checkmark.icloud").font(.caption).foregroundStyle(Color.muted).accessibilityLabel("On Tonal") }
                    }
                }
                let named = changedMeals(d)
                if !named.isEmpty { Text(named.joined(separator: ", ")).font(.footnote).foregroundStyle(Color.muted).lineLimit(1) }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.muted)
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}

struct EditDayView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var day: DayKey

    private var record: DayRecord { store.day(day) }

    var body: some View {
        NavigationStack {
            List {
                ForEach(record.activities) { a in
                    ActivityEditor(activity: a, usual: store.schedule.start(of: a), move: { to in move(a, to: to) }, day: day) { new in
                        store.edit(day) { d in
                            guard let i = d.activities.firstIndex(where: { $0.id == a.id }) else { return }
                            // A new focus or length needs a new Tonal workout.
                            var new = new
                            if new.focus != a.focus || new.kind != a.kind || new.minutes != a.minutes { new.workout = nil }
                            d.activities[i] = new
                        }
                    } setStatus: { s in
                        store.edit(day) { $0.setStatus(s, activity: a.id) }
                    } remove: {
                        store.edit(day) { $0.remove(activity: a.id) }
                    }
                }
                Section {
                    Menu {
                        ForEach(ActivityKind.allCases) { k in
                            Button(k.name, systemImage: k.symbol) {
                                store.edit(day) {
                                    $0.activities.append(PlannedActivity(kind: k, focus: k == .strength ? .fullBody : nil, minutes: k == .strength ? 40 : 30))
                                }
                            }
                        }
                    } label: { Label("Add an activity", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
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
        }
    }

    private func move(_ a: PlannedActivity, to: DayKey) {
        store.edit(to) { $0.activities.append(a) }
        store.edit(day) { $0.remove(activity: a.id) }
    }
}

private struct ActivityEditor: View {
    var activity: PlannedActivity
    var usual: Int
    var move: (DayKey) -> Void
    var day: DayKey
    var change: (PlannedActivity) -> Void
    var setStatus: (ActivityStatus) -> Void
    var remove: () -> Void
    @State private var sharing: ShareSubject?

    /// Waiting to hear whether Tonal made it: changing the plan now could leave two workouts there.
    private var isUnsettled: Bool { activity.workout?.sending == true }

    var body: some View {
        Section {
            if isUnsettled { Text("Tonal never confirmed this workout. Send it again from the week before changing it.").font(.footnote).foregroundStyle(Color.muted) }
            if activity.kind == .strength {
                Picker("Focus", selection: bind(\.focus)) { ForEach(Focus.allCases) { Text($0.name).tag(Optional($0)) } }.disabled(isUnsettled)
            } else if activity.kind.isCardio {
                Picker("Cardio", selection: bind(\.kind)) { ForEach([ActivityKind.run, .bike, .swim]) { Text($0.name).tag($0) } }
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
                    ForEach(w.exercises) { ExerciseLine(pick: $0) }
                }
            }
            HStack {
                Menu("Move to") {
                    ForEach(day.week.filter { $0 != day && ($0 >= DayKey(.now) || day < DayKey(.now)) }) { d in Button(d.long) { move(d) } }
                }
                Spacer()
                Button("Remove", role: .destructive, action: remove)
            }
            .buttonStyle(.borderless)
        } header: { Label(activity.kind.name, systemImage: activity.kind.symbol) }
    }

    private func bind<V>(_ path: WritableKeyPath<PlannedActivity, V>) -> Binding<V> {
        Binding(get: { activity[keyPath: path] }, set: { var a = activity; a[keyPath: path] = $0; change(a) })
    }
}

struct ExerciseLine: View {
    var pick: ExercisePick
    var body: some View {
        LabeledContent {
            Text(pick.countReps ? "\(pick.sets) × \(pick.amount)" : "\(pick.sets) × \(pick.amount) s").monospacedDigit()
        } label: {
            Text(pick.name)
            Text(pick.muscles.prefix(3).joined(separator: ", "))
        }
    }
}

/// Drafts every open Tonal session, shows them together, and sends them only on the user's tap.
struct BuildWorkoutsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var days: [DayKey]

    private struct Job: Identifiable {
        var day: DayKey
        var activity: PlannedActivity
        var draft: TonalDraft?
        var light = false
        var problem: String?
        var id: UUID { activity.id }
    }

    @State private var jobs: [Job] = []
    @State private var movements: [TonalMovement] = []
    @State private var status: String? = "Loading Tonal's movements"
    @State private var problem: String?
    @State private var note: String?
    /// Leaving mid-send and coming back could send the same workout twice.
    @State private var isSending = false

    private var ready: Int { jobs.count { $0.draft != nil && $0.draft?.tonalID == nil } }

    var body: some View {
        NavigationStack {
            List {
                if let status { HStack { Text(status); Spacer(); ProgressView() } }
                if let problem {
                    Text(problem)
                    Button("Try again") { Task { await prepare() } }
                }
                if let note { Text(note).font(.footnote).foregroundStyle(Color.muted) }
                ForEach($jobs) { $job in
                    Section {
                        if let draft = job.draft {
                            ForEach(draft.exercises) { e in
                                ExerciseLine(pick: e).swipeActions {
                                    if draft.sending != true, draft.tonalID == nil {
                                    Button("Remove", role: .destructive) { job.draft?.exercises.removeAll { $0.id == e.id } }.tint(.red)
                                    Button("Swap") { swap(e, in: job.id) }.tint(.lavender)
                                    }
                                }
                            }
                            if draft.tonalID == nil {
                                Toggle("Lighter session", isOn: Binding(get: { job.light }, set: { on in
                                    job.light = on
                                    let id = job.id
                                    Task { await draftOne(id) }
                                }))
                                .disabled(status != nil || draft.sending == true)
                            }
                        }
                        if let p = job.problem { Text(p).foregroundStyle(Color.rose) }
                    } header: {
                        Text("\(job.day.weekday.name): \(job.activity.title)")
                    } footer: {
                        if let d = job.draft {
                            Text(d.tonalID != nil ? "On your Tonal" : d.sending == true ? "Tonal never confirmed this one. Send it again to settle it before changing anything." : "\(d.totalSets) sets" + (d.estimatedMinutes.map { ", about \($0) min" } ?? "") + ". Swipe an exercise to swap or remove it.")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .safeAreaInset(edge: .bottom) {
                if ready > 0 {
                    Button("Send \(ready) to Tonal") { Task { await send() } }
                        .buttonStyle(FilledButton()).disabled(status != nil).padding(Space.edge).background(Color.canvas)
                }
            }
            .navigationTitle("Tonal workouts").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(ready > 0 ? "Not now" : "Done") { dismiss() }.disabled(isSending) } }
            .interactiveDismissDisabled(status != nil)
        }
        .task { await prepare() }
    }

    private func prepare() async {
        problem = nil
        status = "Loading Tonal's movements"
        defer { status = nil }
        do { movements = try await TonalService.shared.movements() } catch {
            problem = error.localizedDescription
            return
        }
        if jobs.isEmpty {
            jobs = days.flatMap { key in
                store.day(key).activities.filter { $0.kind == .strength && $0.status == .planned && $0.workout?.tonalID == nil }
                    .map { Job(day: key, activity: $0, draft: $0.workout, light: key == store.today && store.shortSleep) }
            }
        }
        for job in jobs where job.draft == nil {
            status = "Building \(job.activity.title) for \(job.day.weekday.name)"
            await draftOne(job.id, quiet: true)
        }
    }

    private func recentIDs(before day: DayKey) -> [ExercisePick] {
        let saved = (1...7).flatMap { store.day(day.adding(-$0)).activities.flatMap { $0.workout?.exercises ?? [] } }
        return saved + jobs.filter { $0.day < day }.flatMap { $0.draft?.exercises ?? [] }
    }

    private func draftOne(_ id: UUID, quiet: Bool = false) async {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        if !quiet { status = "Rebuilding \(job.activity.title)" }
        defer { if !quiet { status = nil } }
        let focus = job.activity.focus ?? .fullBody
        let recent = recentIDs(before: job.day)
        let pool = Array(TonalWorkoutBuilder.candidates(focus: focus, movements: movements).prefix(140))
        // Readiness is about today, so it only shapes a workout for today or tomorrow.
        let ready = store.today.days(until: job.day) <= 1 ? store.readiness : [:]
        var draft: TonalDraft?
        if DeepSeekService.shared.isConnected, !pool.isEmpty {
            let prompt = AI.workoutPrompt(focus: focus, minutes: job.activity.minutes, candidates: pool, readiness: ready, recent: recent.map(\.name), light: job.light)
            do { draft = try await DeepSeekService.shared.ask(prompt) { try AI.parseWorkout($0, focus: focus, candidates: pool) } } catch {
                note = "DeepSeek wasn't available, so some of these use Lilac's own rules."
            }
        }
        draft = draft ?? TonalWorkoutBuilder.build(focus: focus, minutes: job.activity.minutes, movements: movements,
                                                   seed: job.day.weekStart.year * 1000 + job.day.month * 40 + job.day.day, recent: Set(recent.map(\.movementID)), light: job.light)
        if let d = draft { draft?.estimatedMinutes = try? await TonalService.shared.estimateMinutes(d.exercises) }
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].draft = draft
        jobs[i].problem = draft == nil ? "No matching movements for this focus." : nil
    }

    private func swap(_ e: ExercisePick, in id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), let at = jobs[i].draft?.exercises.firstIndex(where: { $0.id == e.id }) else { return }
        let used = Set(jobs[i].draft?.exercises.map(\.movementID) ?? [])
        let same = TonalWorkoutBuilder.candidates(focus: jobs[i].activity.focus ?? .fullBody, movements: movements)
            .filter { !used.contains($0.id) && $0.muscleGroups.first == e.muscles.first && $0.countReps == e.countReps }
        guard let pick = same.randomElement() else { return }
        jobs[i].draft?.exercises[at] = ExercisePick(movement: pick, sets: e.sets, amount: e.amount, block: e.block)
    }

    private func save(_ job: Job) {
        store.edit(job.day) { d in
            guard let i = d.activities.firstIndex(where: { $0.id == job.activity.id }) else { return }
            d.activities[i].workout = job.draft
        }
    }

    private func send() async {
        guard !isSending else { return }
        isSending = true
        defer { (status, isSending) = (nil, false) }
        for i in jobs.indices where jobs[i].draft != nil && jobs[i].draft?.tonalID == nil {
            guard let draft = jobs[i].draft, !draft.exercises.isEmpty else { continue }
            status = "Sending \(jobs[i].activity.title)"
            let unclear = draft.sending == true
            // A resend looks for the title it was first sent with.
            let title = unclear ? draft.title : "\(jobs[i].activity.title), \(jobs[i].day.brief)"
            jobs[i].draft?.title = title
            jobs[i].draft?.sending = true
            jobs[i].problem = nil
            save(jobs[i])
            do {
                jobs[i].draft?.tonalID = try await TonalService.shared.create(title: title, exercises: draft.exercises, checkFirst: unclear)
                jobs[i].draft?.sending = nil
            } catch {
                // A clear no means nothing was made, so the draft can change again. Anything else stays unsettled.
                switch error as? ServiceError {
                case .signedOut, .rejected: jobs[i].draft?.sending = unclear ? true : nil
                case .server(_, let code) where (400..<500).contains(code): jobs[i].draft?.sending = unclear ? true : nil
                default: break
                }
                jobs[i].problem = "\(error.localizedDescription) Your plan is saved. Sending again won't make a second copy."
            }
            save(jobs[i])
        }
    }
}

/// Everything the rest of the week's meals need. Ticks are only for this shop and aren't stored.
struct ShoppingListView: View {
    @Environment(\.dismiss) private var dismiss
    var days: [DayRecord]
    @State private var have: Set<String> = []

    private var items: [ShoppingItem] { ShoppingItem.list(for: days) }
    private var needed: [ShoppingItem] { items.filter { !have.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                if items.isEmpty { Text("No meals are planned for the rest of this week.").foregroundStyle(Color.muted) }
                Section {
                    ForEach(items) { i in
                        Button { if have.remove(i.id) == nil { have.insert(i.id) } } label: {
                            HStack(spacing: 12) {
                                CheckMark(on: have.contains(i.id))
                                Text(i.name).strikethrough(have.contains(i.id))
                                Spacer()
                                Text(i.amount).foregroundStyle(Color.muted).monospacedDigit()
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(have.contains(i.id) ? "Have it" : "Needed")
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
