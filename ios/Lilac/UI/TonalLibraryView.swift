import LilacCore
import SwiftUI

/// Tonal's own suggestions, programs and library. Pushed inside another screen's navigation.
struct TonalBrowseView: View {
    @Environment(AppStore.self) private var store
    var day: DayKey?
    /// Hands over a copy to edit.
    var copy: (CreatorDraft) -> Void

    @State private var calendar: TonalCalendar?
    @State private var shelves: [TonalShelf]?
    @State private var current: (program: TonalProgram, start: DayKey?)?
    /// False until the calendar's program was really looked up, not only tried.
    @State private var lookedUp = false
    @State private var calendarProblem: String?
    @State private var shelfProblem: String?
    @State private var connecting = false

    var body: some View {
        let _ = store.connectionsVersion
        CardList {
            if TonalService.shared.isConnected {
                programs
                suggestions
                library
            } else {
                Section { Button("Connect Tonal") { connecting = true } } footer: { Text("Tonal's suggestions, programs and library show up here once it's connected.") }
                if let p = store.followedProgram { followed(p) }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("From Tonal").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $connecting) { SignInSheet(service: .tonal) }
        .task(id: store.connectionsVersion) { await loadCalendar() }
        .task(id: store.connectionsVersion) { await loadShelves() }
        .refreshable {
            await loadShelves(again: true)
            await loadCalendar(again: true)
        }
    }

    private func followed(_ p: FollowedProgram) -> some View {
        Section("Following in Lilac") {
            NavigationLink { ProgramView(id: p.id, name: p.name, inferred: nil) } label: { TonalRow(title: p.name, detail: "Since \(p.started.long)") }
        }
    }

    @ViewBuilder private var programs: some View {
        if let p = store.followedProgram { followed(p) }
        if let current, current.program.id != store.followedProgram?.id {
            Section("On your Tonal calendar") {
                NavigationLink { ProgramView(id: current.program.id, name: current.program.name, inferred: current.start) } label: {
                    TonalRow(title: current.program.name, detail: ProgramView.summary(current.program))
                }
            }
        }
    }

    @ViewBuilder private var suggestions: some View {
        Section("Suggested by Tonal") {
            if let calendar {
                let ahead = calendar.ahead(of: store.today)
                if ahead.isEmpty { Text("Tonal has nothing lined up for you right now.").foregroundStyle(Color.muted) }
                ForEach(ahead, id: \.tile.workoutID) { item in
                    NavigationLink { TonalWorkoutPage(id: item.tile.workoutID, title: item.tile.title, day: day, copy: copy) } label: {
                        TonalRow(title: item.tile.title ?? "Tonal workout", detail: ([item.day == store.today ? "Today" : item.day.long] + [item.tile.minutes.map { "\($0) min" }, item.tile.level?.capitalized].compactMap { $0 }).joined(separator: ", "))
                    }
                }
            } else { LoadingRow(problem: calendarProblem) { Task { await loadCalendar() } } }
        }
    }

    @ViewBuilder private var library: some View {
        Section("Library") {
            if let shelves {
                if shelves.isEmpty { Text("Tonal's library came back empty.").foregroundStyle(Color.muted) }
                ForEach(shelves) { s in
                    NavigationLink { TonalShelfView(shelf: s, day: day, copy: copy) } label: {
                        TonalRow(title: s.title, detail: "\(s.workoutIDs.count) workout\(s.workoutIDs.count == 1 ? "" : "s")")
                    }
                }
            } else { LoadingRow(problem: shelfProblem) { Task { await loadShelves() } } }
        }
    }

    private func loadCalendar(again: Bool = false) async {
        guard TonalService.shared.isConnected else { return }
        if calendar == nil || again {
            calendarProblem = nil
            do { (calendar, lookedUp) = (try await TonalService.shared.calendar(), false) } catch {
                if !Task.isCancelled { calendarProblem = error.localizedDescription }
                return
            }
        }
        guard !lookedUp, let calendar else { return }
        do {
            if let hit = try await TonalService.shared.calendarProgram(calendar, today: store.today) {
                let p = try await TonalService.shared.program(hit.id)
                current = (p, p.start(of: hit.workoutID, on: hit.day))
            } else { current = nil }
            lookedUp = true
        } catch { /* The rest of the screen works without it, and it is tried again on the next visit. */ }
    }

    private func loadShelves(again: Bool = false) async {
        guard TonalService.shared.isConnected, shelves == nil || again else { return }
        shelfProblem = nil
        do { shelves = try await TonalService.shared.shelves() } catch { if !Task.isCancelled { shelfProblem = error.localizedDescription } }
    }
}

struct TonalRow: View {
    var title: String
    var detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).foregroundStyle(Color.ink)
            if !detail.isEmpty { Text(detail).font(.small).foregroundStyle(Color.muted) }
        }
        .accessibilityElement(children: .combine)
    }
}

