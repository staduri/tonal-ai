import LilacCore
import SwiftUI

/// Makes an automatic draft: DeepSeek when it's connected and answers sensibly, Lilac's own rules otherwise.
@MainActor
enum WorkoutDrafter {
    static func draft(_ target: WorkoutTarget, minutes: Int, day: DayKey, movements: [TonalMovement], recent: [ExercisePick],
                      light: Bool = false) async -> (draft: TonalDraft?, aiFailed: Bool) {
        let store = AppStore.shared
        let pool = Array(TonalWorkoutBuilder.candidates(for: target, movements: movements).prefix(140))
        guard !pool.isEmpty else { return (nil, false) }
        // Readiness is about today, so it only shapes a workout for today or tomorrow.
        let ready = store.today.days(until: day) <= 1 ? store.readiness : [:]
        var aiFailed = false
        if DeepSeekService.shared.isConnected {
            let prompt = AI.workoutPrompt(target, minutes: minutes, candidates: pool, readiness: ready, recent: recent.map(\.name), light: light)
            do { return (try await DeepSeekService.shared.ask(prompt) { try AI.parseWorkout($0, target: target, candidates: pool) }, false) } catch { aiFailed = true }
        }
        return (TonalWorkoutBuilder.build(target, minutes: minutes, movements: movements,
                                          seed: day.weekStart.year * 1000 + day.month * 40 + day.day, recent: Set(recent.map(\.movementID)), light: light), aiFailed)
    }
}

/// Muscles and style, the two choices behind an automatic workout.
struct TargetRows: View {
    @Binding var target: WorkoutTarget
    var body: some View {
        NavigationLink { MusclePicker(target: $target) } label: { LabeledContent("Muscles", value: target.title) }
        Picker(selection: $target.style) { ForEach(WorkoutStyle.allCases) { Text($0.name).tag($0) } } label: {
            Text("Style")
            Text(target.style.detail)
        }
    }
}

