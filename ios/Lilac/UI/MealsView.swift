import LilacCore
import SwiftUI

struct MealsView: View {
    @Environment(AppStore.self) private var store
    @State private var day = DayKey(.now)
    @State private var extras: DayKey?
    @State private var importing = false
    @State private var planned: MealStep?
    @State private var planNote: String?

    private var record: DayRecord { store.day(day) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    DayStrip(day: $day)
                    if day > store.today { Text("Planned").font(.small).foregroundStyle(Color.muted) }
                    Card { MacroBars(eaten: day > store.today ? record.planned : record.eaten, target: store.profile.target, leads: true) }
                    planMeals
                    ForEach(record.meals) { MealSection(day: day, meal: $0) }
                    extrasSection
                }
                .padding(Space.edge)
            }
            .background(Color.canvas)
            .navigationTitle(day == store.today ? "Meals" : day.long).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if day != store.today { ToolbarItem(placement: .topBarLeading) { Button("Today") { day = store.today } } }
                ToolbarItem(placement: .topBarTrailing) { NavigationLink { UsualsView() } label: { Label("Your usuals", systemImage: "repeat") } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Bring in a Nuven meal", systemImage: "square.and.arrow.down") { importing = true }
                }
            }
            .animation(.default, value: planned)
            .task(id: planned?.id) {
                guard planned != nil, !UIAccessibility.isVoiceOverRunning else { return }
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                planned = nil
            }
            .onChange(of: day) { planNote = nil }
            .sheet(item: $extras) { ExtrasSheet(day: $0) }
            .sheet(isPresented: $importing) { NuvenImportView(day: day) }
        }
        .onChange(of: store.today) { old, new in if day == old { day = new } }
    }

    /// Lilac fills the day's empty meals from the person's foods. Nothing else changes, and it can be undone.
    @ViewBuilder private var planMeals: some View {
        if let planned, planned.day == day, planned.canUndo(in: record) {
            HStack {
                Text(planned.text).font(.small).foregroundStyle(Color.muted)
                Spacer()
                Button("Undo") {
                    store.edit(planned.day) { planned.undo(in: &$0) }
                    self.planned = nil
                }
                .fontWeight(.semibold).foregroundStyle(Color.lavender).frame(minWidth: Space.touch, minHeight: Space.touch).contentShape(.rect)
                .accessibilityLabel("Undo, \(planned.text)")
            }
            .transition(.opacity)
        } else {
            let open = store.emptySlots(on: day)
            if !open.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button("Plan the empty meals", systemImage: "wand.and.stars") {
                        guard !store.knownFoods.isEmpty else { return }
                        switch store.planEmptyMeals(on: day) {
                        case .planned(let step):
                            (planned, planNote) = (step, nil)
                            AccessibilityNotification.Announcement("\(step.text). Undo is at the top.").post()
                        case .problem(let text): planNote = text
                        }
                    }
                    .buttonStyle(SoftButton())
                    .disabled(store.knownFoods.isEmpty)
                    Text(planNote ?? (store.knownFoods.isEmpty ? AppStore.noFoodsToPlan : "From your foods, for \(open.map { $0.name.lowercased() }.formatted()). Nothing else changes."))
                        .font(.small).foregroundStyle(Color.muted)
                }
            }
        }
    }

    private var extrasSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Extras")
            if !record.extras.isEmpty {
                Card {
                    VStack(spacing: 0) {
                        ForEach(record.extras) { e in
                            HStack {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(e.name)
                                    Text([e.amount, e.estimated ? "estimate" : ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.small).foregroundStyle(Color.muted)
                                }
                                Spacer()
                                Text(kcal(e.macros.kcal)).font(.small.monospacedDigit()).foregroundStyle(Color.muted)
                                Button("Remove \(e.name)", systemImage: "xmark") { store.edit(day) { $0.extras.removeAll { $0.id == e.id } } }
                                    .labelStyle(.iconOnly).font(.small).foregroundStyle(Color.muted).frame(width: Space.touch, height: Space.touch)
                            }
                            .frame(minHeight: 48)
                        }
                    }
                }
            }
            Button("Add something extra", systemImage: "plus") { extras = day }.buttonStyle(SoftButton())
        }
    }
}

