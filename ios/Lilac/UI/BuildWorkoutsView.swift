import LilacCore
import SwiftUI

struct ExerciseLine: View {
    var pick: ExercisePick
    /// "Superset A" when it alternates with others.
    var group: String?

    private var detail: String {
        ([group, pick.setMode == .standard ? nil : pick.setMode.name].compactMap { $0 } + [pick.muscles.prefix(3).joined(separator: ", ")])
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(pick.name).fixedSize(horizontal: false, vertical: true)
            if !detail.isEmpty { Text(detail).font(.small).foregroundStyle(Color.muted) }
        }
        .frame(minWidth: 130, idealWidth: 160, alignment: .leading)
    }
    private var amount: some View { Text(pick.prescription).monospacedDigit().foregroundStyle(Color.muted).fixedSize() }

    var body: some View {
        // LabeledContent drops the value to its own line as soon as the muscles run long, so rows stop lining up.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { words; Spacer(minLength: 0); amount }
            VStack(alignment: .leading, spacing: 0) { words; amount }
        }
    }
}

/// Drafts every open Tonal session, or just one, shows them, and sends them only on the user's tap.
struct BuildWorkoutsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var days: [DayKey]
    /// Set to work on this activity alone.
    var only: UUID?

    private struct Job: Identifiable {
        var day: DayKey
        var activity: PlannedActivity
        var draft: TonalDraft?
        /// The workout as it was saved when this screen last looked.
        var saved: TonalDraft?
        var light = false
        var problem: String?
        var id: UUID { activity.id }
    }

    @State private var jobs: [Job] = []
    @State private var movements: [TonalMovement] = []
    @State private var status: String? = "Loading Tonal's movements"
    @State private var problem: String?
    @State private var note: String?
    @State private var editing: Job?
    @State private var isSending = false

    private var ready: Int { jobs.count { $0.draft?.exercises.isEmpty == false && $0.draft?.tonalID == nil } }

    var body: some View {
        NavigationStack {
            CardList {
                if let line = sendingTitle ?? status { HStack { Text(line); Spacer(); ProgressView() } }
                if let problem {
                    Text(problem)
                    Button("Try again") { Task { await prepare() } }
                }
                if let note { Text(note).font(.small).foregroundStyle(Color.muted) }
                ForEach($jobs) { $job in
                    Section {
                        if let draft = job.draft {
                            let groups = draft.exercises.groupNames
                            ForEach(draft.exercises) { e in
                                ExerciseLine(pick: e, group: groups[e.id]).swipeActions {
                                    if draft.sending != true, draft.tonalID == nil {
                                    Button("Remove", role: .destructive) { job.draft?.exercises.removeAll { $0.id == e.id } }.tint(.red)
                                    Button("Swap") { swap(e, in: job.id) }.tint(.lavender)
                                    }
                                }
                            }
                            if draft.tonalID == nil, draft.sending != true {
                                Button("Edit workout") { editing = job }.disabled(status != nil)
                            }
                            // Redrafting would throw away a hand-made workout.
                            if draft.tonalID == nil, draft.custom != true {
                                Toggle("Lighter session", isOn: Binding(get: { job.light }, set: { on in
                                    job.light = on
                                    let id = job.id
                                    Task { await draftOne(id) }
                                }))
                                .disabled(status != nil || draft.sending == true)
                            }
                        }
                        if job.draft == nil, status == nil, !movements.isEmpty { Button("Build it yourself") { editing = job } }
                        if let p = job.problem { Text(p).foregroundStyle(Color.rose) }
                    } header: {
                        Text("\(job.day.weekday.name): \(job.activity.title)")
                    } footer: {
                        if let d = job.draft {
                            Text(d.tonalID != nil ? "On your Tonal" : TonalSender.shared.isSending(job.id) ? "On its way to Tonal. You can close this." : d.sending == true ? "Tonal never confirmed this one. Send it again to settle it before changing anything." : "\(d.totalSets) sets" + (d.estimatedMinutes.map { ", about \($0) min" } ?? "") + ". Swipe an exercise to swap or remove it.")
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
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(isSending ? "Close" : ready > 0 ? "Not now" : "Done") { dismiss() } } }
            .interactiveDismissDisabled(status != nil && !isSending)
        }
        .task { await prepare() }
        .sheet(item: $editing) { job in
            WorkoutEditorView(edit: WorkoutEdit(name: job.activity.name ?? "", target: job.activity.target, minutes: job.activity.minutes, exercises: job.draft?.exercises ?? []),
                              day: job.day, isOnTonal: false) { edit in
                guard let i = jobs.firstIndex(where: { $0.id == job.id }) else { return }
                // Only the edit goes in: the session may have been ticked off since this sheet opened.
                store.edit(job.day) { d in
                    guard let at = d.activities.firstIndex(where: { $0.id == job.id }) else { return }
                    d.activities[at].apply(edit, drafted: job.draft)
                }
                guard let saved = store.day(job.day).activities.first(where: { $0.id == job.id }), saved.workout?.custom == true else { return }
                (jobs[i].activity, jobs[i].draft, jobs[i].saved, jobs[i].problem) = (saved, saved.workout, saved.workout, nil)
            }
        }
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
                store.day(key).activities.filter { $0.kind == .strength && $0.workout?.tonalID == nil && (only == nil ? $0.status == .planned : $0.id == only) }
                    .map { Job(day: key, activity: $0, draft: $0.workout, saved: $0.workout, light: key == store.today && store.shortSleep) }
            }
        }
        // Closed while something was on its way: wait for that send instead of offering another.
        let moving = jobs.filter { TonalSender.shared.isSending($0.id) }
        if !moving.isEmpty {
            isSending = true
            status = "Sending"
            report(await TonalSender.shared.send(moving.map { ($0.day, $0.id) }), for: moving.map(\.id))
            isSending = false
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
        let made = await WorkoutDrafter.draft(job.activity.target, minutes: job.activity.minutes, day: job.day, movements: movements,
                                              recent: recentIDs(before: job.day), light: job.light)
        var draft = made.draft
        if made.aiFailed { note = "DeepSeek wasn't available, so some of these use Lilac's own rules." }
        if let d = draft { draft?.estimatedMinutes = try? await TonalService.shared.estimateMinutes(d.exercises) }
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].draft = draft
        jobs[i].problem = draft == nil ? "No matching movements for these muscles." : nil
    }

    private func swap(_ e: ExercisePick, in id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), let at = jobs[i].draft?.exercises.firstIndex(where: { $0.id == e.id }) else { return }
        let used = Set(jobs[i].draft?.exercises.map(\.movementID) ?? [])
        // A rep movement set to seconds swaps for another rep movement.
        let counts = movements.first { $0.id == e.movementID }?.countReps ?? e.countReps
        let same = TonalWorkoutBuilder.candidates(for: jobs[i].activity.target, movements: movements)
            .filter { !used.contains($0.id) && $0.muscleGroups.first == e.muscles.first && $0.countReps == counts }
        guard let pick = same.randomElement() else {
            jobs[i].problem = "Tonal has nothing else for this muscle."
            return
        }
        jobs[i].problem = nil
        var new = ExercisePick(movement: pick, sets: e.sets, amount: e.amount, block: e.block)
        (new.mode, new.countReps) = (e.mode, e.countReps)
        jobs[i].draft?.exercises[at] = new
    }

    private var sendingTitle: String? {
        guard isSending, let id = TonalSender.shared.current, let job = jobs.first(where: { $0.id == id }) else { return nil }
        return "Sending \(job.activity.title)"
    }

    /// Puts the draft on its day, which has to happen before it can be sent. If the day's workout was changed or
    /// sent from somewhere else since, that one stays and is shown instead.
    private func place(_ i: Int) -> Bool {
        let job = jobs[i]
        guard let now = store.session(job.id)?.activity else {
            jobs[i].problem = "Not sent. This workout isn't on your plan any more."
            return false
        }
        guard now.workout == job.saved else {
            (jobs[i].activity, jobs[i].draft, jobs[i].saved) = (now, now.workout, now.workout)
            if now.workout?.tonalID == nil { jobs[i].problem = "This workout was changed on another screen. Check it, then send it." }
            return false
        }
        if now.workout != job.draft, let day = store.session(job.id)?.day {
            store.edit(day) { d in
                guard let at = d.activities.firstIndex(where: { $0.id == job.id }) else { return }
                d.activities[at].workout = job.draft
            }
        }
        guard store.session(job.id)?.activity.workout == job.draft else {
            jobs[i].problem = "Lilac couldn't save this workout, so it wasn't sent."
            return false
        }
        jobs[i].saved = job.draft
        return true
    }

    /// Shows what is saved now, with what went wrong.
    private func report(_ problems: [UUID: String], for ids: [UUID]) {
        for id in ids {
            guard let i = jobs.firstIndex(where: { $0.id == id }) else { continue }
            jobs[i].problem = problems[id]
            guard let now = store.session(id) else { continue }
            (jobs[i].day, jobs[i].activity, jobs[i].draft, jobs[i].saved) = (now.day, now.activity, now.activity.workout, now.activity.workout)
        }
    }

    private func send() async {
        guard !isSending else { return }
        isSending = true
        defer { (status, isSending) = (nil, false) }
        status = "Checking Tonal"
        var items: [(day: DayKey, id: UUID)] = []
        for i in jobs.indices where jobs[i].draft?.exercises.isEmpty == false && jobs[i].draft?.tonalID == nil {
            jobs[i].problem = nil
            if place(i) { items.append((jobs[i].day, jobs[i].id)) }
        }
        report(await TonalSender.shared.send(items), for: items.map(\.id))
    }
}
