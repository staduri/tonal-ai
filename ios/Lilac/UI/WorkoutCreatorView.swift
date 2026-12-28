import LilacCore
import SwiftUI

/// Keeps the workout being made on this phone, so closing the screen or the app loses nothing.
@MainActor
enum CreatorDraftFile {
    private static let url = URL.applicationSupportDirectory.appending(path: "creator-draft.json")
    static func load() -> CreatorDraft? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(CreatorDraft.self, from: $0) } }
    static func save(_ d: CreatorDraft) {
        guard !d.isEmpty else { try? FileManager.default.removeItem(at: url); return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(d).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The draft to go on with. One that is already on Tonal is finished, and one waiting on another day is safe there.
    static func resume(for day: DayKey?) -> CreatorDraft {
        guard var d = load() else { return CreatorDraft() }
        guard let placed = d.placed, let there = AppStore.shared.session(placed) else {
            if let day { d.day = day }
            return d
        }
        if there.activity.isOnTonal || there.activity.status != .planned {
            guard d.isAheadOfDay else { return CreatorDraft() }
            // That one is finished, so what was changed since becomes a workout of its own.
            (d.placed, d.placedAs, d.day) = (nil, nil, day)
            return d
        }
        if let day, there.day != day, !there.activity.isUnsettled, !d.isAheadOfDay { return CreatorDraft() }
        d.follow(there.activity)
        return d
    }

    /// Clears the draft that became this session, unless another one has been started since.
    static func finish(_ placed: UUID) { if load()?.placed == placed { save(CreatorDraft()) } }
}

/// Describe a workout, adjust, pick one of three, make it your own, then send, save or place it.
struct WorkoutCreatorView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CreatorDraft
    @State private var resumed: Bool
    @State private var movements: [TonalMovement] = []
    @State private var movementProblem: String?
    @State private var making: Task<Void, Never>?
    @State private var note: String?
    @State private var round = 0
    @State private var connecting = false
    @State private var browsing = false
    @State private var finished: String?
    private let day: DayKey?

    /// `day` is where the workout goes unless the person picks another. Nil starts from today.
    init(day: DayKey?) { self.init(day: day, copying: nil) }

    /// Opens straight on a copy of one of Tonal's workouts.
    init(day: DayKey?, copying: CreatorDraft?) {
        let start = copying ?? CreatorDraftFile.resume(for: day)
        self.day = day
        _draft = State(initialValue: start)
        _resumed = State(initialValue: copying == nil && !start.isEmpty)
    }

    /// On its way to Tonal, or waiting to hear back: it can't change now.
    private var isLocked: Bool {
        guard let id = draft.placed else { return false }
        return TonalSender.shared.isSending(id) || store.session(id)?.activity.isUnsettled == true
    }

    var body: some View {
        NavigationStack {
            Group {
                if let finished {
                    CreatorDone(text: finished) { dismiss() }
                } else {
                    step
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.canvas)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if finished == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { close() } }
                    if draft.step != .describe {
                        ToolbarItem(placement: .topBarTrailing) { Button("Back", systemImage: "arrow.uturn.backward", action: back).disabled(isLocked) }
                    }
                }
            }
            .navigationDestination(isPresented: $browsing) {
                TonalBrowseView(day: draft.day ?? day) { copy in
                    browsing = false
                    // Something already put on a day from here is replaced there, not joined by a second workout.
                    let placed = draft.placed
                    (draft, note, resumed) = (copy, nil, false)
                    draft.placed = placed
                }
            }
        }
        .sheet(isPresented: $connecting, onDismiss: { Task { await loadMovements() } }) { SignInSheet(service: .tonal) }
        .task { await loadMovements() }
        .onChange(of: draft) { _, d in if finished == nil { CreatorDraftFile.save(d) } }
        .onAppear { if finished == nil { CreatorDraftFile.save(draft) } }
    }

    private var title: String {
        if finished != nil { return "Done" }
        return switch draft.step {
        case .describe: "Create a workout"
        case .adjust: "Adjust"
        case .options: "Pick one"
        case .curate: "Make it yours"
        case .finish: "Finish"
        }
    }

    @ViewBuilder private var step: some View {
        VStack(spacing: 0) {
            CreatorProgress(step: draft.step)
            if resumed { ResumedNote { startOver() }.disabled(isLocked) }
            if movements.isEmpty, let movementProblem {
                MovementNotice(text: movementProblem, connected: TonalService.shared.isConnected) {
                    if TonalService.shared.isConnected { Task { await loadMovements() } } else { connecting = true }
                }
            }
            switch draft.step {
            case .describe:
                DescribeStep(text: $draft.wish.text, browse: { browsing = true }) { draft.readWords() }
            case .adjust:
                AdjustStep(wish: $draft.wish, canGoOn: !movements.isEmpty) {
                    draft.step = .options
                    if draft.options.isEmpty { make() }
                }
                .onChange(of: draft.wish) { draft.options = [] }
            case .options:
                OptionsStep(options: draft.options, isMaking: making != nil, note: note, again: make) { option in
                    note = nil
                    draft.pick(option)
                }
                .onAppear { if draft.options.isEmpty, making == nil { make() } }
            case .curate:
                CurateStep(draft: $draft, movements: movements) { draft.step = .finish }
            case .finish:
                FinishStep(draft: $draft, fallback: max(day ?? store.today, store.today), connect: { connecting = true }) { text in
                    finished = text
                }
            }
        }
    }

    // MARK: Moving

    private func close() {
        making?.cancel()
        dismiss()
    }

    private func back() {
        stopMaking()
        (note, resumed) = (nil, false)
        switch draft.step {
        case .describe: break
        case .adjust: draft.step = .describe
        case .options: draft.step = .adjust
        // A copy of a Tonal workout never had options.
        case .curate: draft.step = draft.options.isEmpty ? .describe : .options
        case .finish: draft.step = .curate
        }
    }

    private func startOver() {
        stopMaking()
        (draft, note, resumed) = (CreatorDraft(), nil, false)
    }

    private func stopMaking() {
        making?.cancel()
        making = nil
    }

    private func loadMovements() async {
        guard movements.isEmpty else { return }
        movementProblem = nil
        do { movements = try await TonalService.shared.movements() } catch {
            guard !Task.isCancelled else { return }
            movementProblem = TonalService.shared.isConnected ? "Lilac needs Tonal's list of movements first. \(error.localizedDescription)"
                : "Connect Tonal once to load its movements. After that this works offline too."
            return
        }
        if draft.step == .options, draft.options.isEmpty, making == nil { make() }
    }

    // MARK: Three options

    private func make() {
        guard !movements.isEmpty else { return }
        stopMaking()
        note = nil
        round += 1
        let wish = draft.wish, shown = draft.options, on = draft.day ?? day ?? store.today
        making = Task {
            let recent = shown.flatMap(\.exercises) + (1...7).flatMap { store.day(on.adding(-$0)).activities.flatMap { $0.workout?.exercises ?? [] } }
            let made = await CreatorWriter.options(wish, on: on, movements: movements, recent: recent, round: round)
            guard !Task.isCancelled else { return }
            making = nil
            // The choices may have changed while DeepSeek was thinking.
            guard draft.wish == wish else { return }
            if !made.options.isEmpty { draft.options = made.options }
            note = made.options.isEmpty ? "No movements fit these choices. Go back and add a muscle, or allow floor exercises too." : made.note
        }
    }
}

