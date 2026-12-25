import LilacCore
import SwiftUI

/// "You and targets", pushed from Settings. Nothing here changes a target by itself: a suggestion is shown next to the
/// current numbers and used only when asked. Changes save on leaving, like every settings screen.
struct TargetsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var draft = TargetDraft()
    @State private var original = TargetDraft()
    @State private var loaded = false
    @State private var averages: ActivityAverages?
    @State private var showsSuggestion = false

    init() {}

    private var thisYear: Int { store.today.year }

    private var lastWeight: (point: BodyPoint, fromHealth: Bool)? {
        let typed = store.measurements.first { $0.weightKg != nil }.flatMap { m in m.weightKg.map { BodyPoint(day: m.day, value: $0) } }
        if let read = store.health.weight.last, read.day >= typed?.day ?? read.day { return (read, true) }
        return typed.map { ($0, false) }
    }

    var body: some View {
        Form {
            you
            Section {
                ActivityPicker(activity: $draft.activity)
                GoalRows(draft: $draft)
                OptionalNumber(title: "Goal body fat", unit: "%", value: $draft.goalBodyFat)
            } header: { Text("Activity and goal") } footer: {
                if let bad = draft.goalProblem { Text(bad).foregroundStyle(Color.rose) }
                else if let level = averages?.level { Text("Your last 30 days in Apple Health look like \"\(level.title.lowercased())\".") }
            }
            DailyTargetRows(numbers: $draft.numbers, sex: draft.sex, suggestion: nil)
            if showsSuggestion {
                SuggestionSection(suggestion: draft.suggestion(averages: averages, thisYear: thisYear), missing: draft.missing(thisYear: thisYear), current: draft.numbers) {
                    draft.numbers = $0
                    showsSuggestion = false
                } own: { showsSuggestion = false }
            } else {
                Section { Button("See a suggestion") { showsSuggestion = true } } footer: { Text("Your targets stay as they are unless you choose to use it.") }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("You and targets").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            original = TargetDraft(store.profile, weightKg: lastWeight?.point.value)
            (draft, loaded) = (original, true)
        }
        .onChange(of: lastWeight?.point.value) { _, new in weightArrived(new) }
        .task {
            guard UserDefaults.standard.bool(forKey: "health.asked") else { return }
            averages = await HealthService.shared.averages(before: store.today)
        }
        .onChange(of: phase) { _, phase in if phase == .background { save() } }
        .onDisappear(perform: save)
    }

    private var you: some View {
        Section {
            TextField("Name", text: $draft.name).textContentType(.givenName)
            SexPicker(sex: $draft.sex)
            OptionalNumber(title: "Height", unit: "cm", value: $draft.heightCm)
            if let last = lastWeight {
                LabeledContent("Weight") {
                    VStack(alignment: .trailing) {
                        Text("\(last.point.value.formatted(.number.precision(.fractionLength(0...1)))) kg").foregroundStyle(Color.ink)
                        Text(last.fromHealth ? "From Apple Health, \(last.point.day.brief)" : "Entered \(last.point.day.brief)").font(.footnote).foregroundStyle(Color.muted)
                    }
                }
            } else {
                OptionalNumber(title: "Weight", unit: "kg", value: $draft.weightKg)
            }
            BirthYearRow(year: $draft.birthYear)
            if draft.birthYear == nil { BirthYearFromHealth { draft.birthYear = $0 } }
        } header: { Text("You") } footer: {
            if let bad = draft.problem(thisYear: thisYear) { Text(bad).foregroundStyle(Color.rose) }
        }
    }

    /// A reading that arrives while the screen is open only fills in the weight, never counts as an edit.
    private func weightArrived(_ new: Double?) {
        guard loaded, let new else { return }
        let untouched = draft.pace == original.pace
        (draft.weightKg, original.weightKg) = (new, new)
        original.pace = TargetDraft.pace(store.profile, new)
        if untouched { draft.pace = original.pace }
    }

    private func save() {
        guard loaded else { return }
        var p = store.profile
        draft.apply(to: &p, from: original, thisYear: thisYear)
        if p != store.profile { store.setProfile(p) }
        if draft.weightKg != original.weightKg { store.addWeight(draft.weightKg) }
        original = TargetDraft(store.profile, weightKg: lastWeight?.point.value)
    }
}

extension AppStore {
    /// A typed weight, joined to what was already measured today.
    func addWeight(_ kg: Double?) {
        guard let kg, TargetDraft.weights.contains(kg) else { return }
        var m = measurements.first { $0.day == today } ?? BodyMeasurement(day: today)
        m.weightKg = kg
        setMeasurement(m)
    }
}