/// One meal: check off, change, or make it the usual one. Used in Meals, in the weekly plan and from Today.
struct MealSection: View {
    @Environment(AppStore.self) private var store
    var day: DayKey
    var meal: Meal
    /// Off when the screen's own title already names the meal.
    var showsTitle = true
    @State private var adding: DayKey?
    @State private var step: MealStep?
    @Environment(\.dynamicTypeSize) private var textSize

    private var usual: Meal? { store.usualWeek.meals.first { $0.slot == meal.slot } }
    private func makeUsual() {
        var week = store.usualWeek
        week.meals.removeAll { $0.slot == meal.slot }
        week.meals.append(meal.freshCopy())
        week.meals.sort { MealSlot.allCases.firstIndex(of: $0.slot)! < MealSlot.allCases.firstIndex(of: $1.slot)! }
        store.setUsualWeek(week)
    }
    private var isUsual: Bool { usual.map { meal.samePlan(as: $0) } ?? false }

    /// Today or later, not skipped and not finished: amounts may still change.
    private var canFit: Bool { day >= store.today && !meal.skipped && !meal.isComplete && !meal.items.isEmpty }

    private func fit(_ tune: MealTune) {
        step = store.fit(meal.slot, on: day, with: tune)
        if let step { AccessibilityNotification.Announcement("\(step.text). Undo is below the meal.").post() }
    }

    var body: some View {
        let tune = canFit ? MealPlanner.tune(meal, target: store.profile.target) : nil
        let fitted = (try? tune?.get()).flatMap { $0.changes ? $0 : nil }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                // Very large text would break the name in two beside its calories.
                (textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))) {
                    if showsTitle { SectionTitle(meal.title ?? meal.slot.name) }
                    if !meal.items.isEmpty {
                        Text(kcal(meal.isSettled || meal.hasAnyCheck ? meal.eaten.kcal : meal.planned.kcal)).font(.small).foregroundStyle(Color.muted)
                    }
                }
                Spacer()
                if !meal.isSettled, day <= store.today {
                    Button("Ate all") { store.edit(day) { $0.eatAll(meal.slot) } }.font(.strong).frame(minHeight: Space.touch)
                }
                Menu {
                    Button("Add an ingredient", systemImage: "plus") { adding = day }
                    if let fitted { Button("Fit amounts", systemImage: "scalemass") { fit(fitted) } }
                    if meal.skipped {
                        Button("Not skipped", systemImage: "arrow.uturn.backward") { store.edit(day) { $0.update(meal.slot) { $0.skipped = false } } }
                    } else if !meal.isSettled {
                        Button("Skip this meal", systemImage: "minus.circle") { store.edit(day) { $0.update(meal.slot) { $0.skipped = true } } }
                    }
                    if !isUsual {
                        Button("Make this my usual \(meal.slot.name.lowercased())", systemImage: "repeat", action: makeUsual)
                        if day >= store.today, !meal.hasAnyCheck, let usual, !usual.items.isEmpty {
                            Button("Back to my usual", systemImage: "arrow.uturn.backward") { store.edit(day) { $0.update(meal.slot) { $0 = usual.freshCopy() } } }
                        }
                    }
                    ForEach(meal.items) { item in
                        Button("Remove \(item.name)", systemImage: "trash", role: .destructive) {
                            store.edit(day) { $0.update(meal.slot) { $0.items.removeAll { $0.id == item.id } } }
                        }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: Space.touch, height: Space.touch) }
                    .accessibilityLabel("\(meal.slot.name) options")
            }
            if meal.items.isEmpty {
                Button("Add an ingredient", systemImage: "plus") { adding = day }.buttonStyle(SoftButton())
            } else {
                Card { IngredientList(day: day, meal: meal) }.opacity(meal.skipped ? 0.5 : 1)
                if let step, step.canUndo(in: store.day(day)) {
                    undoRow(step).transition(.opacity)
                } else if !meal.hasAnyCheck, let tune {
                    FitLine(slot: meal.slot, result: tune, total: MealPlanner.total(meal)) { if let fitted { fit(fitted) } }
                }
                if meal.skipped { Text("Skipped").font(.small).foregroundStyle(Color.muted) }
                // Without a usual, tomorrow starts blank again, so say so in plain sight.
                else if usual?.items.isEmpty ?? true {
                    Button("Make this my usual \(meal.slot.name.lowercased())", systemImage: "repeat", action: makeUsual).font(.strong).frame(minHeight: Space.touch)
                }
            }
        }
        .animation(.default, value: step)
        .task(id: step?.id) {
            guard step != nil, !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            step = nil
        }
        // The day it was opened for: midnight can pass while foods are being added.
        .sheet(item: $adding) { day in
            AddFoodSheet(title: "Add to \(meal.slot.name.lowercased())", slot: meal.slot, day: day) { items, fit in
                let slot = meal.slot
                store.edit(day) { $0.update(slot) { $0.items += items; $0.skipped = false } }
                guard fit, let m = store.day(day).meal(slot), let tune = try? MealPlanner.tune(m, target: store.profile.target).get(), tune.changes else { return }
                // Undo takes back the fitting; the foods stay.
                step = store.fit(slot, on: day, with: tune)
            }
        }
    }

    private func undoRow(_ s: MealStep) -> some View {
        HStack {
            Text(s.text).font(.small).foregroundStyle(Color.muted)
            Spacer()
            Button("Undo") {
                store.edit(s.day) { s.undo(in: &$0) }
                step = nil
            }
            .fontWeight(.semibold).foregroundStyle(Color.lavender).frame(minWidth: Space.touch, minHeight: Space.touch).contentShape(.rect)
            .accessibilityLabel("Undo, \(s.text)")
        }
    }
}