/// Asks DeepSeek when it can, and falls back to Lilac's own rules, saying so.
@MainActor
enum CreatorWriter {
    static func options(_ wish: WorkoutWish, on day: DayKey, movements: [TonalMovement], recent: [ExercisePick], round: Int) async -> (options: [WorkoutOption], note: String?) {
        let pool = wish.pool(movements)
        guard !pool.isEmpty else { return ([], nil) }
        let store = AppStore.shared
        let rules = CreatorRules.options(wish, movements: movements, recent: Set(recent.map(\.movementID)), seed: day.month * 40 + day.day + round * 101)
        guard DeepSeekService.shared.isConnected else {
            return (rules, "AI is off, so these come from Lilac's own rules and the choices you made.")
        }
        // Readiness is about today, so it only shapes a workout for today or tomorrow.
        let ready = (0...1).contains(store.today.days(until: day)) ? store.readiness : [:]
        do {
            let prompt = AI.optionsPrompt(wish, pool: pool, readiness: ready, recent: recent.map(\.name))
            var options = try await DeepSeekService.shared.ask(prompt) { try AI.parseOptions($0, wish: wish, pool: pool) }
            for r in rules where options.count < 3 {
                options.append(WorkoutOption(title: FreeName.pick(r.title, taken: Set(options.map(\.title))), exercises: r.exercises))
            }
            return (options, nil)
        } catch {
            return (rules, "\(reason(error)) These come from Lilac's own rules and the choices you made.")
        }
    }

