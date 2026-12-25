import LilacCore
import SwiftUI

/// The usual week as it is now, what was really eaten and done lately, what could become the usual week, and one tap to have something again.
struct UsualsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var window = Usuals.Window.month
    @State private var last: Change?

    /// The latest thing done here, so one tap can take it back.
    private struct Change {
        var text: String
        var undo: @MainActor () -> Void
    }

    var body: some View {
        let u = Usuals(days: store.days.values, today: store.today, window: window)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                current
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("What you've really had")
                    Picker("How far back", selection: $window) { ForEach(Usuals.Window.allCases) { Text($0.name).tag($0) } }
                        .pickerStyle(.segmented)
                    Text(basis(u)).font(.footnote).foregroundStyle(Color.muted)
                }
                if u.loggedDays > 0 {
                    UsualsSummaryCard(usuals: u)
                    suggestions(u)
                    ForEach(u.slots) { slot($0) }
                    extras(u)
                    activities(u)
                }
            }
            .padding(.horizontal, Space.edge)
            .padding(.bottom, 32)
        }
        .background(Color.canvas)
        .navigationTitle("Your usuals").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { if let last { bar(last) } }
        .animation(.snappy, value: last?.text)
        // The planning reminder opens next week, which would otherwise stay hidden behind this screen.
        .onChange(of: Router.shared.planNextWeek) { _, plan in if plan { dismiss() } }
    }

    // MARK: The usual week now

    @ViewBuilder private var current: some View {
        let week = store.usualWeek
        let meals = week.meals.filter { !$0.items.isEmpty }, days = Weekday.allCases.filter { !week.activities(on: $0).isEmpty }
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Your usual week")
            if meals.isEmpty, days.isEmpty {
                Text("Nothing here yet. Make a meal your usual in Meals, or a day's activities in Week, and it fills in from then on.").font(.footnote).foregroundStyle(Color.muted)
            }
            if !meals.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(meals) { m in
                            usual(m.title.map { "\(m.slot.name), \($0)" } ?? m.slot.name, m.items.map { "\($0.name) \(amount($0.quantity, $0.unit))" })
                            if m.id != meals.last?.id { Divider() }
                        }
                    }
                }
            }
            if !days.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(days) { d in
                            usual(d.name, week.activities(on: d).map { "\($0.title) \($0.minutes) min" })
                            if d != days.last { Divider() }
                        }
                    }
                }
            }
        }
    }

    private func usual(_ title: String, _ what: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(what.joined(separator: ", ")).font(.footnote).foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private func basis(_ u: Usuals) -> String {
        guard u.loggedDays > 0 else { return "Nothing logged in the \(window.rawValue) days before today. Tick off meals and activities, and what you usually have shows up here." }
        return "Based on \(u.loggedDays) logged day\(u.loggedDays == 1 ? "" : "s") of the \(window.rawValue) before today. Days and meals you didn't log are left out."
    }

    private func bar(_ change: Change) -> some View {
        HStack(spacing: 12) {
            Text(change.text).font(.subheadline)
            Spacer(minLength: 0)
            Button("Undo") { change.undo(); last = nil }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            Button("Close", systemImage: "xmark") { last = nil }.labelStyle(.iconOnly).font(.footnote).foregroundStyle(Color.muted).frame(width: 36, height: 44)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(Color.lavenderSoft, in: .rect(cornerRadius: 14))
        .padding(.horizontal, Space.edge).padding(.bottom, 8)
    }

    private func say(_ text: String, undo: @escaping @MainActor () -> Void) {
        // A failed save already shows its own alert, so don't also say it worked.
        guard store.problem == nil else { return }
        last = Change(text: text, undo: undo)
        AccessibilityNotification.Announcement(text).post()
    }

    // MARK: Suggestions

    @ViewBuilder private func suggestions(_ u: Usuals) -> some View {
        let meals = u.mealSuggestions(for: store.usualWeek), days = u.activitySuggestions(for: store.usualWeek)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Suggested usuals")
            if meals.isEmpty, days.isEmpty {
                Text(u.slots.contains { $0.meals >= Usuals.enoughMeals } || u.weekdays.contains { $0.logged >= Usuals.enoughWeekdays }
                    ? "No changes to suggest from these days."
                    : "Suggestions start at \(Usuals.enoughMeals) logged meals of one kind, or \(Usuals.enoughWeekdays) logged days on the same weekday.")
                    .font(.footnote).foregroundStyle(Color.muted)
            } else {
                ForEach(meals) { s in
                    card(s.meal.slot.name, s.changes, kept: s.kept, button: "Make this my usual \(s.meal.slot.name.lowercased())") { accept(s) }
                }
                ForEach(days) { s in
                    card(s.weekday.name, s.changes, kept: s.kept, button: "Make this my usual \(s.weekday.name)") { accept(s) }
                }
                Text("This changes your usual week, and today and the days ahead where they still follow it.").font(.footnote).foregroundStyle(Color.muted)
            }
        }
    }

    private func card(_ title: String, _ changes: [UsualChange], kept: [String], button: String, accept: @escaping () -> Void) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                ForEach(changes) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: c.kind.symbol).foregroundStyle(Color.lavender).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(c.kind.verb) \(c.text)")
                            Text(c.evidence).font(.footnote).foregroundStyle(Color.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if !kept.isEmpty { Text("Stays the same: \(kept.joined(separator: ", "))").font(.footnote).foregroundStyle(Color.muted) }
                Button(button, systemImage: "repeat", action: accept).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
        }
    }

    private func accept(_ s: MealSuggestion) {
        let slot = s.meal.slot, old = store.usualWeek.meals.first { $0.slot == slot } ?? Meal(slot: slot, items: [])
        store.setUsualWeek(store.usualWeek.replacing(s.meal))
        say("Your usual \(slot.name.lowercased()) is changed.") { store.setUsualWeek(store.usualWeek.replacing(old)) }
    }

    private func accept(_ s: ActivitySuggestion) {
        let old = store.usualWeek.activities(on: s.weekday)
        store.setUsualWeek(store.usualWeek.replacing(s.activities, on: s.weekday))
        say("Your usual \(s.weekday.name) is changed.") { store.setUsualWeek(store.usualWeek.replacing(old, on: s.weekday)) }
    }

    // MARK: Food

    private func slot(_ s: Usuals.Slot) -> some View {
        let thing = s.slot.name.lowercased(), record = store.day(store.today)
        let foods = Array(s.foods.prefix(5)), past = s.pastMeals.filter { $0.items.count > 1 }.prefix(3)
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(s.slot.name)
            Card {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(foods) { f in
                        let reuse = MealReuse(adding: [f.item], to: s.slot, of: record)
                        row(f.item.name, "Typically \(amount(f.item.quantity, f.item.unit)), in \(Usuals.count(f.times, of: s.meals, thing))",
                            action: "Add \(f.item.name) to today's \(thing)", isThere: reuse == nil) { use(reuse, "\(f.item.name) is on today's \(thing).") }
                        if f.id != foods.last?.id { Divider() }
                    }
                }
            }
            if !past.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Have a whole \(thing) again").font(.subheadline).foregroundStyle(Color.muted).padding(.bottom, 4)
                        ForEach(past) { p in
                            let reuse = MealReuse(p, in: s.slot, of: record, usual: store.usualWeek)
                            let names = p.items.map(\.name).joined(separator: ", ")
                            row(p.title ?? names, (p.title == nil ? "" : names + ". ") + "Last on \(p.day.brief)\(p.times > 1 ? ", \(p.times) times" : "")",
                                action: "Have \(p.title ?? names) today", isThere: reuse == nil) { use(reuse, "It's on today's \(thing).") }
                            if p.id != past.last?.id { Divider() }
                        }
                    }
                }
            }
        }
    }

    private func use(_ reuse: MealReuse?, _ text: String) {
        guard let reuse else { return }
        let day = store.today
        store.edit(day) { reuse.apply(to: &$0) }
        say("\(text) Tick it when you've had it.") { store.edit(day) { reuse.undo(in: &$0) } }
    }

    @ViewBuilder private func extras(_ u: Usuals) -> some View {
        let often = Array(u.extras.filter { $0.days >= 2 }.prefix(5))
        if !often.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Frequent extras")
                Card {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(often) { e in
                            row(e.food.name, [e.food.amount, kcal(e.food.macros.kcal), "on \(Usuals.count(e.days, of: u.loggedDays, "day"))"].filter { !$0.isEmpty }.joined(separator: ", "),
                                action: "Log \(e.food.name) as an extra today", isThere: false) { log(e.food) }
                            if e.id != often.last?.id { Divider() }
                        }
                    }
                }
            }
        }
    }

    private func log(_ food: ExtraFood) {
        let day = store.today
        var copy = food
        copy.id = UUID()
        store.addExtras([copy], on: day)
        say("\(food.name) is logged as eaten today.") { store.edit(day) { $0.extras.removeAll { $0.id == copy.id } } }
    }

    private func row(_ title: String, _ detail: String, action: String, isThere: Bool, add: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(Color.muted)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if isThere {
                Text("On today").font(.footnote).foregroundStyle(Color.muted)
            } else {
                Button(action, systemImage: "plus.circle", action: add).labelStyle(.iconOnly).font(.title2).frame(width: 44, height: 44).contentShape(.rect)
            }
        }
        .padding(.vertical, 6).frame(minHeight: 52)
    }

    // MARK: Activities

    @ViewBuilder private func activities(_ u: Usuals) -> some View {
        if !u.weekdays.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Activities")
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(u.weekdays) { d in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(d.weekday.name).font(.subheadline).foregroundStyle(Color.muted)
                                ForEach(d.activities) { a in
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        Image(systemName: a.activity.kind.symbol).font(.footnote).foregroundStyle(Color.lavender).accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(Usuals.name(a.activity, a.isRepeat))
                                            Text("On \(Usuals.count(a.times, of: d.logged, d.weekday.name))").font(.footnote).foregroundStyle(Color.muted)
                                        }
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                            if d.id != u.weekdays.last?.id { Divider() }
                        }
                    }
                }
            }
        }
    }
}