/// How a meal stands against its share of the day, and a way to fit it.
struct FitLine: View {
    var slot: MealSlot
    var result: Result<MealTune, MealTune.Problem>
    var total: Macros
    var fit: () -> Void

    static func numbers(_ got: Macros, _ goal: Macros) -> String {
        func n(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0))) }
        return "\(n(got.kcal)) of \(n(goal.kcal)) kcal, \(n(got.protein)) of \(n(goal.protein)) g protein"
    }
    private func numbers(_ got: Macros, _ goal: Macros) -> String { Self.numbers(got, goal) }

    var body: some View {
        switch result {
        case .failure(.unknown(let name)):
            Text("Can't fit: \(name) has no calories yet.").font(.small).foregroundStyle(Color.muted)
        case .failure: EmptyView()
        case .success(let t):
            let name = slot.name.lowercased()
            if MealPlanner.meets(total, t.goal) {
                Text("Fits \(name): \(numbers(total, t.goal))").font(.small).foregroundStyle(Color.muted)
            } else if t.changes {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(slot.name)'s share: \(numbers(total, t.goal))").font(.small).foregroundStyle(Color.muted)
                    Button("Fit amounts", action: fit).font(.strong).frame(minHeight: Space.touch)
                }
            } else {
                Text("Closest: \(numbers(total, t.goal)). \(advice(t))").font(.small).foregroundStyle(Color.muted)
            }
        }
    }

    private func advice(_ t: MealTune) -> String {
        if total.protein < t.goal.protein * 0.9 { return "Add a protein food or change an amount." }
        return total.kcal > t.goal.kcal ? "Take a food off or change an amount." : "Add a food or change an amount."
    }
}