    static func revise(_ current: [ExercisePick], change: String, wish: WorkoutWish, movements: [TonalMovement]) async -> (exercises: [ExercisePick]?, note: String?) {
        // What is already there, what the workout is for, and any muscle the change names.
        let named = WorkoutWish.read(change)
        var wide = wish
        wide.muscles = Muscle.all.filter { m in (wish.target.muscles + named.muscles + current.compactMap(\.muscles.first)).contains(m) && !named.avoid.contains(m) }
        wide.avoid = Muscle.all.filter { (wish.avoid.contains($0) && !named.muscles.contains($0)) || named.avoid.contains($0) }
        if named.equipment != .cables { wide.equipment = .any }
        let pool = wide.pool(movements)
        let own = CreatorRules.revise(current, change, pool: pool)
        let cant = "Lilac's own rules can't do that one. Try \"less shoulder\", \"more back\" or \"shorter\", or change it by hand."
        guard DeepSeekService.shared.isConnected else { return (own, own == nil ? "AI is off. \(cant)" : "Changed with Lilac's own rules.") }
        do {
            let new = try await DeepSeekService.shared.ask(AI.revisionPrompt(change, current: current, pool: pool)) {
                try AI.parseRevision($0, change: change, current: current, pool: pool)
            }
            return (new, nil)
        } catch {
            return (own, "\(reason(error)) \(own == nil ? cant : "Changed with Lilac's own rules.")")
        }
    }

    private static func reason(_ error: Error) -> String {
        switch error as? ServiceError {
        case .offline: "You're offline."
        case .unreadable: "DeepSeek's answer didn't hold up."
        default: "DeepSeek couldn't help just now."
        }
    }
}

// MARK: - Parts

private struct CreatorProgress: View {
    var step: CreatorDraft.Step
    private var number: Int { [.describe, .adjust, .options, .curate, .finish].firstIndex(of: step)! + 1 }
    var body: some View {
        HStack(spacing: 8) {
            ForEach(1...5, id: \.self) { n in Capsule().fill(n <= number ? Color.lavender : Color.lavenderSoft).frame(height: 8) }
        }
        .animation(Motion.pop, value: number)
        .padding(.horizontal, Space.edge).padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(number) of 5")
    }
}

private struct ResumedNote: View {
    var startOver: () -> Void
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { text; Spacer(); button }
            VStack(alignment: .leading) { text; button }
        }
        .padding(.horizontal, Space.edge).padding(.bottom, 8)
    }
    private var text: some View { Text("Picked up where you left off.").font(.small).foregroundStyle(Color.muted) }
    private var button: some View { Button("Start over", action: startOver).font(.small).foregroundStyle(Color.lavender).frame(minHeight: Space.touch) }
}

private struct MovementNotice: View {
    var text: String
    var connected: Bool
    var act: () -> Void
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.body)
                Button(connected ? "Try again" : "Connect Tonal", action: act).foregroundStyle(Color.lavender).frame(minHeight: Space.touch)
            }
        }
        .padding(.horizontal, Space.edge).padding(.bottom, 8)
    }
}

private struct CreatorDone: View {
    var text: String
    var close: () -> Void
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(Color.lavender).accessibilityHidden(true).popIn()
            Text(text).font(.hero).multilineTextAlignment(.center)
            Spacer()
            Button("Done", action: close).buttonStyle(FilledButton())
        }
        .padding(Space.edge)
    }
}

/// Lays chips out in rows and wraps them, whatever the text size.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, place(subviews, width: bounds.width).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
    private func place(_ views: Subviews, width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in views {
            var size = v.sizeThatFits(.unspecified)
            if size.width > width { size = v.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width { (x, y, row) = (0, y + row + spacing, 0) }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            (row, widest) = (max(row, size.height), max(widest, x - spacing))
        }
        return (CGSize(width: widest, height: y + row), frames)
    }
}

