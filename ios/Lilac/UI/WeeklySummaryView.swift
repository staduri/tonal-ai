import LilacCore
import SwiftUI

/// Where the weekly summary notification lands. Also opened from Progress.
struct WeeklySummaryView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var health = TrendsHealth.shared
    @State private var week: DayKey
    @State private var review: WeekReview?
    @State private var suggestions: [DayKey: AI.Review] = [:]
    @State private var asking = false
    @State private var problem: String?
    @State private var sharing: ShareSubject?

    init(week: DayKey) { _week = State(initialValue: week.weekStart) }

    private struct ReviewKey: Equatable { var week: DayKey, input: TrendInput }
    private struct LoadKey: Equatable { var today: DayKey, active: Bool }

    private var earliest: DayKey { min(store.days.keys.min()?.weekStart ?? week, store.today.weekStart) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if let review, review.start == week {
                    if let lead = lead(review) { hero(lead) }
                    if review.isEmpty, health.finished { empty(review) } else { content(review) }
                }
                // The page's own shape stands in while it waits. Once the week is worked out, only Apple Health's part still waits.
                if review?.start != week { SummaryPlaceholder(whole: true) } else if !health.finished { SummaryPlaceholder(whole: false) }
            }
            .padding(Space.edge)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.canvas)
        .navigationTitle("Weekly summary")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let review, review.start == week, review.summary.isWorthSharing {
                    Button("Share this week", systemImage: "square.and.arrow.up") { sharing = .week(week) }
                }
            }
        }
        .sheet(item: $sharing) { ShareCardView(subject: $0) }
        .task(id: LoadKey(today: store.today, active: phase == .active)) {
            if phase == .active { await health.load(today: store.today) }
        }
        .task(id: ReviewKey(week: week, input: store.weekInput(health.readings))) {
            let (week, input) = (week, store.weekInput(health.readings))
            let new = await Task.detached(priority: .userInitiated) { WeeklyCheck.review(week, input) }.value
            if !Task.isCancelled { review = new }
        }
    }

    private var header: some View {
        HStack {
            step("Week before", "chevron.left", -7).disabled(week <= earliest)
            VStack(spacing: 0) {
                Text("\(week.brief) to \(week.adding(6).brief)").font(.heading).multilineTextAlignment(.center)
                if store.today <= week.adding(6) { Text("So far").font(.small).foregroundStyle(Color.muted) }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            step("Week after", "chevron.right", 7).disabled(week >= store.today.weekStart)
        }
    }

    private func step(_ title: String, _ symbol: String, _ days: Int) -> some View {
        Button {
            week = week.adding(days)
            problem = nil
        } label: { Image(systemName: symbol).font(.strong).frame(width: Space.touch, height: Space.touch).contentShape(.rect) }
            .accessibilityLabel(title)
    }

    private func empty(_ r: WeekReview) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text(r.isOver ? "Nothing was logged this week" : "Nothing logged yet this week").font(.strong)
                Text("Once you tick off workouts, walks or meals, this page shows what went well, what to look at, your totals, and how they compare with the week before.")
                    .foregroundStyle(Color.muted)
            }
        }
    }

    @ViewBuilder private func content(_ r: WeekReview) -> some View {
        // The first one already stands at the top.
        let well = Array(r.rewards.dropFirst()), look = r.rewards.isEmpty ? Array(r.warnings.dropFirst()) : r.warnings
        if !well.isEmpty { facts("Also went well", well, "checkmark.circle.fill", .lavender) }
        if !look.isEmpty { facts(r.rewards.isEmpty ? "Also worth a look" : "Worth a look", look, "exclamationmark.circle.fill", .honey) }
        if !r.still.isEmpty {
            Card { Text(r.still.joined(separator: ". ") + ".").foregroundStyle(Color.muted) }
        } else if r.rewards.isEmpty, r.warnings.isEmpty, health.finished {
            Card { Text(!r.isUsed ? (r.isOver ? "Nothing was logged this week." : "Nothing logged yet this week.") : r.isOver ? "Nothing new stood out this week." : "Nothing new stands out so far.").foregroundStyle(Color.muted) }
        }
        if !r.activities.isEmpty { activity(r) }
        // Someone who only tracks workouts shouldn't read "0 of 7".
        if r.summary.foodDays > 0 { food(r) }
        if r.weight != nil || !r.trends.isEmpty { body(r) }
        if !r.changes.isEmpty { comparison(r) }
        suggestion(r)
    }

    /// What to read first: the best news, otherwise the first thing worth a look. Never a grade.
    private func lead(_ r: WeekReview) -> WeekFact? { r.rewards.first ?? r.warnings.first }

    private func hero(_ f: WeekFact) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(f.text).font(.hero).foregroundStyle(Color.ink)
            if let detail = f.detail { Text(detail).foregroundStyle(Color.muted) }
            if let tip = f.tip { Text(tip) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title)
            Card { VStack(alignment: .leading, spacing: 16, content: content) }
        }
    }

    private func facts(_ title: String, _ all: [WeekFact], _ symbol: String, _ color: Color) -> some View {
        section(title) {
            ForEach(all) { f in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(f.text).font(.strong)
                        if let detail = f.detail { Text(detail).font(.small).foregroundStyle(Color.muted) }
                        if let tip = f.tip { Text(tip).font(.body) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func activity(_ r: WeekReview) -> some View {
        section("Activity") {
            ForEach(r.activities) { a in
                // Untimed ones matter only beside minutes that would otherwise look complete.
                line(a.kind.name, "\(a.done) of \(a.planned)", note: [a.minutes.map { "\($0.formatted()) min" }, a.minutes != nil && a.untimed > 0 ? "\(a.untimed) without a recorded time" : nil].compactMap { $0 }.joined(separator: ", "))
            }
        }
    }

    private func food(_ r: WeekReview) -> some View {
        let s = r.summary, target = store.profile.target
        return section("Food") {
            if let days = s.foodDaysText { line("Days with food logged", days) }
            if let f = r.food {
                line("Calories a day", kcal(f.average.kcal), note: "Target \(kcal(target.kcal))")
                line("Protein a day", "\(Int(f.average.protein.rounded())) g", note: "Target \(Int(target.protein.rounded())) g")
            }
            if s.extrasKcal > 0 { line("Extras, in total", kcal(s.extrasKcal)) }
            if let f = r.food {
                Text((f.days < s.foodDays ? "Averages use only the \(f.days) finished \(f.days == 1 ? "day" : "days") with every meal logged or skipped and all calories known." : "Averages use logged days only.")
                     + (r.start < store.today.weekStart ? " Targets are the ones you have now." : ""))
                    .font(.small).foregroundStyle(Color.muted)
            }
        }
    }

    private func body(_ r: WeekReview) -> some View {
        section("Weight and trends") {
            if let w = r.weight { line("Average weight", w.text, note: "\(w.readings) \(w.readings == 1 ? "weigh-in" : "weigh-ins")") }
            ForEach(r.trends) { f in
                if let c = f.comparison {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(f.sentence)
                        Text("\(f.metric.text(c.recent)) on average since \(c.recentFrom.brief), \(f.metric.text(c.earlier)) before").font(.small).foregroundStyle(Color.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func comparison(_ r: WeekReview) -> some View {
        section(r.isOver || r.summary.elapsedDays == 7 ? "Compared with the week before" : "Compared with the same days last week") {
            ForEach(r.changes) { c in
                ViewThatFits(in: .horizontal) {
                    HStack { Text(c.name); Spacer(minLength: 12); change(c) }
                    VStack(alignment: .leading, spacing: 0) { Text(c.name); change(c) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(c.name): \(c.now), \(c.before) before")
            }
        }
    }

    private func change(_ c: WeekChange) -> some View {
        HStack(spacing: 8) {
            Text(c.before).foregroundStyle(Color.muted)
            Image(systemName: "arrow.right").font(.small).foregroundStyle(Color.muted)
            Text(c.now)
        }
        .monospacedDigit()
    }

    private func line(_ a: String, _ b: String, note: String = "") -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) { Text(a); Spacer(minLength: 12); Text(b).monospacedDigit() }
            if !note.isEmpty { Text(note).font(.small).foregroundStyle(Color.muted) }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: One change, from DeepSeek

    @ViewBuilder private func suggestion(_ r: WeekReview) -> some View {
        if let s = suggestions[r.start] {
            section("One change to try") {
                Text(s.headline).font(.strong)
                ForEach(s.wins, id: \.self) { Label($0, systemImage: "checkmark").font(.body) }
                Text(s.change).font(.body)
            }
        } else if DeepSeekService.shared.isConnected, r.summary.loggedDays > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Button(asking ? "Thinking" : "Suggest one change") { suggest(r) }.buttonStyle(SoftButton()).disabled(asking)
                Text("Sends only the week's activity and food totals to DeepSeek.").font(.small).foregroundStyle(Color.muted)
                if let problem { Text(problem).font(.small).foregroundStyle(Color.rose) }
            }
        }
    }

    private func suggest(_ r: WeekReview) {
        asking = true
        problem = nil
        Task {
            defer { asking = false }
            do {
                suggestions[r.start] = try await DeepSeekService.shared.ask(AI.reviewPrompt(r.facts(target: store.profile.target)), parse: AI.parseReview)
            } catch { if week == r.start { problem = error.localizedDescription } }
        }
    }
}

struct SummaryReminderSection: View {
    @Binding var options: ReminderOptions
    var body: some View {
        Section {
            Toggle("Weekly summary", isOn: $options.summary)
            if options.summary {
                Picker("Day", selection: $options.summaryWeekday) { ForEach(Weekday.allCases) { Text($0.name).tag($0) } }
                    .accessibilityLabel("Weekly summary day")
                MinutePicker(title: "Time", minute: $options.summaryMinute)
            }
        } footer: {
            if options.summary {
                Text(options.summaryWeekday == .sunday ? "Looks back on the week ending that day. It can come a little later to keep clear of other reminders."
                                                       : "Looks back on the week before, Monday to Sunday. It can come a little later to keep clear of other reminders.")
            }
        }
    }
}

/// The summary's hero and a section, greyed out, while the week is worked out.
struct SummaryPlaceholder: View {
    /// The whole page, or only the Apple Health section below a week already shown.
    var whole = true
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if whole {
                VStack(alignment: .leading, spacing: 8) {
                    Text("You did most of your plan this week").font(.hero)
                    Text("3 strength sessions and 2 walks.")
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(whole ? "Activity" : "Weight and trends")
                Card {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(0..<(whole ? 4 : 2), id: \.self) { _ in
                            HStack { Text("Strength sessions"); Spacer(); Text("3 of 3") }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .skeleton(whole ? "Working out the week" : "Reading Apple Health")
    }
}
