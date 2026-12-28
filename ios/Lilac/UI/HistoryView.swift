import LilacCore
import SwiftUI

/// The way in from Progress.
struct HistoryLink: View {
    var body: some View {
        NavigationLink { HistoryView() } label: {
            Card {
                HStack(spacing: 16) {
                    Image(systemName: "clock.arrow.circlepath").font(.heading).foregroundStyle(Color.muted).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("History").font(.strong).foregroundStyle(Color.ink)
                        Text("Look back at any day, or search").font(.small).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.small).foregroundStyle(Color.muted).accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct HistoryView: View {
    private enum Mode { case calendar, list }
    @State private var mode = Mode.calendar

    var body: some View {
        Group {
            switch mode {
            case .calendar: HistoryCalendar()
            case .list: HistoryList()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Show as", selection: $mode) {
                Text("Calendar").tag(Mode.calendar)
                Text("List").tag(Mode.list)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Space.edge).padding(.vertical, 8)
            .background(Color.canvas)
        }
        .background(Color.canvas)
        .navigationTitle("History").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Calendar

private struct HistoryCalendar: View {
    @Environment(AppStore.self) private var store
    @State private var month = DayHistory.Month(DayKey(.now))
    @State private var jumping = false

    private var current: DayHistory.Month { .init(store.today) }
    /// The first month with anything in it.
    private var earliest: DayHistory.Month {
        let first = [store.days.keys.min(), store.measurements.last?.day, store.health.weight.first?.day].compactMap { $0 }.min()
        return min(first.map { DayHistory.Month($0) } ?? current, current)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Button { month = month.adding(-1) } label: { Image(systemName: "chevron.left").frame(width: Space.touch, height: Space.touch) }
                        .accessibilityLabel("Previous month").disabled(month <= earliest)
                    Spacer()
                    Button { jumping = true } label: {
                        HStack(spacing: 8) {
                            Text(month.title).font(.strong)
                            Image(systemName: "chevron.down").font(.small)
                        }
                        .frame(minHeight: Space.touch).contentShape(.rect)
                    }
                    .accessibilityHint("Choose another month")
                    Spacer()
                    Button { month = month.adding(1) } label: { Image(systemName: "chevron.right").frame(width: Space.touch, height: Space.touch) }
                        .accessibilityLabel("Next month").disabled(month >= current)
                }
                Card { grid }
                VStack(alignment: .leading, spacing: 8) {
                    Label { Text("Activity done") } icon: { ActivityMark() }
                    Label { Text("Food logged") } icon: { FoodMark() }
                }
                .font(.small).foregroundStyle(Color.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, Space.edge).padding(.bottom, 24)
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Today") { month = current }.disabled(month == current) } }
        .sheet(isPresented: $jumping) { MonthPicker(month: $month, range: earliest...current) }
        .onChange(of: store.today) { old, new in if month == DayHistory.Month(old) { month = DayHistory.Month(new) } }
    }

    private var grid: some View {
        let cells: [DayKey?] = Array(repeating: nil, count: month.blanks) + month.days
        // Not lazy: a lazy grid guessed its height wrong and the last week fell out of the card.
        return Grid(horizontalSpacing: 0, verticalSpacing: 8) {
            GridRow {
                ForEach(Weekday.allCases) { d in
                    Text(d.short.prefix(1)).font(.small).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.6).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                }
            }
            ForEach(Array(stride(from: 0, to: cells.count, by: 7)), id: \.self) { start in
                GridRow {
                    ForEach(0..<7, id: \.self) { n in
                        if start + n < cells.count, let d = cells[start + n] { dayCell(d) } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func dayCell(_ d: DayKey) -> some View {
        if d <= store.today {
            NavigationLink { HistoryDayView(day: d) } label: { cell(d) }.buttonStyle(.plain)
        } else {
            number(d).foregroundStyle(Color.muted.opacity(0.5)).frame(maxWidth: .infinity, minHeight: Space.touch, alignment: .top).accessibilityHidden(true)
        }
    }

    private func number(_ d: DayKey) -> some View {
        // Seven to a row: past this size the numbers run together.
        Text("\(d.day)").font(.body.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5).dynamicTypeSize(...DynamicTypeSize.accessibility1).frame(minHeight: 32)
    }

    private func cell(_ d: DayKey) -> some View {
        let marks = DayHistory.marks(store.days[d]), isToday = d == store.today
        return VStack(spacing: 0) {
            number(d).fontWeight(isToday ? .bold : .regular).foregroundStyle(Color.ink)
            HStack(spacing: 8) {
                if marks.activity { ActivityMark() }
                if marks.food { FoodMark() }
            }
            .frame(height: 8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: Space.touch)
        // Neutral: lavender is for taps and ticks.
        .background(isToday ? Color.canvas : .clear, in: .rect(cornerRadius: 12))
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([d.full] + (isToday ? ["today"] : []) + (marks.activity ? ["activity done"] : []) + (marks.food ? ["food logged"] : [])).joined(separator: ", "))
    }
}

/// Different shapes, so the marks don't depend on telling colours apart.
private struct ActivityMark: View {
    var body: some View { Circle().fill(Color.lavender).frame(width: 7, height: 7) }
}
private struct FoodMark: View {
    var body: some View { Rectangle().fill(Color.honey).frame(width: 6, height: 6).rotationEffect(.degrees(45)).frame(width: 8, height: 8) }
}

private struct MonthPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var month: DayHistory.Month
    var range: ClosedRange<DayHistory.Month>
    @State private var year: Int

    init(month: Binding<DayHistory.Month>, range: ClosedRange<DayHistory.Month>) {
        _month = month
        self.range = range
        _year = State(initialValue: month.wrappedValue.year)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        Button { year -= 1 } label: { Image(systemName: "chevron.left").frame(width: Space.touch, height: Space.touch) }
                            .accessibilityLabel("Previous year").disabled(year <= range.lowerBound.year)
                        Spacer()
                        Text(String(year)).font(.heading)
                        Spacer()
                        Button { year += 1 } label: { Image(systemName: "chevron.right").frame(width: Space.touch, height: Space.touch) }
                            .accessibilityLabel("Next year").disabled(year >= range.upperBound.year)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                        ForEach(1...12, id: \.self) { n in
                            let m = DayHistory.Month(year: year, month: n), isOn = m == month, isOpen = range.contains(m)
                            Button { month = m; dismiss() } label: {
                                Text(m.first.date(minute: 720).formatted(.dateTime.month(.abbreviated)))
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .foregroundStyle(isOn ? Color.onLavender : isOpen ? Color.ink : Color.muted.opacity(0.5))
                                    .background(isOn ? Color.lavender : Color.card, in: .rect(cornerRadius: 16))
                            }
                            .buttonStyle(.plain).disabled(!isOpen)
                            .accessibilityLabel(m.title).accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
                .padding(Space.edge)
            }
            .background(Color.canvas)
            .navigationTitle("Go to month").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - List

private struct HistoryList: View {
    /// What the list is built from. A change to any of it builds the list again.
    private struct Source: Equatable {
        var days: [DayKey: DayRecord]
        var measurements: [BodyMeasurement]
        var weight: [BodyPoint]
        var bodyFat: [BodyPoint]
        var today: DayKey
    }
    private struct Ask: Equatable {
        var query: String
        var filter: DayHistory.Filter
        var version: Int
    }

    @Environment(AppStore.self) private var store
    @AppStorage("health.asked") private var healthAsked = false
    @State private var query = ""
    @State private var filter = DayHistory.Filter.everything
    @State private var index: DayHistory.Index?
    @State private var version = 0
    @State private var result: DayHistory.Result?

    private var source: Source {
        Source(days: store.days, measurements: store.measurements, weight: store.health.weight, bodyFat: store.health.bodyFat, today: store.today)
    }
    private var ask: Ask { Ask(query: query, filter: filter, version: version) }
    private var isNarrowed: Bool { filter != .everything || !query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var isAboutMeasurements: Bool {
        switch filter {
        case .measurements, .measurement("Weight"), .measurement("Body fat"): true
        default: false
        }
    }

    var body: some View {
        CardList {
            Section {
                filterMenu
                if let result, let latest = result.latest, isNarrowed {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Last: \(latest.full)").font(.strong)
                        Text("\(DayHistory.ago(latest, today: store.today).capitalizedFirst). \(result.count) \(result.count == 1 ? "day" : "days") in all.").font(.small).foregroundStyle(Color.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let result, result.months.isEmpty {
                    Text(isNarrowed ? "Nothing you've logged matches." : "Days show up here once you log something.").foregroundStyle(Color.muted)
                }
            } footer: {
                if isAboutMeasurements, healthAsked { Text("Scale readings are read from Apple Health and aren't kept in Lilac, so older ones may be missing.") }
            }
            ForEach(result?.months ?? []) { m in
                Section(m.month.title) {
                    ForEach(m.days) { d in
                        NavigationLink { HistoryDayView(day: d.day) } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(d.day == store.today ? "Today" : d.day.long)
                                Text(d.line).font(.small).foregroundStyle(Color.muted).lineLimit(3)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Food, workout or measurement")
        .autocorrectionDisabled()
        .task(id: source) {
            let s = source
            let built = await Task.detached(priority: .userInitiated) {
                DayHistory.Index(days: Array(s.days.values), measurements: s.measurements, weight: s.weight, bodyFat: s.bodyFat, today: s.today)
            }.value
            guard !Task.isCancelled else { return }
            index = built
            version += 1
        }
        .task(id: ask) {
            guard let index else { return }
            let ask = ask
            let found = await Task.detached(priority: .userInitiated) { index.search(ask.query, filter: ask.filter) }.value
            // A newer question has already been asked.
            guard !Task.isCancelled else { return }
            result = found
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: $filter) {
                Text("Everything").tag(DayHistory.Filter.everything)
                Text("Food").tag(DayHistory.Filter.food)
            }
            Picker("Activities", selection: $filter) {
                Text("All activities").tag(DayHistory.Filter.activities)
                ForEach(ActivityKind.allCases) { Label($0.name, systemImage: $0.symbol).tag(DayHistory.Filter.activity($0)) }
            }
            Picker("Measurements", selection: $filter) {
                Text("All measurements").tag(DayHistory.Filter.measurements)
                ForEach(DayHistory.measurementNames, id: \.self) { Text($0).tag(DayHistory.Filter.measurement($0)) }
            }
        } label: {
            HStack {
                Text("Show").foregroundStyle(Color.ink)
                Spacer()
                Text(filterName).foregroundStyle(Color.lavender)
                Image(systemName: "chevron.up.chevron.down").font(.small).foregroundStyle(Color.lavender)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .accessibilityLabel("Show").accessibilityValue(filterName)
    }

    private var filterName: String {
        switch filter {
        case .everything: "Everything"
        case .activities: "All activities"
        case .activity(let k): k.name
        case .food: "Food"
        case .measurements: "All measurements"
        case .measurement(let name): name
        }
    }
}

// MARK: - One day

/// Everything known about one day. Changes go through the same editors the other tabs use.
struct HistoryDayView: View {
    private enum Sheet: Identifiable {
        case activities, meal(MealSlot), extras, checkIn, measurement(BodyMeasurement), share(PlannedActivity)
        var id: String {
            switch self {
            case .activities: "activities"
            case .meal(let s): s.rawValue
            case .extras: "extras"
            case .checkIn: "checkIn"
            case .measurement(let m): m.id.uuidString
            case .share(let a): "share \(a.id)"
            }
        }
    }

    @Environment(AppStore.self) private var store
    @AppStorage("health.asked") private var healthAsked = false
    var day: DayKey
    @State private var sheet: Sheet?
    /// Read from Apple Health for this screen only.
    @State private var workouts: [RecordedWorkout] = []
    @State private var hasRead = false

    private var saved: DayRecord? { store.days[day] }
    private var needsNumbers: Bool { saved?.activities.contains(where: DayHistory.lacksNumbers) ?? false }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let saved {
                    let record = DayHistory.withNumbers(saved, from: workouts)
                    activities(record)
                    food(record)
                    checkIn(record)
                } else {
                    Text(store.days.keys.min().map { day < $0 } ?? true ? "Lilac wasn't in use on this day." : "Nothing was logged on this day.")
                        .foregroundStyle(Color.muted)
                }
                measurements
            }
            .padding(Space.edge)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.canvas)
        .navigationTitle(day.full).navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { s in
            switch s {
            case .activities: EditDayView(day: day)
            case .meal(let slot): MealSheet(day: day, slot: slot)
            case .extras: ExtrasSheet(day: day)
            case .checkIn: CloseOutSheet(day: day)
            case .measurement(let m): MeasureSheet(existing: m)
            case .share(let a): ShareCardView(subject: .activity(a, day))
            }
        }
        .task(id: needsNumbers) {
            guard needsNumbers else { return }
            if healthAsked, let found = try? await HealthService.shared.workouts(from: day.date(), to: day.adding(1).date()) { workouts = found }
            if saved?.activities.contains(where: { DayHistory.lacksNumbers($0) && $0.completion?.source == .tonal }) ?? false {
                workouts += await TonalService.shared.recorded(from: day, through: day)
            }
            hasRead = true
        }
    }

    private func header(_ title: String, edit: Sheet) -> some View {
        HStack {
            SectionTitle(title)
            Spacer()
            Button("Edit") { sheet = edit }.frame(minHeight: Space.touch).accessibilityLabel("Edit \(title.lowercased())")
        }
    }

    // MARK: Activities

    private func activities(_ record: DayRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header("Activities", edit: .activities)
            Card {
                VStack(alignment: .leading, spacing: 16) {
                    if record.activities.isEmpty { Text("None").foregroundStyle(Color.muted) }
                    ForEach(record.activities) { a in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: a.kind.symbol).foregroundStyle(a.status == .done ? Color.lavender : Color.muted).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(a.title)
                                        Text(detail(a)).font(.small).foregroundStyle(Color.muted)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                                Spacer(minLength: 0)
                                if a.status == .done { ShareIcon(title: a.title) { sheet = .share(a) } }
                            }
                            if let w = a.workout, !w.exercises.isEmpty {
                                DisclosureGroup("Workout as built") {
                                    VStack(spacing: 8) { ForEach(w.exercises) { ExerciseLine(pick: $0) } }.padding(.top, 8)
                                }
                                .font(.body)
                            }
                        }
                        if a.id != record.activities.last?.id { Divider() }
                    }
                }
            }
            if hasRead, record.activities.contains(where: DayHistory.lacksNumbers) {
                quiet("Synced times and distances aren't kept in Lilac, and some are missing for this day.")
            }
        }
    }

    private func detail(_ a: PlannedActivity) -> String {
        switch a.status {
        case .skipped: return "Skipped"
        case .planned: return day == store.today ? "Planned, \(a.minutes) min" : "Planned, not ticked off"
        case .done:
            guard let c = a.completion, c.source != .manual else {
                let numbers = numbers(a.completion)
                return "Done, " + (numbers.isEmpty ? "planned for \(a.minutes) min" : numbers.joined(separator: ", "))
            }
            return ([c.source == .tonal ? "From Tonal" : "From Apple Health"] + numbers(c)).joined(separator: ", ")
        }
    }

    private func numbers(_ c: Completion?) -> [String] {
        [c?.minutes.map { "\($0.formatted(.number.precision(.fractionLength(0)))) min" }, c?.km.map { "\($0.formatted()) km" }, c?.kcal.map { kcal($0) }].compactMap { $0 }
    }

    // MARK: Food

    private func food(_ record: DayRecord) -> some View {
        let hasFood = DayHistory.marks(record).food, unknown = DayHistory.unknownFoods(record)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle("Food")
                Spacer()
                Menu("Edit") {
                    ForEach(record.meals) { m in Button(m.title ?? m.slot.name) { sheet = .meal(m.slot) } }
                    Button("Add something extra", systemImage: "plus") { sheet = .extras }
                    ForEach(record.extras) { e in
                        Button("Remove \(e.name)", systemImage: "trash", role: .destructive) { store.edit(day) { $0.extras.removeAll { $0.id == e.id } } }
                    }
                }
                .frame(minHeight: Space.touch).accessibilityLabel("Edit food")
            }
            Card {
                VStack(alignment: .leading, spacing: 16) {
                    if hasFood {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(kcal(record.eaten.kcal)) eaten").font(.strong)
                            Text("\(grams(record.eaten.protein)) protein, \(grams(record.eaten.carbs)) carbs, \(grams(record.eaten.fat)) fat").font(.small).foregroundStyle(Color.muted)
                            if unknown > 0 { Text("Without \(unknown) \(unknown == 1 ? "food" : "foods") nobody knows the calories of.").font(.small).foregroundStyle(Color.muted) }
                        }
                        .accessibilityElement(children: .combine)
                    } else {
                        Text(day == store.today ? "Nothing logged yet" : "Nothing logged").foregroundStyle(Color.muted)
                    }
                    ForEach(record.meals.filter { hasFood && !$0.items.isEmpty || $0.skipped }) { m in
                        let eaten = DayHistory.eatenItems(m)
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text(m.title ?? m.slot.name).font(.strong)
                            if eaten.isEmpty { Text(m.skipped ? "Skipped" : "Nothing logged").font(.small).foregroundStyle(Color.muted) }
                            ForEach(eaten) { item in
                                row(item.name, amount(item.eaten ?? 0, item.unit), item.macrosUnknown == true ? "calories unknown" : kcal(item.eatenMacros.kcal) + (item.estimated == true ? ", estimate" : ""))
                            }
                        }
                    }
                    if !record.extras.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Extras").font(.strong)
                            ForEach(record.extras) { e in row(e.name, e.amount, kcal(e.macros.kcal) + (e.estimated ? ", estimate" : "")) }
                        }
                    }
                }
            }
        }
    }

    private func grams(_ v: Double) -> String { "\(v.formatted(.number.precision(.fractionLength(0)))) g" }

    private func row(_ name: String, _ amount: String, _ energy: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                Text(energy).font(.small).foregroundStyle(Color.muted)
            }
            Spacer()
            Text(amount).font(.small.monospacedDigit()).foregroundStyle(Color.muted).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Check-in

    private func checkIn(_ record: DayRecord) -> some View {
        let facts = DayHistory.facts(record.checkIn)
        return VStack(alignment: .leading, spacing: 8) {
            header("Check-in", edit: .checkIn)
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    if facts.isEmpty { Text(day == store.today ? "Not filled in yet" : "Not filled in").foregroundStyle(Color.muted) }
                    ForEach(facts) { LabeledContent($0.name, value: $0.value) }
                }
            }
        }
    }

    // MARK: Measurements

    private var measurements: some View {
        let typed = store.measurements.filter { $0.day == day }
        let scale: [(name: String, value: String)] = [
            ("Weight", store.health.weight, " kg"), ("Body fat", store.health.bodyFat, "%"), ("Lean mass", store.health.leanMass, " kg"),
        ].compactMap { name, points, unit in points.first { $0.day == day }.map { (name, $0.value.formatted(.number.precision(.fractionLength(1))) + unit) } }
        return VStack(alignment: .leading, spacing: 8) {
            if !typed.isEmpty || !scale.isEmpty { SectionTitle("Measurements") }
            ForEach(typed) { m in
                Button { sheet = .measurement(m) } label: {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            if let w = m.weightKg { LabeledContent("Weight", value: "\(w.formatted()) kg") }
                            ForEach(BodyMeasurement.fields, id: \.name) { f in
                                if let v = m[keyPath: f.path] { LabeledContent(f.name, value: "\(v.formatted()) cm") }
                            }
                            if let bf = m.navyBodyFat(sex: store.profile.sex, heightCm: store.profile.heightCm) {
                                LabeledContent("Body fat, tape formula", value: "\(bf.formatted(.number.precision(.fractionLength(1))))%")
                            }
                            if m.dateEstimated { Text("The date is approximate.").font(.small).foregroundStyle(Color.muted) }
                            Text("Edit").foregroundStyle(Color.lavender)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint("Opens the measurements to edit")
            }
            if !scale.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(scale, id: \.name) { LabeledContent($0.name, value: $0.value) }
                        Text("From Apple Health").font(.small).foregroundStyle(Color.muted)
                    }
                }
            } else if healthAsked, !store.health.answered || day.days(until: store.today) > 1090 {
                quiet("Scale readings come from Apple Health and couldn't be read for this day.")
            }
        }
    }

    private func quiet(_ text: String) -> some View { Text(text).font(.small).foregroundStyle(Color.muted) }
}

private extension DayHistory.Month {
    var title: String { first.date(minute: 720).formatted(.dateTime.month(.wide).year()) }
}

private extension DayKey {
    /// With the year, since history can span several.
    var full: String { date(minute: 720).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()) }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