extension TargetDraft {
    var goalProblem: String? {
        if let goalWeightKg, !Self.weights.contains(goalWeightKg) { return "Goal weight should be between 20 and 400 kg." }
        if let goalBodyFat, !(2...70).contains(goalBodyFat) { return "Goal body fat should be between 2 and 70%." }
        return nil
    }

    /// Why a typed number isn't being used.
    func problem(thisYear: Int) -> String? {
        if let heightCm, !Self.heights.contains(heightCm) { return "Height should be between 90 and 250 cm." }
        if let weightKg, !Self.weights.contains(weightKg) { return "Weight should be between 20 and 400 kg." }
        if let birthYear, !Self.birthYears(thisYear).contains(birthYear) { return "Birth year should be four digits, like 1990." }
        return nil
    }
}

extension ActivityLevel {
    var title: String {
        switch self {
        case .sitting: "Mostly sitting"
        case .light: "Lightly active"
        case .active: "Active"
        case .veryActive: "Very active"
        }
    }
    var detail: String {
        switch self {
        case .sitting: "Under 5,000 steps a day and little exercise"
        case .light: "From 5,000 steps or 15 minutes of exercise a day"
        case .active: "From 8,000 steps or 35 minutes of exercise a day"
        case .veryActive: "Physical work, or hard training most days"
        }
    }
}

extension GoalKind {
    var title: String {
        switch self {
        case .lose: "Lose weight"
        case .keep: "Keep my weight"
        case .gain: "Gain weight"
        }
    }
}

extension Pace {
    func title(for weight: Double?) -> String {
        let name = switch self {
        case .slower: "Slower"
        case .steady: "Steady"
        case .faster: "Faster"
        }
        guard let weight, TargetDraft.weights.contains(weight) else { return name }
        return "\(name), about \((weight * rawValue).formatted(.number.precision(.fractionLength(0...2)))) kg a week"
    }
}

// MARK: - Rows shared with setup

struct SexPicker: View {
    @Binding var sex: Sex?
    var body: some View {
        Picker("Sex, for the formulas", selection: $sex) {
            if sex == nil { Text("Choose").tag(Sex?.none) }
            Text("Male").tag(Sex?.some(.male))
            Text("Female").tag(Sex?.some(.female))
        }
    }
}

struct BirthYearRow: View {
    @Binding var year: Int?
    var body: some View {
        OptionalNumber(title: "Birth year", unit: "", value: Binding(get: { year.map(Double.init) }, set: { year = $0.map { Int($0) } }))
    }
}

/// Phones set up with an older build were never asked for the birth date.
private struct BirthYearFromHealth: View {
    var found: (Int) -> Void
    @Environment(AppStore.self) private var store
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        if HealthService.shared.isAvailable {
            Button("Use the birth year from Apple Health") {
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        try await HealthService.shared.setUp()
                        await store.readHealth()
                        if let year = await HealthService.shared.about(today: store.today).birthYear { found(year) } else { message = "Nothing found. Type it in instead." }
                    } catch { message = error.localizedDescription }
                }
            }
            .disabled(busy)
            if let message { Text(message).font(.footnote).foregroundStyle(Color.muted) }
        }
    }
}

private struct ActivityPicker: View {
    @Binding var activity: ActivityLevel?
    var body: some View {
        Picker("Activity", selection: $activity) {
            if activity == nil { Text("Not set").tag(ActivityLevel?.none) }
            ForEach(ActivityLevel.allCases, id: \.self) { Text($0.title).tag(ActivityLevel?.some($0)) }
        }
    }
}

struct GoalRows: View {
    @Binding var draft: TargetDraft
    var body: some View {
        Picker("Goal", selection: $draft.goal) {
            if draft.goal == nil { Text("Not set").tag(GoalKind?.none) }
            ForEach(GoalKind.allCases, id: \.self) { Text($0.title).tag(GoalKind?.some($0)) }
        }
        if draft.goal != .keep || draft.goalWeightKg != nil { OptionalNumber(title: "Goal weight", unit: "kg", value: $draft.goalWeightKg) }
        if draft.goal == .lose, let weight = draft.weightKg {
            Picker("Pace", selection: $draft.pace) {
                ForEach(Pace.allCases, id: \.self) { Text($0.title(for: weight)).tag($0) }
            }
        }
    }
}

/// The daily numbers. Protein and fat are typed, carbs take the rest.
struct DailyTargetRows: View {
    @Binding var numbers: TargetNumbers
    var sex: Sex?
    /// Explains each number while it is still the suggested one.
    var suggestion: TargetSuggestion?