struct MusclePicker: View {
    @Binding var target: WorkoutTarget
    var body: some View {
        CardList {
            Section("Quick picks") {
                ForEach(Focus.allCases) { f in
                    row(f.name, on: target.focus == f) { target = WorkoutTarget(f, style: target.style) }
                }
            }
            Section {
                ForEach(Muscle.all, id: \.self) { m in
                    row(m, on: target.muscles.contains(m)) { target.toggle(m) }
                }
            } header: { Text("Any mix") } footer: { Text("Pick at least one.") }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle(target.title).navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Color.ink)
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(Color.lavender) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Builds one workout by hand. Nothing here talks to Tonal except loading movements and asking for a time estimate.
struct WorkoutEditorView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// Nil when editing a saved workout, which belongs to no day.
    var day: DayKey?
    var isOnTonal: Bool
    var save: (WorkoutEdit) -> Void

    private let original: WorkoutEdit
    @State private var edit: WorkoutEdit
    @State private var movements: [TonalMovement] = []
    @State private var loading = true
    @State private var problem: String?
    @State private var note: String?
    @State private var drafting: Task<Void, Never>?
    @State private var estimate: Int?
    @State private var undo: [ExercisePick]?
    @State private var connecting = false
    @State private var discarding = false
    @State private var naming = false
    @State private var newName = ""

    init(edit: WorkoutEdit, day: DayKey?, isOnTonal: Bool, save: @escaping (WorkoutEdit) -> Void) {
        var start = edit
        start.exercises = edit.exercises.regrouped()
        original = start
        _edit = State(initialValue: start)
        self.day = day
        self.isOnTonal = isOnTonal
        self.save = save
    }

    private var isSaved: Bool { day == nil }
    private var isDrafting: Bool { drafting != nil }
    private var canSave: Bool {
        !edit.exercises.isEmpty && !isDrafting && (!isSaved || !edit.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            CardList {
                Section {
                    TextField(isSaved ? "Name" : edit.target.title, text: $edit.name).accessibilityLabel("Workout name")
                } footer: {
                    if isOnTonal { Text("Tonal already has this workout. If you change the exercises, yours becomes a new one to send, and the old one stays on Tonal. A copy of one of Tonal's own workouts loses its different reps per set, weight changes and drop sets.") }
                }
                exercises
                draftSection
                if !isSaved, !edit.exercises.isEmpty {
                    Section {
                        Button("Save to my workouts") {
                            newName = edit.name.isEmpty ? edit.target.title : edit.name
                            naming = true
                        }
                        .disabled(isDrafting)
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle(isSaved ? "Saved workout" : "Workout").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in ExerciseDetail(exercises: $edit.exercises, id: id, movement: movement(id)) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if edit == original { close() } else { discarding = true } }
                        .confirmationDialog("Discard your changes?", isPresented: $discarding, titleVisibility: .visible) {
                            Button("Discard changes", role: .destructive, action: close)
                            Button("Keep editing", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(edit)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
            .alert("Save to my workouts", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Save") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let free = FreeName.pick(name.isEmpty ? edit.target.title : String(name.prefix(60)), taken: Set(store.savedWorkouts.map(\.name)))
                    store.saveWorkout(SavedWorkout(name: free, minutes: edit.minutes, exercises: edit.exercises))
                    if store.savedWorkouts.contains(where: { $0.name == free }) { note = "Saved as \(free)." }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(edit != original || isDrafting)
        .task { await load() }
        .task(id: edit.exercises) { await measure() }
        .sheet(isPresented: $connecting, onDismiss: { Task { await load() } }) { SignInSheet(service: .tonal) }
    }

    // MARK: Exercises

    @ViewBuilder private var exercises: some View {
        let groups = edit.exercises.groupNames
        Section {
            ForEach(edit.exercises) { e in
                HStack(spacing: 8) {
                    NavigationLink(value: e.id) { ExerciseLine(pick: e, group: groups[e.id]) }
                    Menu {
                        ExerciseActions(exercises: $edit.exercises, id: e.id)
                    } label: { Image(systemName: "ellipsis").frame(width: Space.touch, height: Space.touch).contentShape(.rect) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Move or group \(e.name)")
                }
                .swipeActions { Button("Remove", role: .destructive) { edit.exercises.removeAll { $0.id == e.id } }.tint(.red) }
            }
            .onMove { from, to in
                guard let i = from.first, edit.exercises.indices.contains(i) else { return }
                edit.exercises.move(edit.exercises[i].id, to: to > i ? to - 1 : to)
            }
            NavigationLink { MovementPicker(movements: movements, exercises: $edit.exercises, style: edit.target.style) } label: {
                Label("Add exercises", systemImage: "plus").foregroundStyle(Color.lavender)
            }
            .disabled(movements.isEmpty)
            if loading { HStack { Text("Loading Tonal's movements").foregroundStyle(Color.muted); Spacer(); ProgressView() } }
            if let problem {
                Text(problem).font(.small).foregroundStyle(Color.muted)
                if TonalService.shared.isConnected { Button("Try again") { Task { await load() } } } else { Button("Connect Tonal") { connecting = true } }
            }
        } header: { Text("Exercises") } footer: {
            if edit.exercises.isEmpty {
                Text("Add exercises one by one, or start from a draft or a saved workout below.")
            } else {
                let sets = edit.exercises.map(\.sets).reduce(0, +)
                Text("\(sets) set\(sets == 1 ? "" : "s")" + (estimate.map { ", about \($0) min" } ?? "") + ". Hold and drag to reorder.")
            }
        }
    }

    private var draftSection: some View {
        Section {
            TargetRows(target: $edit.target)
            Stepper("\(edit.minutes) minutes", value: $edit.minutes, in: 10...180, step: 5)
            Button(edit.exercises.isEmpty ? "Make a draft" : "Replace with a draft", action: makeDraft).disabled(movements.isEmpty || isDrafting)
            if !store.savedWorkouts.isEmpty, !isSaved {
                Menu {
                    ForEach(store.savedWorkouts) { w in
                        Button(w.name) { replace(with: w.exercises); (edit.name, edit.minutes, edit.target) = (w.name, w.minutes, w.target) }
                    }
                } label: { Text("Start from a saved workout").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                    .disabled(isDrafting)
            }
            if !edit.exercises.isEmpty { Button("Start from blank") { replace(with: []) }.disabled(isDrafting) }
            if let undo {
                Button("Undo") { (edit.exercises, self.undo) = (undo, nil) }.disabled(isDrafting)
            }
            if isDrafting { HStack { Text("Drafting").foregroundStyle(Color.muted); Spacer(); ProgressView() } }
        } header: { Text("Start from") } footer: { if let note { Text(note) } }
    }

    private func movement(_ id: UUID) -> TonalMovement? {
        guard let pick = edit.exercises.first(where: { $0.id == id }) else { return nil }
        return movements.first { $0.id == pick.movementID }
    }

    // MARK: Work

    private func close() {
        drafting?.cancel()
        dismiss()
    }

    private func load() async {
        (loading, problem) = (true, nil)
        defer { loading = false }
        do { movements = try await TonalService.shared.movements() } catch {
            problem = TonalService.shared.isConnected ? error.localizedDescription : "Connect Tonal once to load its movements. After that you can build workouts without it."
        }
    }

    private func replace(with exercises: [ExercisePick]) {
        if !edit.exercises.isEmpty { undo = edit.exercises }
        edit.exercises = exercises.regrouped()
        note = nil
    }

    private func makeDraft() {
        guard drafting == nil else { return }
        note = nil
        drafting = Task {
            let on = day ?? store.today
            // What is on screen counts as recent, so drafting again gives something different.
            let recent = edit.exercises + (1...7).flatMap { store.day(on.adding(-$0)).activities.flatMap { $0.workout?.exercises ?? [] } }
            let made = await WorkoutDrafter.draft(edit.target, minutes: edit.minutes, day: on, movements: movements, recent: recent)
            defer { drafting = nil }
            guard !Task.isCancelled else { return }
            guard let draft = made.draft else { note = "No matching movements for these muscles."; return }
            replace(with: draft.exercises)
            if made.aiFailed { note = "DeepSeek wasn't available, so this uses Lilac's own rules." }
        }
    }

    /// Tonal's own estimate, once the list has been still for a moment. Without it no time is shown.
    private func measure() async {
        estimate = nil
        guard !edit.exercises.isEmpty, TonalService.shared.isConnected else { return }
        try? await Task.sleep(for: .milliseconds(800))
        guard !Task.isCancelled else { return }
        let minutes = try? await TonalService.shared.estimateMinutes(edit.exercises)
        if !Task.isCancelled { estimate = minutes }
    }
}

/// Reorder and group without dragging, which VoiceOver and one-handed use need.
struct ExerciseActions: View {
    @Binding var exercises: [ExercisePick]
    var id: UUID
    var swap: (() -> Void)?

    var body: some View {
        if let i = exercises.firstIndex(where: { $0.id == id }) {
            if let swap { Button("Swap", systemImage: "arrow.triangle.2.circlepath", action: swap) }
            if i > 0, exercises.startsGroup(id) {
                Button("Group with the one above", systemImage: "link") { exercises.joinAbove(id) }
            }
            if exercises.isGrouped(id) {
                Button("Take out of the group", systemImage: "scissors") { exercises.leaveGroup(id) }
            }
            if i > 0 { Button("Move up", systemImage: "arrow.up") { exercises.move(id, to: i - 1) } }
            if i < exercises.count - 1 { Button("Move down", systemImage: "arrow.down") { exercises.move(id, to: i + 1) } }
            Button("Remove", systemImage: "trash", role: .destructive) { exercises.removeAll { $0.id == id } }
        }
    }
}

struct ExerciseDetail: View {
    @Binding var exercises: [ExercisePick]
    var id: UUID
    var movement: TonalMovement?

    private var pick: ExercisePick? { exercises.first { $0.id == id } }

    private func bind<V>(_ path: WritableKeyPath<ExercisePick, V>, _ fallback: V) -> Binding<V> {
        Binding(get: { pick?[keyPath: path] ?? fallback }, set: { v in
            guard let i = exercises.firstIndex(where: { $0.id == id }) else { return }
            exercises[i][keyPath: path] = v
        })
    }

    /// The cable modes need the cables. A movement Lilac can't look up keeps only what it already has.
    private var modes: [SetMode] {
        SetMode.allCases.filter { !$0.needsMachine || movement?.onMachine == true || $0 == pick?.setMode }
    }

    var body: some View {
        CardList {
            if let pick {
                Section {
                    Stepper("\(pick.sets) set\(pick.sets == 1 ? "" : "s")", value: bind(\.sets, 3), in: ExerciseLimits.sets)
                    if movement?.countReps == true {
                        Picker("Count", selection: Binding(get: { pick.countReps }, set: { reps in
                            guard let i = exercises.firstIndex(where: { $0.id == id }) else { return }
                            exercises[i].setCountsReps(reps)
                        })) { Text("Reps").tag(true); Text("Seconds").tag(false) }
                    }
                    if pick.countReps {
                        Stepper("\(pick.amount) rep\(pick.amount == 1 ? "" : "s")", value: bind(\.amount, 10), in: ExerciseLimits.reps)
                    } else {
                        Stepper("\(pick.amount) seconds", value: bind(\.amount, 30), in: ExerciseLimits.seconds, step: 5)
                    }
                } footer: { Text(pick.muscles.joined(separator: ", ")) }
                Section {
                    Picker("Set type", selection: Binding(get: { pick.setMode }, set: { bind(\.mode, nil).wrappedValue = $0 == .standard ? nil : $0 })) {
                        ForEach(modes) { Text($0.name).tag($0) }
                    }
                } footer: { Text(explain(pick.setMode)) }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle(pick?.name ?? "Exercise").navigationBarTitleDisplayMode(.inline)
    }

    private func explain(_ mode: SetMode) -> String {
        switch mode {
        case .standard: "Every set of this exercise is a normal set."
        case .warmUp: "Marks these as warm-up sets. Add the exercise again for its working sets."
        case .eccentric: "Heavier while you lower the weight."
        case .chains: "Heavier as you near the top of the lift."
        case .burnout: "Drops the weight as you tire, so you can finish the reps."
        case .spotter: "Takes weight off when you get stuck."
        }
    }
}

/// Search and filter Tonal's movements. Each tap adds one, so a whole workout can be picked in one go.
struct MovementPicker: View {
    var movements: [TonalMovement]
    @Binding var exercises: [ExercisePick]
    var style: WorkoutStyle
    @State private var text = ""
    @State private var muscle: String?
    @State private var cablesOnly = false

    var body: some View {
        let found = movements.matching(text, muscle: muscle, cablesOnly: cablesOnly)
        CardList {
            Section {
                Picker("Muscle", selection: $muscle) {
                    Text("Any").tag(String?.none)
                    ForEach(Muscle.all, id: \.self) { Text($0).tag(Optional($0)) }
                }
                Toggle("Uses Tonal's cables", isOn: $cablesOnly)
            }
            Section {
                ForEach(found) { m in
                    let added = exercises.count { $0.movementID == m.id }
                    Button { exercises.add(m, style: style) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(m.name).foregroundStyle(Color.ink)
                                Text((m.muscleGroups + (m.onMachine ? [] : ["no cables"])).joined(separator: ", ")).font(.small).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            if added > 1 { Text("\(added)").foregroundStyle(Color.lavender).monospacedDigit() }
                            Image(systemName: added > 0 ? "checkmark.circle.fill" : "plus.circle").foregroundStyle(Color.lavender)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(m.name), \(m.muscleGroups.joined(separator: ", "))")
                    .accessibilityValue(added > 0 ? "In the workout" : "")
                    .accessibilityHint("Adds it to the workout")
                    .accessibilityAddTraits(.isButton)
                }
            } header: { Text("\(found.count) movement\(found.count == 1 ? "" : "s")") } footer: {
                if found.isEmpty { Text("Nothing matches. Try another word or muscle.") }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name or muscle")
        .autocorrectionDisabled()
        .navigationTitle(exercises.isEmpty ? "Add exercises" : "\(exercises.count) in workout").navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: exercises.count)
    }
}