struct Chip: View {
    var title: String
    var on = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.body.weight(on ? .semibold : .regular))
                .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: Space.touch)
                .foregroundStyle(on ? Color.onLavender : Color.ink)
                .background(on ? Color.lavender : Color.card, in: .rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct ChipGroup<Content: View>: View {
    var title: String
    @ViewBuilder var chips: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title)
            ChipFlow { chips }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Steps

private struct DescribeStep: View {
    @Binding var text: String
    var browse: () -> Void
    var next: () -> Void
    @FocusState private var typing: Bool
    private let starters = ["Upper body, 30 minutes", "Legs and core, no rush", "Heavy back and biceps", "Quick full body circuit", "Easy arms, 20 minutes", "Chest day, no shoulders"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("What do you feel like doing?").font(.hero).accessibilityAddTraits(.isHeader)
                TextField("Say it in your own words", text: $text, axis: .vertical)
                    .lineLimit(3...8).focused($typing)
                    .padding(16).background(Color.card, in: .rect(cornerRadius: 16))
                    .onChange(of: text) { _, t in if t.count > 300 { text = String(t.prefix(300)) } }
                    .accessibilityLabel("Describe the workout")
                if WorkoutWish.mentionsPain(text) { Text(WorkoutWish.painNote).font(.small).foregroundStyle(Color.muted) }
                ChipGroup(title: "Or start from one of these") {
                    ForEach(starters, id: \.self) { s in Chip(title: s, on: text == s) { text = s; typing = false } }
                }
                Button("Choose from Tonal instead", systemImage: "square.stack", action: browse).foregroundStyle(Color.lavender).frame(minHeight: Space.touch)
            }
            .padding(Space.edge)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button("Next") { typing = false; next() }.buttonStyle(FilledButton()).padding(Space.edge).background(Color.canvas)
        }
    }
}

private struct AdjustStep: View {
    @Binding var wish: WorkoutWish
    var canGoOn: Bool
    var next: () -> Void

    private var lengths: [Int] { Set([20, 30, 40, 50, 60] + [wish.minutes]).sorted() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(wish.text.isEmpty ? "Nothing typed, so these are the usual choices. Change any of them." : "Read from your words. Change anything that's off.")
                    .foregroundStyle(Color.muted)
                if WorkoutWish.mentionsPain(wish.text) { Text(WorkoutWish.painNote).font(.small).foregroundStyle(Color.muted) }
                ChipGroup(title: "Length") {
                    ForEach(lengths, id: \.self) { m in Chip(title: "\(m) min", on: wish.minutes == m) { wish.minutes = m } }
                }
                focus
                ChipGroup(title: "Style") {
                    ForEach(WorkoutStyle.allCases) { s in Chip(title: s.name, on: wish.style == s) { wish.style = s } }
                    Chip(title: "Lighter session", on: wish.light) { wish.light.toggle() }
                }
                ChipGroup(title: "Equipment") {
                    ForEach(WorkoutEquipment.allCases) { e in Chip(title: e.name, on: wish.equipment == e) { wish.equipment = e } }
                }
                if !wish.avoid.isEmpty {
                    ChipGroup(title: "Leaving out") {
                        ForEach(wish.avoid, id: \.self) { m in
                            Chip(title: "\(m)  ×") { wish.avoid.removeAll { $0 == m } }.accessibilityLabel("Stop leaving out \(m)")
                        }
                    }
                }
            }
            .padding(Space.edge)
        }
        .safeAreaInset(edge: .bottom) {
            Button("Show me three", action: next).buttonStyle(FilledButton()).disabled(!canGoOn).padding(Space.edge).background(Color.canvas)
        }
    }

    private var focus: some View {
        ChipGroup(title: "Focus") {
            ForEach(Focus.allCases) { f in Chip(title: f.name, on: wish.target.focus == f) { wish.target = WorkoutTarget(f, style: wish.style) } }
            NavigationLink { MusclePicker(target: $wish.target) } label: {
                Text(wish.target.focus == nil ? wish.target.title : "Any mix")
                    .font(.body.weight(wish.target.focus == nil ? .semibold : .regular))
                    .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: Space.touch)
                    .foregroundStyle(wish.target.focus == nil ? Color.onLavender : Color.ink)
                    .background(wish.target.focus == nil ? Color.lavender : Color.card, in: .rect(cornerRadius: 24))
            }
            .buttonStyle(PopButton())
            .accessibilityHint("Pick muscles one by one")
        }
    }
}

