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
        VStack(alignment: .leading, spacing: 2) {
            Text(pick.name).fixedSize(horizontal: false, vertical: true)
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Color.muted) }
        }
        .frame(minWidth: 130, idealWidth: 160, alignment: .leading)
    }
    private var amount: some View { Text(pick.prescription).monospacedDigit().foregroundStyle(Color.muted).fixedSize() }

    var body: some View {
        // LabeledContent drops the value to its own line as soon as the muscles run long, so rows stop lining up.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { words; Spacer(minLength: 0); amount }
            VStack(alignment: .leading, spacing: 2) { words; amount }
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
    /// Leaving mid-send and coming back could send the same workout twice.
    @State private var isSending = false

    private var ready: Int { jobs.count { $0.draft?.exercises.isEmpty == false && $0.draft?.tonalID == nil } }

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
                (jobs[i].activity, jobs[i].draft, jobs[i].problem) = (saved, saved.workout, nil)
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
        guard let pick = same.randomElement() else { return }
        var new = ExercisePick(movement: pick, sets: e.sets, amount: e.amount, block: e.block)
        (new.mode, new.countReps) = (e.mode, e.countReps)
        jobs[i].draft?.exercises[at] = new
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
        status = "Checking Tonal"
        // Two sessions can share a name and a day, and a resend is matched by title, so every new one gets its own.
        var taken: Set<String>?, unread: Error?
        do { taken = try await TonalService.shared.recentTitles() } catch { unread = error }
        taken?.formUnion(jobs.flatMap { store.day($0.day).activities }.compactMap { $0.workout.flatMap { $0.tonalID != nil || $0.sending == true ? $0.title : nil } })
        for i in jobs.indices where jobs[i].draft != nil && jobs[i].draft?.tonalID == nil {
            guard let draft = jobs[i].draft, !draft.exercises.isEmpty else { continue }
            status = "Sending \(jobs[i].activity.title)"
            let unclear = draft.sending == true
            guard let title = draft.sendTitle("\(jobs[i].activity.title), \(jobs[i].day.brief)", taken: taken) else {
                jobs[i].problem = "Not sent. Lilac first has to see what's already on your Tonal. \(unread?.localizedDescription ?? "")"
                continue
            }
            taken?.insert(title)
            jobs[i].draft?.title = title
            jobs[i].draft?.sending = true
            jobs[i].problem = nil
            save(jobs[i])
            // Without the mark on disk, a lost answer could lead to a second copy.
            guard store.day(jobs[i].day).activities.first(where: { $0.id == jobs[i].id })?.workout?.sending == true else {
                if !unclear { jobs[i].draft?.sending = nil }
                jobs[i].problem = "Lilac couldn't save this workout, so it wasn't sent."
                continue
            }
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