    var body: some View {
        Section {
            row("Calories", "kcal", $numbers.kcal, why: suggestion.flatMap { $0.numbers.kcal == numbers.kcal ? $0.energy.why : nil })
            row("Protein", "g", $numbers.protein, why: suggestion.flatMap { $0.numbers.protein == numbers.protein ? proteinWhy($0) : nil })
            row("Fat", "g", $numbers.fat, why: suggestion.flatMap { $0.numbers.fat == numbers.fat ? "About 30% of your calories, or a little more or less to leave room for the rest." : nil })
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Carbs", value: numbers.carbs.map { "\(Int($0).formatted()) g" } ?? "–")
                Text("Whatever calories are left. This changes as you change the others.").font(.footnote).foregroundStyle(Color.muted)
            }
            .accessibilityElement(children: .combine)
        } header: { Text("Each day") } footer: { warnings }
        Section {
            row("Steps", "a day", Binding(get: { numbers.steps.map(Double.init) }, set: { numbers.steps = $0.map { Int($0) } }),
                why: suggestion.flatMap { $0.numbers.steps == numbers.steps ? "Close to what you do now, or a common starting point if Lilac can't see your steps." : nil })
        } footer: {
            if !numbers.stepsFit { Text("Steps should be between 1,000 and 50,000.").foregroundStyle(Color.rose) }
        }
    }

    private func row(_ title: String, _ unit: String, _ value: Binding<Double?>, why: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            OptionalNumber(title: title, unit: unit, value: value)
            if let why { Text(why).font(.footnote).foregroundStyle(Color.muted) }
        }
    }

    private func proteinWhy(_ s: TargetSuggestion) -> String {
        let perKg = s.proteinPerKg.formatted(.number.precision(.fractionLength(1)))
        return s.proteinPerKg > 1.7 ? "Up to \(perKg) g per kg of body weight, to keep muscle while you lose." : "Up to \(perKg) g per kg of body weight, to build and keep muscle."
    }

    @ViewBuilder private var warnings: some View {
        let floor = EnergyPlan.floor(sex ?? .female)
        VStack(alignment: .leading, spacing: 8) {
            if let kcal = numbers.kcal, !numbers.kcalFits { Text(kcal < 1000 ? "Lilac doesn't take less than 1,000 kcal." : "Lilac doesn't take more than 6,000 kcal.").foregroundStyle(Color.rose) }
            else if let kcal = numbers.kcal, kcal < floor {
                Text("Under \(Int(floor).formatted()) kcal a day it's hard to get enough nutrients. Check this number with your doctor.").foregroundStyle(Color.rose)
            }
            if numbers.kcalFits, !numbers.splitFits {
                Text(numbers.proteinShare > 0 && numbers.fatShare > 0 ? "Protein and fat add up to more than your calories." : "Type both protein and fat.").foregroundStyle(Color.rose)
            }
        }
    }
}

/// Always next to a suggested number.
struct EstimateNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("An estimate from a formula. Real needs can differ by several hundred calories. Lilac checks it against your weight after about two weeks of logging.")
            Text("Pregnant, breastfeeding, or managing a condition or an eating disorder? Set these with your doctor.")
        }
    }
}

private struct SuggestionSection: View {
    var suggestion: TargetSuggestion?
    var missing: [TargetDraft.Gap]
    var current: TargetNumbers
    var use: (TargetNumbers) -> Void
    var own: () -> Void

    var body: some View {
        Section {
            if let suggestion {
                let s = suggestion.numbers
                VStack(alignment: .leading, spacing: 4) {
                    line("Calories", s.kcal, current.kcal, "kcal").font(.headline)
                    Text(suggestion.energy.why).font(.footnote).foregroundStyle(Color.muted)
                }
                line("Protein", s.protein, current.protein, "g")
                line("Fat", s.fat, current.fat, "g")
                line("Carbs", s.carbs, current.carbs, "g")
                line("Steps", s.steps.map(Double.init), current.steps.map(Double.init), "")
                Button("Use these") { use(s) }
                Button("Set my own", action: own)
            } else {
                Text("Add your \(missing.map(\.rawValue).formatted(.list(type: .and))) above to see one.").foregroundStyle(Color.muted)
            }
        } header: { Text("Suggestion") } footer: { if suggestion != nil { EstimateNote() } }
    }

    private func line(_ name: String, _ new: Double?, _ old: Double?, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
            Spacer()
            VStack(alignment: .trailing) {
                Text(show(new, unit))
                if new != old { Text(old == nil ? "Not set now" : "Now \(show(old, unit))").font(.footnote).foregroundStyle(Color.muted) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func show(_ v: Double?, _ unit: String) -> String { v.map { "\($0.formatted(.number.precision(.fractionLength(0)))) \(unit)".trimmingCharacters(in: .whitespaces) } ?? "–" }
}