private struct OptionsStep: View {
    var options: [WorkoutOption]
    var isMaking: Bool
    var note: String?
    var again: () -> Void
    var pick: (WorkoutOption) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.gap) {
                if let note { Text(note).font(.small).foregroundStyle(Color.muted) }
                if isMaking {
                    // Three cards shaped like the ones on their way. Earlier options come back if this fails.
                    OptionPlaceholders()
                } else {
                    ForEach(Array(options.enumerated()), id: \.element.id) { i, o in OptionCard(option: o) { pick(o) }.popIn(i) }
                }
                if !options.isEmpty || !isMaking {
                    Button(options.isEmpty ? "Try again" : "Show me three others", action: again).buttonStyle(SoftButton()).disabled(isMaking)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.edge)
        }
    }
}

/// Three option cards as they will look, greyed out, while they are put together.
struct OptionPlaceholders: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.gap) {
            ForEach(0..<3, id: \.self) { _ in
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Upper body strength").font(.strong)
                        Text("6 exercises, 20 sets")
                        ForEach(0..<4, id: \.self) { _ in HStack { Text("Bench press"); Spacer(minLength: 8); Text("3 × 10") } }
                    }
                }
            }
        }
        .skeleton("Putting three together")
    }
}

private struct OptionCard: View {
    var option: WorkoutOption
    var pick: () -> Void
    var body: some View {
        Button(action: pick) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text(option.title).font(.strong).foregroundStyle(Color.ink)
                    Text("\(option.exercises.count) exercise\(option.exercises.count == 1 ? "" : "s"), \(option.exercises.map(\.sets).reduce(0, +)) sets").font(.body).foregroundStyle(Color.muted)
                    ForEach(option.exercises.prefix(4)) { e in
                        HStack(alignment: .firstTextBaseline) {
                            Text(e.name).foregroundStyle(Color.ink)
                            Spacer(minLength: 8)
                            Text(e.prescription).monospacedDigit().foregroundStyle(Color.muted)
                        }
                        .font(.body)
                    }
                    if option.exercises.count > 4 { Text("and \(option.exercises.count - 4) more").font(.small).foregroundStyle(Color.muted) }
                }
                .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(PopButton())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Picks this one. You can change it next.")
        .accessibilityAddTraits(.isButton)
    }
}

private struct CurateStep: View {
    @Binding var draft: CreatorDraft
    var movements: [TonalMovement]
    var next: () -> Void
    @State private var change = ""
    @State private var revising: Task<Void, Never>?
    @State private var note: String?
    @State private var swapping: ExercisePick?
    @State private var estimate: Int?
    @FocusState private var typing: Bool

    private var workout: Binding<WorkoutCuration> {
        Binding(get: { draft.workout ?? WorkoutCuration(name: "", exercises: []) }, set: { draft.workout = $0 })
    }
    private var list: [ExercisePick] { workout.wrappedValue.exercises }