struct LoadingRow: View {
    var problem: String?
    var retry: () -> Void
    var body: some View {
        if let problem {
            Text(problem).foregroundStyle(Color.muted)
            Button("Try again", action: retry)
        } else {
            // Rows shaped like the ones on their way, so the list doesn't jump when they arrive.
            ForEach(0..<3, id: \.self) { i in
                TonalRow(title: "Tonal workout name", detail: "Today, 30 min").skeleton("Loading from Tonal").accessibilityHidden(i > 0)
            }
        }
    }
}

/// One shelf. Titles and lengths come one workout at a time, so only the rows on screen are asked for.
private struct TonalShelfView: View {
    var shelf: TonalShelf
    var day: DayKey?
    var copy: (CreatorDraft) -> Void
    @State private var shown = 20

    var body: some View {
        CardList {
            ForEach(shelf.workoutIDs.prefix(shown), id: \.self) { id in ShelfRow(id: id, day: day, copy: copy) }
            if shelf.workoutIDs.count > shown { Button("Show more") { shown += 20 } }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle(shelf.title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct ShelfRow: View {
    var id: String
    var day: DayKey?
    var copy: (CreatorDraft) -> Void
    @State private var detail: TonalWorkoutDetail?
    @State private var failed = false

    var body: some View {
        NavigationLink { TonalWorkoutPage(id: id, title: detail?.title, day: day, copy: copy) } label: {
            if let detail {
                TonalRow(title: detail.title, detail: TonalWorkoutPage.summary(detail))
            } else {
                Text(failed ? "Couldn't load this one" : "Loading").foregroundStyle(Color.muted)
            }
        }
        .task {
            guard detail == nil else { return }
            failed = false
            do { detail = try await TonalService.shared.workout(id) } catch { failed = !Task.isCancelled }
        }
    }
}

/// One of Tonal's workouts: put it on a day as it is, or edit a copy.
struct TonalWorkoutPage: View {
    @Environment(AppStore.self) private var store
    var id: String
    var title: String?
    var day: DayKey?
    var copy: (CreatorDraft) -> Void
    @State private var detail: TonalWorkoutDetail?
    @State private var movements: [TonalMovement]?
    @State private var problem: String?
    @State private var chosen: DayKey?
    @State private var placedOn: DayKey?
    @State private var replacing = false

    static func summary(_ d: TonalWorkoutDetail) -> String {
        [d.minutes.map { "\($0) min" }, d.level?.capitalized, d.targetArea?.capitalized].compactMap { $0 }.joined(separator: ", ")
    }

    private var on: DayKey { max(chosen ?? day ?? store.today, store.today) }
    private var made: TonalWorkoutDetail.Copy? { detail?.copy(movements: movements ?? []) }

    var body: some View {
        CardList {
            if let detail {
                Section {
                    Text(detail.title).font(.strong)
                    if !Self.summary(detail).isEmpty { Text(Self.summary(detail)).foregroundStyle(Color.muted) }
                }
                Section {
                    Picker("Day", selection: Binding(get: { on }, set: { chosen = $0 })) {
                        ForEach(Set((0..<14).map(store.today.adding) + [on]).sorted()) { d in Text(d == store.today ? "Today" : d.long).tag(d) }
                    }
                    Button(placedOn == on ? "On your plan" : "Put it on this day") { place(detail) }.disabled(placedOn == on || movements == nil && problem == nil)
                } footer: { Text("It goes on your plan exactly as Tonal made it, in place of a strength session that has no workout yet. Start it from your Tonal's own library.") }
                editing(detail)
                if let made { exercises(made) }
            } else { LoadingRow(problem: problem) { Task { await load() } } }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle(detail?.title ?? title ?? "Workout").navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder private func editing(_ d: TonalWorkoutDetail) -> some View {
        Section {
            Button("Edit a copy") { if CreatorDraftFile.resume(for: nil).workout == nil { hand(d) } else { replacing = true } }
                .disabled(made == nil)
                .confirmationDialog("Replace the workout you were making?", isPresented: $replacing, titleVisibility: .visible) {
                    Button("Replace it", role: .destructive) { hand(d) }
                } message: { Text("You left one unfinished in the workout creator.") }
        } footer: {
            if d.sets.isEmpty {
                Text("Tonal lists no sets for this one, so it can't be copied.")
            } else if let made {
                Text("A copy gets one number of reps for each exercise. Different reps per set, weight changes and drop sets are lost."
                     + (made.unknown > 0 ? " \(made.unknown) movement\(made.unknown == 1 ? "" : "s") Lilac doesn't know will be left out." : "")
                     + (made.guessedTimes ? " Tonal doesn't say how long some timed exercises last, so those start at 30 seconds." : ""))
            } else if movements == nil {
                Text(problem ?? "Loading Tonal's movements")
            } else {
                Text("Lilac doesn't know these movements, so it can't be copied.")
            }
        }
    }

    private func exercises(_ made: TonalWorkoutDetail.Copy) -> some View {
        let groups = made.exercises.groupNames
        return Section { ForEach(made.exercises) { ExerciseLine(pick: $0, group: groups[$0.id]) } } header: { Text("Exercises") } footer: { Text("Shown simply. On Tonal, reps can change from set to set.") }
    }

    private func load() async {
        problem = nil
        do {
            if detail == nil { detail = try await TonalService.shared.workout(id) }
            if movements == nil { movements = try await TonalService.shared.movements() }
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    private func place(_ d: TonalWorkoutDetail) {
        if store.put(tonals: d.activity(movements: movements ?? []), on: on) { placedOn = on }
    }

    private func hand(_ d: TonalWorkoutDetail) {
        guard let made else { return }
        var draft = CreatorDraft()
        draft.wish.minutes = min(180, max(10, d.minutes ?? 40))
        draft.workout = WorkoutCuration(name: d.title, exercises: made.exercises)
        (draft.sourceID, draft.day, draft.step) = (d.id, chosen ?? day, .curate)
        copy(draft)
    }
}

/// A Tonal program: follow it here by putting its workouts on days, or join it in Tonal's own app.
struct ProgramView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openURL) private var openURL
    var id: String
    var name: String
    /// When the calendar shows it began.
    var inferred: DayKey?
    @State private var program: TonalProgram?
    @State private var problem: String?
    @State private var note: String?
    @State private var chosen: DayKey?
    @State private var working = false
    @State private var switching = false
    @State private var stopping = false

    static func summary(_ p: TonalProgram) -> String {
        [p.level?.capitalized, p.weeks.map { "\($0) weeks" }, p.workoutsPerWeek.map { "\($0) workouts a week" }].compactMap { $0 }.joined(separator: ", ")
    }

    private var isFollowed: Bool { store.followedProgram?.id == id }
    /// Tonal's weeks begin on Monday, so that is where a new one starts.
    private var start: DayKey {
        if let chosen { return chosen }
        if let inferred { return inferred }
        return store.today.weekStart == store.today ? store.today : store.today.weekStart.adding(7)
    }

    var body: some View {
        CardList {
            if let program {
                Section {
                    Text(program.name).font(.strong)
                    if !Self.summary(program).isEmpty { Text(Self.summary(program)).foregroundStyle(Color.muted) }
                    if let about = program.about { Text(about).font(.body) }
                }
            }
            follow
            Section {
                Button("Join in the Tonal app", systemImage: "arrow.up.forward.app") {
                    openURL(URL(string: "tonal://")!) { opened in if !opened { note = "Lilac couldn't open Tonal. Open it yourself and look for \(name) under programs." } }
                }
            } footer: { Text(note ?? "Following here puts the workouts on your days. It doesn't join the program on Tonal.") }
            if let program { schedule(program) } else { Section { LoadingRow(problem: problem) { Task { await load() } } } }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder private var follow: some View {
        if isFollowed {
            Section {
                Text("Following since \(store.followedProgram?.started.long ?? "")")
                if let program { Button(working ? "Adding" : "Add any missing workouts") { go(program, from: store.followedProgram?.started ?? start) }.disabled(working) }
                Button("Stop following") { stopping = true }.foregroundStyle(Color.rose)
                    .confirmationDialog("Stop following \(name)?", isPresented: $stopping, titleVisibility: .visible) {
                        Button("Stop following", role: .destructive) { note = store.stopFollowing() ? nil : "Lilac couldn't save that. Try again." }
                    } message: { Text("Its workouts still ahead come off your plan. What you've done or edited stays.") }
            }
        } else if let program, !program.slots.isEmpty {
            Section {
                DatePicker("Starts", selection: Binding(get: { start.date(minute: 720) }, set: { chosen = DayKey($0) }),
                           in: store.today.adding(-364).date()...store.today.adding(364).date(minute: 720), displayedComponents: .date)
                Button(working ? "Putting it on your days" : "Follow in Lilac") { if store.followedProgram == nil { go(program, from: start) } else { switching = true } }
                    .disabled(working)
                    .confirmationDialog("Stop following \(store.followedProgram?.name ?? "the other program")?", isPresented: $switching, titleVisibility: .visible) {
                        Button("Follow \(name) instead", role: .destructive) { go(program, from: start) }
                    } message: { Text("The other program's workouts still ahead come off your plan.") }
            } footer: { Text("Takes the place of your usual strength sessions. Anything you planned yourself stays. Days that have passed are left alone.") }
        }
    }

    @ViewBuilder private func schedule(_ p: TonalProgram) -> some View {
        let slots = p.slots, from = isFollowed ? store.followedProgram?.started ?? start : start
        if slots.isEmpty { Text("Tonal doesn't say which days this program's workouts are for, so Lilac can't place them.").foregroundStyle(Color.muted) }
        let missing = p.sessions.count - slots.count
        if missing > 0, !slots.isEmpty { Text("\(missing) workout\(missing == 1 ? " has" : "s have") no day on Tonal and can't be placed.").font(.small).foregroundStyle(Color.muted) }
        ForEach(Dictionary(grouping: slots, by: \.week).sorted { $0.key < $1.key }, id: \.key) { week, slots in
            Section("Week \(week)") {
                ForEach(slots, id: \.self) { s in
                    TonalRow(title: s.session.title ?? "Workout \(s.session.number ?? 1)",
                             detail: ([from.adding(s.offset).long] + [s.session.minutes.map { "\($0) min" }].compactMap { $0 }).joined(separator: ", "))
                }
            }
        }
    }

    private func load() async {
        guard program == nil else { return }
        problem = nil
        do { program = try await TonalService.shared.program(id) } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    private func go(_ p: TonalProgram, from start: DayKey) {
        guard !working else { return }
        (working, note) = (true, nil)
        Task {
            defer { working = false }
            // The exercises are nice to have on the day. A workout that can't be read is still placed by its id.
            let movements = (try? await TonalService.shared.movements()) ?? []
            var details: [String: TonalWorkoutDetail] = [:]
            if !movements.isEmpty {
                for id in Set(p.slots.filter { start.adding($0.offset) >= store.today }.map(\.session.workoutID)).sorted().prefix(60) {
                    do { details[id] = try await TonalService.shared.workout(id) } catch ServiceError.offline { break } catch { continue }
                }
            }
            guard let changed = store.follow(p, from: start, details: details, movements: movements) else {
                note = "Lilac couldn't save all of it. Tap \"Add any missing workouts\" to finish."
                return
            }
            note = changed == 0 ? "Nothing to add: its workouts are in the past or already on your plan." : "On your plan. You can move any of its workouts in Week."
        }
    }
}