struct DayMealsView: View {
    @Environment(AppStore.self) private var store
    var day: DayKey
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Card { MacroBars(eaten: store.day(day).planned, target: store.profile.target) }
                ForEach(store.day(day).meals) { MealSection(day: day, meal: $0) }
            }
            .padding(Space.edge)
        }
        .background(Color.canvas)
        .navigationTitle("Planned meals").navigationBarTitleDisplayMode(.inline)
    }
}

struct MealSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var day: DayKey
    var slot: MealSlot
    var body: some View {
        NavigationStack {
            let meal = store.day(day).meal(slot)
            // The meal's name is the title, so it shares the row with Done.
            ScrollView { if let meal { MealSection(day: day, meal: meal, showsTitle: false).padding(.horizontal, Space.edge).padding(.bottom, Space.edge) } }
                .background(Color.canvas)
                .navigationTitle(day == store.today ? meal?.title ?? slot.name : "\(meal?.title ?? slot.name), \(day.brief)").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct DayStrip: View {
    @Environment(AppStore.self) private var store
    @Binding var day: DayKey

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", -7, "Previous week")
            ForEach(day.week) { d in
                Button { day = d } label: {
                    VStack(spacing: 8) {
                        Text(d.weekday.short.prefix(1)).font(.small).foregroundStyle(d == day ? Color.onLavender : Color.muted)
                        Text("\(d.day)").font(.body.weight(d == store.today ? .bold : .regular)).lineLimit(1).minimumScaleFactor(0.5)
                            .foregroundStyle(d == day ? Color.onLavender : d == store.today ? Color.lavender : Color.ink)
                    }
                    .frame(maxWidth: .infinity, minHeight: Space.touch)
                    .background(d == day ? Color.lavender : .clear, in: .rect(cornerRadius: 16))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(d.long)
                .accessibilityAddTraits(d == day ? .isSelected : [])
            }
            arrow("chevron.right", 7, "Next week")
        }
    }

    private func arrow(_ symbol: String, _ step: Int, _ label: String) -> some View {
        Button { day = day.adding(step) } label: { Image(systemName: symbol).font(.small).frame(width: 32, height: Space.touch).contentShape(.rect) }
            .accessibilityLabel(label)
    }
}

/// "Any excess": describe it in words, check the estimate, add it.
struct ExtrasSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var day: DayKey
    @State private var text = ""
    @State private var found: [ExtraFood] = []
    @State private var suggester = FoodSuggester()
    @State private var busy = false
    @State private var problem: String?
    @State private var path: [FoodStep] = []
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack(path: $path) {
            CardForm {
                Section {
                    TextField("2 samosas and a chai", text: $text, axis: .vertical).focused($typing).lineLimit(2...4)
                    Button { estimate() } label: {
                        let _ = store.connectionsVersion
                        HStack { Label(busy ? "Estimating" : "Estimate calories", systemImage: "sparkles"); if busy { Spacer(); ProgressView() } }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || busy || !DeepSeekService.shared.isConnected)
                    Button("Scan a barcode", systemImage: "barcode.viewfinder") { path = [.scan] }
                    Button("Photograph the pack", systemImage: "camera") { path = [.product(barcode: nil, note: nil)] }
                    Button("Enter the numbers myself", systemImage: "square.and.pencil") { path = [.review(FoodDraft(name: text), note: nil)] }
                } header: { Text("What else did you eat?") } footer: {
                    if let problem { Text(problem).foregroundStyle(Color.rose) } else if !DeepSeekService.shared.isConnected {
                        Text("This copy of Lilac can't estimate. Enter the numbers yourself.")
                    }
                }
                if found.isEmpty { FoodMatches(text: text, suggester: suggester) { path = [.amount($0)] } }
                if !found.isEmpty {
                    Section("Check the estimate") {
                        ForEach($found) { $e in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(e.name)
                                    Spacer()
                                    DecimalField(title: "Calories", value: Binding(get: { e.macros.kcal.rounded() }, set: { typed in
                                        // An emptied field is mid-typing; keep the estimate to scale from.
                                        guard let new = typed, new > 0 else { return }
                                        e.macros = e.macros.kcal > 0 ? e.macros * (new / e.macros.kcal) : Macros(kcal: new)
                                    })).multilineTextAlignment(.trailing).frame(width: 70)
                                    Text("kcal").foregroundStyle(Color.muted)
                                }
                                Text("\(e.amount)  P \(Int(e.macros.protein))  C \(Int(e.macros.carbs))  F \(Int(e.macros.fat))").font(.small).foregroundStyle(Color.muted)
                            }
                        }
                        .onDelete { found.remove(atOffsets: $0) }
                    }
                }
                if found.isEmpty, text.isEmpty, !store.recentExtras.isEmpty {
                    Section("Again") {
                        ForEach(store.recentExtras) { e in
                            Button {
                                var copy = e
                                copy.id = UUID()
                                store.addExtras([copy], on: day)
                                dismiss()
                            } label: {
                                LabeledContent(e.amount.isEmpty ? e.name : "\(e.name), \(e.amount)", value: kcal(e.macros.kcal))
                            }
                            .foregroundStyle(Color.ink)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .task(id: text) { await suggester.suggest(text, from: store.knownFoods) }
            .navigationTitle(day == store.today ? "Add extra" : "Extra for \(day.long)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { store.addExtras(found, on: day); dismiss() }.disabled(found.isEmpty)
                }
            }
            .foodSteps($path) { f, quantity in
                store.addExtras([ExtraFood(name: f.name, amount: amount(quantity, f.unit), macros: f.macros(for: quantity), estimated: f.estimated == true)], on: day)
                dismiss()
            }
        }
        .interactiveDismissDisabled(!found.isEmpty)
        .onAppear { typing = store.recentExtras.isEmpty && path.isEmpty }
    }

    private func estimate() {
        typing = false
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                found = try await DeepSeekService.shared.ask(AI.extrasPrompt(text), parse: AI.parseExtras)
                if found.isEmpty { problem = "That didn't look like food. Try naming the dish and how much." }
            } catch { problem = error.localizedDescription }
        }
    }
}