    var body: some View {
        CardList {
            Section { TextField("Name", text: workout.name).accessibilityLabel("Workout name") } footer: {
                if draft.sourceID != nil { Text("A copy of one of Tonal's workouts. It has one number of reps for each exercise, and no weight changes or drop sets.") }
            }
            exercises
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .navigationDestination(for: UUID.self) { id in
            ExerciseDetail(exercises: workout.exercises, id: id, movement: movements.first { m in m.id == list.first { $0.id == id }?.movementID })
        }
        .safeAreaInset(edge: .bottom) { bar }
        .sheet(item: $swapping) { e in
            SwapSheet(pick: e, options: CreatorRules.alternatives(for: e, in: list, movements: movements)) { m in
                guard let i = list.firstIndex(where: { $0.id == e.id }) else { return }
                workout.wrappedValue.exercises[i].become(m)
            }
        }
        .task(id: list) { await measure() }
    }

    private var exercises: some View {
        let groups = list.groupNames
        return Section {
            ForEach(list) { e in
                HStack(spacing: 8) {
                    NavigationLink(value: e.id) { ExerciseLine(pick: e, group: groups[e.id]) }
                    Menu {
                        ExerciseActions(exercises: workout.exercises, id: e.id) { swapping = e }
                    } label: { Image(systemName: "ellipsis").frame(width: Space.touch, height: Space.touch).contentShape(.rect) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Swap, move or group \(e.name)")
                }
                .swipeActions {
                    Button("Remove", role: .destructive) { workout.wrappedValue.exercises.removeAll { $0.id == e.id } }.tint(.red)
                    Button("Swap") { swapping = e }.tint(.lavender)
                }
            }
            .onMove { from, to in
                guard let i = from.first, list.indices.contains(i) else { return }
                workout.wrappedValue.exercises.move(list[i].id, to: to > i ? to - 1 : to)
            }
            NavigationLink { MovementPicker(movements: movements, exercises: workout.exercises, style: draft.wish.style) } label: {
                Label("Add exercises", systemImage: "plus").foregroundStyle(Color.lavender)
            }
            .disabled(movements.isEmpty)
        } header: { Text("Exercises") } footer: {
            Text("\(list.map(\.sets).reduce(0, +)) sets" + (estimate.map { ", about \($0) min" } ?? "") + ". Tap one for sets and reps. Tonal sets the weights.")
        }
    }

    private var bar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if WorkoutWish.mentionsPain(change) { Text(WorkoutWish.painNote).font(.small).foregroundStyle(Color.muted) }
            if let note { Text(note).font(.small).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true) }
            if revising != nil { HStack(spacing: 8) { ProgressView(); Text("Changing it").font(.small).foregroundStyle(Color.muted) } }
            HStack(spacing: 8) {
                TextField("Change it, like \"less shoulder\"", text: $change)
                    .focused($typing).submitLabel(.send).onSubmit(revise)
                    .padding(.horizontal, 16).frame(minHeight: Space.touch).background(Color.card, in: .rect(cornerRadius: 16))
                    .accessibilityLabel("Describe a change")
                if draft.workout?.canUndo == true {
                    Button("Undo", systemImage: "arrow.uturn.backward") { draft.workout?.undo(); note = nil }.labelStyle(.iconOnly).frame(width: Space.touch, height: Space.touch)
                }
                Button("Change", systemImage: "arrow.up.circle.fill", action: revise).labelStyle(.iconOnly).font(.heading).frame(width: Space.touch, height: Space.touch)
                    .disabled(change.trimmingCharacters(in: .whitespaces).isEmpty || revising != nil || list.isEmpty || movements.isEmpty)
            }
            .foregroundStyle(Color.lavender)
            if !typing { Button("Next", action: next).buttonStyle(FilledButton()).disabled(list.isEmpty || revising != nil) }
        }
        .padding(.horizontal, Space.edge).padding(.vertical, 16)
        .background(Color.canvas)
    }

    private func revise() {
        let words = change.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, revising == nil, !list.isEmpty, !movements.isEmpty else { return }
        let base = list, wish = draft.wish
        (note, typing) = (nil, false)
        revising = Task {
            let made = await CreatorWriter.revise(base, change: String(words.prefix(300)), wish: wish, movements: movements)
            guard !Task.isCancelled else { return }
            revising = nil
            note = made.note
            guard let new = made.exercises else { return }
            if draft.workout?.accept(new, basedOn: base) == true {
                change = ""
            } else {
                note = "You changed the workout in the meantime, so Lilac kept yours. Send the change again if you still want it."
            }
        }
    }

    /// Tonal's own estimate, once the list has been still for a moment. Without it no time is shown.
    private func measure() async {
        estimate = nil
        guard !list.isEmpty, TonalService.shared.isConnected else { return }
        try? await Task.sleep(for: .milliseconds(800))
        guard !Task.isCancelled else { return }
        let minutes = try? await TonalService.shared.estimateMinutes(list)
        if !Task.isCancelled { estimate = minutes }
    }
}

private struct SwapSheet: View {
    @Environment(\.dismiss) private var dismiss
    var pick: ExercisePick
    var options: [TonalMovement]
    var swap: (TonalMovement) -> Void