private extension UsualChange.Kind {
    var verb: String {
        switch self {
        case .add: "Add"
        case .change: "Change"
        case .remove: "Take out"
        }
    }
    var symbol: String {
        switch self {
        case .add: "plus.circle"
        case .change: "arrow.left.arrow.right.circle"
        case .remove: "minus.circle"
        }
    }
}

/// Lilac's own summary, or DeepSeek's wording of the same counts once asked for.
private struct UsualsSummaryCard: View {
    @Environment(AppStore.self) private var store
    @State private var writer = UsualsWriter.shared
    var usuals: Usuals

    var body: some View {
        let facts = usuals.facts, answer = writer.answers[facts], busy = writer.asking.contains(facts)
        let _ = store.connectionsVersion
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text(usuals.isEnough ? answer ?? usuals.summary : usuals.summary).fixedSize(horizontal: false, vertical: true)
                if usuals.isEnough, facts.count >= 2 {
                    if answer != nil {
                        Text("Put together by DeepSeek. The counts are Lilac's.").font(.footnote).foregroundStyle(Color.muted)
                    } else if DeepSeekService.shared.isConnected {
                        Button { writer.ask(facts) } label: {
                            HStack(spacing: 8) { Text(busy ? "Summarizing" : "Summarize with DeepSeek"); if busy { ProgressView() } }
                        }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44).disabled(busy)
                        Text("Sends only food names, typical amounts, activities and how often each came up.").font(.footnote).foregroundStyle(Color.muted)
                        if let problem = writer.problems[facts] { Text("\(problem) This is Lilac's own summary.").font(.footnote).foregroundStyle(Color.rose) }
                    }
                }
            }
        }
    }
}

/// Keeps answers for the session only, filed under the exact facts they describe, so new logging never shows an old one.
@MainActor @Observable
private final class UsualsWriter {
    static let shared = UsualsWriter()
    private(set) var answers: [[String]: String] = [:]
    private(set) var asking: Set<[String]> = []
    private(set) var problems: [[String]: String] = [:]

    func ask(_ facts: [String]) {
        guard answers[facts] == nil, asking.insert(facts).inserted else { return }
        problems[facts] = nil
        Task {
            defer { asking.remove(facts) }
            do {
                answers[facts] = try await DeepSeekService.shared.ask(AI.usualsPrompt(facts)) { try AI.parseUsuals($0, facts: facts) }
            } catch {
                problems[facts] = error.localizedDescription
            }
        }
    }
}