struct NuvenImportView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var day: DayKey
    @State private var meals: [NuvenService.PlannedMeal]?
    @State private var problem: String?
    @State private var chosen: NuvenService.PlannedMeal?
    @State private var connecting = false

    var body: some View {
        NavigationStack {
            CardList {
                if !NuvenService.shared.isConnected {
                    Text("Connect Nuven to bring in the meals you've planned there.")
                    Button("Connect Nuven") { connecting = true }
                } else if let problem {
                    Text(problem)
                    Button("Try again") { Task { await load() } }
                } else if let meals {
                    if meals.isEmpty { Text("Nothing is planned in Nuven for the coming week.").foregroundStyle(Color.muted) }
                    ForEach(meals) { m in
                        Button { chosen = m } label: {
                            LabeledContent { Text(m.day.map { $0.weekday.short } ?? "") } label: {
                                Text(m.name)
                                if let s = m.slot { Text(s.name) }
                            }
                        }
                        .foregroundStyle(Color.ink)
                    }
                } else {
                    ForEach(0..<4, id: \.self) { _ in
                        LabeledContent { Text("Mon") } label: { Text("A planned meal"); Text("Dinner") }.skeleton()
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle("From Nuven").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(item: $chosen) { m in NuvenMealSheet(meal: m, day: m.day ?? day) { dismiss() } }
            .sheet(isPresented: $connecting, onDismiss: { Task { await load() } }) { SignInSheet(service: .nuven) }
        }
        .task { await load() }
    }

    private func load() async {
        guard NuvenService.shared.isConnected else { return }
        problem = nil
        do { meals = try await NuvenService.shared.plannedMeals() } catch { problem = error.localizedDescription }
    }
}

private struct NuvenMealSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var meal: NuvenService.PlannedMeal
    @State var day: DayKey
    var done: () -> Void
    @State private var slot = MealSlot.dinner
    @State private var recipe: ImportedRecipe?
    @State private var servings = 4
    @State private var items: [MealItem] = []
    @State private var note: String?
    @State private var busy = false
    @State private var replacing = false
    @State private var firstDay: DayKey?

    private var isLogged: Bool { store.day(day).meal(slot)?.hasAnyCheck == true }
    /// Always reaches the day Nuven planned it for, however far off that is.
    private var days: ClosedRange<Date> {
        let own = firstDay ?? day
        return min(own, store.today).date(minute: 0)...max(own, store.today.adding(13)).date(minute: 1439)
    }

    private func use() {
        store.edit(day) { d in
            d.update(slot) { $0 = Meal(slot: slot, title: meal.name, items: items) }
        }
        dismiss()
        done()
    }

    var body: some View {
        NavigationStack {
            CardForm {
                if let recipe {
                    Section {
                        Picker("Meal", selection: $slot) { ForEach(MealSlot.allCases) { Text($0.name).tag($0) } }
                        DatePicker("Day", selection: Binding(get: { day.date(minute: 720) }, set: { day = DayKey($0) }), in: days, displayedComponents: .date)
                        Stepper("Recipe serves \(servings)", value: $servings, in: 1...20)
                    } footer: {
                        Text(recipe.servings == nil ? "Nuven doesn't know how many this serves, so check that number." : "Amounts below are for one person.")
                    }
                    Section {
                        ForEach(items) { i in
                            LabeledContent(i.name, value: "\(amount(i.quantity, i.unit))\(i.macrosUnknown == true ? "" : ", " + kcal(i.macros.kcal))")
                        }
                        if busy { HStack { Text("Estimating each ingredient"); Spacer(); ProgressView() } }
                    } footer: { if let note { Text(note) } }
                } else if let note { Text(note) } else {
                    Section { ForEach(0..<3, id: \.self) { _ in LabeledContent("Meal", value: "Dinner").skeleton() } }
                    Section { ForEach(0..<5, id: \.self) { _ in LabeledContent("An ingredient", value: "100 g, 120 kcal").skeleton() } }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle(meal.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use for \(slot.name.lowercased())") { if isLogged { replacing = true } else { use() } }
                        .disabled(items.isEmpty || busy)
                }
            }
            .confirmationDialog("Replace what you logged for \(slot.name.lowercased())?", isPresented: $replacing, titleVisibility: .visible) {
                Button("Replace \(slot.name.lowercased())", role: .destructive, action: use)
            } message: { Text("The foods you ticked on \(day.long) are taken off.") }
        }
        .task {
            firstDay = day
            slot = meal.slot ?? .dinner
            do {
                let r = try await NuvenService.shared.recipe(meal.recipeID)
                servings = Int(r.servings ?? 4)
                recipe = r
            } catch { note = error.localizedDescription }
        }
        .task(id: recipe.map { _ in servings }) { await rebuild() }
    }

    private func rebuild() async {
        guard let recipe else { return }
        items = recipe.portion(of: Double(servings))
        guard !items.isEmpty else { note = "This recipe has no ingredient list yet."; return }
        guard DeepSeekService.shared.isConnected else {
            note = "This copy of Lilac can't estimate calories per ingredient. You can still check them off."
            return
        }
        busy = true
        defer { busy = false }
        // Servings can change several times in a row; only ask about the number it settles on.
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        do {
            let rows = items
            items = try await DeepSeekService.shared.ask(AI.ingredientsPrompt(rows)) { try AI.applyIngredients($0, to: rows, total: recipe.macros) }
            note = "Calories per ingredient are estimates."
        } catch is CancellationError {} catch { note = error.localizedDescription }
    }
}