    var body: some View {
        NavigationStack {
            CardList {
                Section {
                    ForEach(options) { m in
                        Button { swap(m); dismiss() } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(m.name).foregroundStyle(Color.ink)
                                Text((m.muscleGroups + (m.onMachine ? [] : ["no cables"])).joined(separator: ", ")).font(.small).foregroundStyle(Color.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                } header: { Text("Instead of \(pick.name)") } footer: {
                    if options.isEmpty { Text("Tonal has nothing else for this muscle. Add an exercise instead.") }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle("Swap").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct FinishStep: View {
    @Environment(AppStore.self) private var store
    @Binding var draft: CreatorDraft
    var fallback: DayKey
    var connect: () -> Void
    var finish: (String) -> Void
    @State private var problem: String?
    @State private var isSending = false
    @State private var saved: (edit: WorkoutEdit, name: String)?

    private var day: DayKey { max(draft.day ?? fallback, store.today) }
    private var session: (day: DayKey, activity: PlannedActivity)? { draft.placed.flatMap { store.session($0) } }
    private var isUnsettled: Bool { session?.activity.isUnsettled == true }
    private var isPlaced: Bool { session.map { $0.day == day } ?? false }

    /// What happens to the day, said before it does.
    private var effect: String {
        if isUnsettled { return "Tonal never confirmed this one. Send it again to settle it before changing anything." }
        if isPlaced { return "Already on this day." }
        let there = store.day(day).activities
        if let open = there.first(where: \.isOpenStrength) { return "Goes into \(open.title), which has no workout of its own yet." }
        return there.isEmpty ? "Nothing else is planned that day." : "Added next to \(there.map(\.title).joined(separator: ", "))."
    }

    var body: some View {
        let _ = store.connectionsVersion
        CardList {
            if let edit = draft.edit {
                Section {
                    Text(edit.name.isEmpty ? edit.target.title : edit.name).font(.strong)
                    Text("\(edit.exercises.count) exercise\(edit.exercises.count == 1 ? "" : "s"), planned for \(edit.minutes) min").foregroundStyle(Color.muted)
                }
                Section {
                    Picker("Day", selection: Binding(get: { day }, set: { draft.day = $0 })) {
                        ForEach(Set((0..<14).map(store.today.adding) + [day]).sorted()) { d in Text(d == store.today ? "Today" : d.long).tag(d) }
                    }
                    .disabled(isUnsettled || isSending)
                } footer: { Text(effect) }
                Section {
                    Button("Put it on this day without sending") { if let id = place() { CreatorDraftFile.finish(id); finish("On your plan for \(day.long). Send it from Week when you're ready.") } }
                        .disabled(isUnsettled || isSending)
                    Button(isSaved(edit) ? "Saved as \(saved?.name ?? "")" : "Save to my workouts") { save(edit) }.disabled(isSaved(edit) || isSending)
                }
            }
            if let problem { Text(problem).foregroundStyle(Color.rose) }
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if TonalService.shared.isConnected {
                    Button(isSending ? "Sending" : isUnsettled ? "Send to Tonal again" : "Send to Tonal") { send() }.buttonStyle(FilledButton()).disabled(isSending || draft.edit == nil)
                    if isSending { Text("You can close this. It keeps going.").font(.small).foregroundStyle(Color.muted) }
                } else {
                    Button("Connect Tonal to send it", action: connect).buttonStyle(FilledButton())
                }
            }
            .padding(Space.edge).background(Color.canvas)
        }
        // Left while it was on its way: wait for that same send, never start another.
        .onAppear { if let id = draft.placed, TonalSender.shared.isSending(id) { send() } }
    }

    private func isSaved(_ edit: WorkoutEdit) -> Bool { saved?.edit == edit }

    private func save(_ edit: WorkoutEdit) {
        let name = FreeName.pick(edit.name.isEmpty ? edit.target.title : edit.name, taken: Set(store.savedWorkouts.map(\.name)))
        store.saveWorkout(SavedWorkout(name: name, minutes: edit.minutes, exercises: edit.exercises))
        if store.savedWorkouts.contains(where: { $0.name == name }) { saved = (edit, name) }
    }

    private func place() -> UUID? {
        problem = nil
        guard let edit = draft.edit, let id = store.put(edit, on: day, placed: draft.placed) else {
            problem = "Lilac couldn't save this workout on \(day.long). Nothing was sent."
            return nil
        }
        var now = draft
        (now.day, now.placed, now.placedAs) = (day, id, store.session(id)?.activity)
        draft = now
        // Now, not on the next redraw: a second try after a crash has to find this session.
        CreatorDraftFile.save(now)
        return id
    }

    private func send() {
        guard !isSending, let id = place() else { return }
        let on = store.session(id)?.day ?? day
        isSending = true
        Task {
            let problems = await TonalSender.shared.send([(on, id)])
            isSending = false
            if let p = problems[id] { problem = p; return }
            CreatorDraftFile.finish(id)
            finish("On your Tonal, and on your plan for \(on.long).")
        }
    }
}
