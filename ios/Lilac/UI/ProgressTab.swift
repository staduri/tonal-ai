import Charts
import LilacCore
import SwiftUI

struct ProgressTab: View {
    @Environment(AppStore.self) private var store
    @State private var measuring: BodyMeasurement?
    @State private var adding = false
    @State private var showsAll = false
    @State private var range = 90
    @State private var sharing: ShareSubject?
    @State private var router = Router.shared
    @Environment(\.dynamicTypeSize) private var textSize

    private var weights: [BodyPoint] {
        let typed = store.measurements.compactMap { m in m.weightKg.map { BodyPoint(day: m.day, value: $0) } }
        let fromHealth = Set(store.health.weight.map(\.day))
        return (store.health.weight + typed.filter { !fromHealth.contains($0.day) }).sorted { $0.day < $1.day }
    }
    private var navy: [BodyPoint] {
        store.measurements.compactMap { m in m.navyBodyFat(sex: store.profile.sex, heightCm: store.profile.heightCm).map { BodyPoint(day: m.day, value: $0) } }.sorted { $0.day < $1.day }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Picker("Range", selection: $range) {
                        Text("3 months").tag(90); Text("1 year").tag(365); Text("All").tag(36_500)
                    }
                    .pickerStyle(.segmented)
                    weightCard
                    fatCard
                    energyCard
                    weekCard
                    HistoryLink()
                    measurementsCard
                    ProgressPhotosCard()
                }
                .padding(Space.edge)
            }
            .background(Color.canvas)
            .navigationTitle("Progress").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Add measurements", systemImage: "plus") { adding = true } } }
            .navigationDestination(item: $router.summary) { WeeklySummaryView(week: $0.week).id($0.id) }
            .sheet(isPresented: $adding) { MeasureSheet() }
            .sheet(item: $measuring) { MeasureSheet(existing: $0) }
            .sheet(item: $sharing) { ShareCardView(subject: $0) }
        }
    }

    private func inRange(_ p: [BodyPoint]) -> [BodyPoint] { p.filter { $0.day >= store.today.adding(-range) } }

    /// The automatic range draws upside down when every value is close together.
    private func span(_ values: [Double]) -> ClosedRange<Double> {
        let low = values.min() ?? 0, high = values.max() ?? 1
        return (low - 1).rounded(.down)...(high + 1).rounded(.up)
    }

    private var weightCard: some View {
        let shown = inRange(weights), smooth = inRange(Trend.smoothed(weights))
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Weight")
            Card {
                VStack(alignment: .leading, spacing: 16) {
                    if let now = Trend.smoothed(weights).last {
                        HStack(alignment: .firstTextBaseline) {
                            Text(now.value.formatted(.number.precision(.fractionLength(1)))).font(.hero)
                            Text("kg").foregroundStyle(Color.muted)
                            Spacer()
                            if let g = store.profile.goalWeightKg { Text("Goal \(g.formatted()) kg").font(.small).foregroundStyle(Color.muted) }
                        }
                        Text(pace(now)).font(.small).foregroundStyle(Color.muted)
                    }
                    if shown.isEmpty {
                        Text(weights.isEmpty ? "Step on your Hume scale and let its app share with Apple Health, or add a weight here." : "No readings in this range.").foregroundStyle(Color.muted)
                    } else if shown.count > 1 {
                        Chart {
                            ForEach(shown) { PointMark(x: .value("Day", $0.day.date(minute: 720)), y: .value("kg", $0.value)).symbolSize(18).foregroundStyle(Color.lavender.opacity(0.35)) }
                            ForEach(smooth) { LineMark(x: .value("Day", $0.day.date(minute: 720)), y: .value("kg", $0.value)).lineStyle(.init(lineWidth: 2.5, lineCap: .round)).foregroundStyle(Color.lavender) }
                            if let g = store.profile.goalWeightKg {
                                RuleMark(y: .value("Goal", g)).lineStyle(.init(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.muted)
                            }
                        }
                        .chartYScale(domain: span(shown.map(\.value) + [store.profile.goalWeightKg].compactMap { $0 }))
                        .chartXAxis { monthAxis(shown.map(\.day)) }
                        .frame(height: 190)
                        .accessibilityLabel("Weight over time")
                    }
                }
            }
        }
    }

    private func pace(_ now: BodyPoint) -> String {
        guard let perWeek = Trend.perWeek(weights, asOf: store.today) else { return "7-day average. A pace shows after a few weigh-ins over two weeks." }
        return Trend.pace(perWeek, current: now.value, goal: store.profile.goalWeightKg, from: store.today)
    }

    @ViewBuilder private var energyCard: some View {
        if let e = EnergyCheck(days: Array(store.days.values), weights: weights, profile: store.profile, today: store.today) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Calorie target")
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("You burn about \(kcal((e.burn / 10).rounded() * 10)) a day.").font(.strong)
                        Text("Worked out from \(e.loggedDays) logged days and how your weight moved.").font(.small).foregroundStyle(Color.muted)
                        if e.isWorthChanging(store.profile.kcalTarget) {
                            Button("Change target from \(Int(store.profile.kcalTarget)) to \(Int(e.suggested))") {
                                var p = store.profile
                                p.kcalTarget = e.suggested
                                store.setProfile(p)
                            }
                            .buttonStyle(SoftButton())
                        } else { Text("Your target of \(Int(store.profile.kcalTarget)) still fits.").font(.body) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var fatCard: some View {
        // A line needs two readings. A source with nothing drawn gets no colour, no legend and no note.
        let scale = inRange(store.health.bodyFat).count > 1 ? inRange(store.health.bodyFat) : [], tape = inRange(navy)
        let sources = [("Scale", Color.lavender, scale), ("Tape", Color.honey, tape)].filter { !$0.2.isEmpty }
        if scale.count > 1 || tape.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Body fat")
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Chart {
                            ForEach(scale) { p in
                                LineMark(x: .value("Day", p.day.date(minute: 720)), y: .value("%", p.value), series: .value("Source", "Scale")).foregroundStyle(by: .value("Source", "Scale"))
                            }
                            ForEach(tape) { p in
                                LineMark(x: .value("Day", p.day.date(minute: 720)), y: .value("%", p.value), series: .value("Source", "Tape")).foregroundStyle(by: .value("Source", "Tape"))
                                PointMark(x: .value("Day", p.day.date(minute: 720)), y: .value("%", p.value)).foregroundStyle(by: .value("Source", "Tape")).symbolSize(24)
                            }
                        }
                        .chartForegroundStyleScale(domain: sources.map(\.0), range: sources.map(\.1))
                        .chartYScale(domain: span((scale + tape).map(\.value)))
                        .chartXAxis { monthAxis((scale + tape).map(\.day)) }
                        .frame(height: 150)
                        if !scale.isEmpty, !tape.isEmpty {
                            Text("The scale and the tape formula measure differently. Compare each with itself.").font(.small).foregroundStyle(Color.muted)
                        }
                    }
                }
            }
        }
    }

    /// Dates under a chart, spaced so none is cut short, even at the largest text sizes.
    private func monthAxis(_ days: [DayKey]) -> some AxisContent {
        let (unit, count) = axisStride(days)
        return AxisMarks(values: .stride(by: unit, count: count)) { _ in
            AxisGridLine()
            AxisValueLabel(format: unit == .weekOfYear ? .dateTime.month(.abbreviated).day() : count >= 12 ? .dateTime.year() : .dateTime.month(.abbreviated))
        }
    }

    /// About three to five labels across whatever the chart shows: weeks under about six weeks, else months.
    /// Big text gets half as many, except where three short labels still fit.
    private func axisStride(_ days: [DayKey]) -> (Calendar.Component, Int) {
        guard let first = days.min(), let last = days.max() else { return (.month, 1) }
        let span = first.date().distance(to: last.date()) / 86_400
        let big = textSize.isAccessibilitySize
        if span < 45 { return (.weekOfYear, big ? 2 : 1) }
        let months = span <= 125 ? 1 : span <= 400 ? 3 : span <= 800 ? 6 : 12
        return (.month, big && months > 1 ? months * 2 : months)
    }

    private var summary: WeekSummary { WeeklyCheck.summary(days: store.today.week.compactMap { store.days[$0] }, today: store.today) }

    private var weekCard: some View {
        let s = summary
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle("This week")
                Spacer()
                if s.isWorthSharing {
                    Button("Share", systemImage: "square.and.arrow.up") { sharing = .week(store.today.weekStart) }.font(.strong).frame(minHeight: Space.touch)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 16) {
                    // Only what was planned: "0 of 0" reads like a failure.
                    if s.sessionsPlanned + s.cardioPlanned + s.walksPlanned + s.otherPlanned > 0 { line("Days on plan, rest included", "\(s.daysOnPlan) of \(s.elapsedDays)") }
                    if s.sessionsPlanned > 0 { line("Strength", "\(s.sessionsDone) of \(s.sessionsPlanned)") }
                    if s.cardioPlanned > 0 { line("Cardio", "\(s.cardioDone) of \(s.cardioPlanned)") }
                    if s.walksPlanned > 0 { line("Dog walks", "\(s.walksDone) of \(s.walksPlanned)") }
                    if s.otherPlanned > 0 { line("Other activities", "\(s.otherDone) of \(s.otherPlanned)") }
                    if let days = s.foodDaysText { line("Days with food logged", days) }
                    if let k = s.averageKcal, let p = s.averageProtein { line("Average on fully logged days", "\(kcal(k)), \(Int(p)) g protein") }
                    if s.extrasKcal > 0 { line("Extras", kcal(s.extrasKcal)) }
                    if s.sessionsPlanned + s.cardioPlanned + s.walksPlanned + s.otherPlanned > 0 || s.hasFood { Divider() }
                    Button { router.summary = .init(week: store.today.weekStart) } label: {
                        HStack {
                            Text("Weekly summary").foregroundStyle(Color.lavender)
                            Spacer()
                            Image(systemName: "chevron.right").font(.small).foregroundStyle(Color.muted).accessibilityHidden(true)
                        }
                        .frame(minHeight: Space.touch).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func line(_ a: String, _ b: String) -> some View {
        HStack { Text(a); Spacer(); Text(b).foregroundStyle(Color.muted).monospacedDigit() }.accessibilityElement(children: .combine)
    }

    private var measurementsCard: some View {
        // Newest first. The photos sit below, so a long list stays folded.
        let shown = showsAll ? store.measurements : Array(store.measurements.prefix(4))
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Measurements")
            if store.measurements.isEmpty {
                Button("Add your first measurements", systemImage: "plus") { adding = true }.buttonStyle(SoftButton())
            } else {
                Card {
                    VStack(spacing: 0) {
                        ForEach(shown) { m in
                            Button { measuring = m } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(m.day.date(minute: 720).formatted(date: .abbreviated, time: .omitted) + (m.dateEstimated ? " (about)" : ""))
                                        let tape = BodyMeasurement.fields.compactMap { f in m[keyPath: f.path].map { "\(f.name) \($0.formatted())" } }.prefix(3)
                                        if !tape.isEmpty { Text(tape.joined(separator: ", ")).font(.small).foregroundStyle(Color.muted) }
                                        PhotoCountLine(measurement: m.id)
                                    }
                                    Spacer()
                                    if let w = m.weightKg { Text("\(w.formatted()) kg").foregroundStyle(Color.muted) }
                                }
                                .padding(.vertical, 8).frame(minHeight: 56).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            if m.id != shown.last?.id { Divider() }
                        }
                        if store.measurements.count > 4 {
                            Divider()
                            Button(showsAll ? "Show fewer" : "Show all \(store.measurements.count)") { showsAll.toggle() }
                                .foregroundStyle(Color.lavender).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}

/// Only the weight, for the morning card when Apple Health has no new reading.
struct WeightSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("health.asked") private var healthAsked = false
    var day: DayKey
    @State private var weight: Double?
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            CardForm {
                Section { OptionalNumber(title: "Weight", unit: "kg", value: $weight).focused($typing) } footer: {
                    if healthAsked { Text("Apple Health has no new weigh-in yet. If your scale's app adds one later, that one is used.") }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle(day == store.today ? "Your weight" : "Weight, \(day.brief)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button("Save", action: save).buttonStyle(FilledButton()).disabled(!(weight.map { (20...400).contains($0) } ?? false)).padding(Space.edge)
            }
            .onAppear { typing = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        // Joins what was already measured that day.
        var m = store.measurements.first { $0.day == day } ?? BodyMeasurement(day: day)
        m.weightKg = weight
        store.setMeasurement(m)
        dismiss()
    }
}

struct MeasureSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var m: BodyMeasurement
    @State private var photos: [PhotoAngle: Data] = [:]
    @State private var problem: String?
    @State private var confirmDelete = false
    private let isNew: Bool

    init(existing: BodyMeasurement? = nil) {
        isNew = existing == nil
        _m = State(initialValue: existing ?? BodyMeasurement(day: DayKey(.now)))
    }

    private var isEmpty: Bool { m.weightKg == nil && BodyMeasurement.fields.allSatisfy { m[keyPath: $0.path] == nil } }
    private var hasSavedPhotos: Bool { !PhotoStore.shared.current(m.id).isEmpty }

    var body: some View {
        NavigationStack {
            CardForm {
                DatePicker("Date", selection: Binding(get: { m.day.date(minute: 720) }, set: { m.day = DayKey($0); m.dateEstimated = false }), in: ...Date.now, displayedComponents: .date)
                Section { OptionalNumber(title: "Weight", unit: "kg", value: $m.weightKg) } footer: { Text("Weigh-ins on your Hume scale come in through Apple Health.") }
                Section {
                    ForEach(BodyMeasurement.fields, id: \.name) { f in OptionalNumber(title: f.name, unit: "cm", value: Binding(get: { m[keyPath: f.path] }, set: { m[keyPath: f.path] = $0 })) }
                } header: { Text("Tape") } footer: {
                    if let bf = m.navyBodyFat(sex: store.profile.sex, heightCm: store.profile.heightCm) { Text("Tape formula body fat: \(bf.formatted(.number.precision(.fractionLength(1))))%") }
                }
                MeasurePhotosSection(measurement: m.id, photos: $photos)
                if !isNew {
                    Button("Delete", role: .destructive) { if hasSavedPhotos { confirmDelete = true } else { store.deleteMeasurement(m); dismiss() } }
                        .confirmationDialog("Delete these measurements and their photos?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("Delete measurements and photos", role: .destructive) { store.deleteMeasurement(m); dismiss() }
                        } message: { Text("The photos can't be brought back, not even from a backup.") }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle(isNew ? "Measurements" : "Edit measurements").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    problem = PhotoStore.shared.save(m, photos: photos, in: store)
                    if problem == nil { dismiss() }
                }.disabled(isEmpty && photos.isEmpty && !hasSavedPhotos) }
            }
            .interactiveDismissDisabled(!photos.isEmpty)
            .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} }
        }
    }
}
