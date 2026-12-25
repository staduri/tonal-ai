import LilacCore
import SwiftUI

struct MealsView: View {
    @Environment(AppStore.self) private var store
    @State private var day = DayKey(.now)
    @State private var extras = false
    @State private var importing = false

    private var record: DayRecord { store.day(day) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    DayStrip(day: $day)
                    if day > store.today { Text("Planned").font(.subheadline).foregroundStyle(Color.muted) }
                    Card { MacroBars(eaten: day > store.today ? record.planned : record.eaten, target: store.profile.target) }
                    ForEach(record.meals) { MealSection(day: day, meal: $0) }
                    extrasSection
                }
                .padding(.horizontal, Space.edge)
                .padding(.bottom, 32)
            }
            .background(Color.canvas)
            .navigationTitle(day == store.today ? "Meals" : day.long)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { NavigationLink { HistoryView() } label: { Label("History", systemImage: "calendar") } }
                ToolbarItem(placement: .topBarTrailing) { NavigationLink { UsualsView() } label: { Label("Your usuals", systemImage: "repeat") } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Bring in a Nuven meal", systemImage: "square.and.arrow.down") { importing = true }
                }
            }
            .sheet(isPresented: $extras) { ExtrasSheet(day: day) }
            .sheet(isPresented: $importing) { NuvenImportView(day: day) }
        }
        .onChange(of: store.today) { old, new in if day == old { day = new } }
    }

    private var extrasSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Extras")
            if !record.extras.isEmpty {
                Card {
                    VStack(spacing: 0) {
                        ForEach(record.extras) { e in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(e.name)
                                    Text([e.amount, e.estimated ? "estimate" : ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.footnote).foregroundStyle(Color.muted)
                                }
                                Spacer()
                                Text(kcal(e.macros.kcal)).font(.subheadline.monospacedDigit()).foregroundStyle(Color.muted)
                                Button("Remove \(e.name)", systemImage: "xmark") { store.edit(day) { $0.extras.removeAll { $0.id == e.id } } }
                                    .labelStyle(.iconOnly).font(.footnote).foregroundStyle(Color.muted).frame(width: 36, height: 44)
                            }
                            .frame(minHeight: 48)
                        }
                    }
                }
            }
            Button("Add something extra", systemImage: "plus") { extras = true }.buttonStyle(SoftButton())
        }
    }
}

/// One meal: check off, change, or make it the usual one. Used in Meals, in the weekly plan and from Today.
struct MealSection: View {
    @Environment(AppStore.self) private var store
    var day: DayKey
    var meal: Meal
    @State private var adding = false

    private var usual: Meal? { store.usualWeek.meals.first { $0.slot == meal.slot } }
    private func makeUsual() {
        var week = store.usualWeek
        week.meals.removeAll { $0.slot == meal.slot }
        week.meals.append(meal.freshCopy())
        week.meals.sort { MealSlot.allCases.firstIndex(of: $0.slot)! < MealSlot.allCases.firstIndex(of: $1.slot)! }
        store.setUsualWeek(week)
    }
    private var isUsual: Bool { usual.map { meal.samePlan(as: $0) } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(meal.title ?? meal.slot.name)
                if !meal.items.isEmpty {
                    Text(kcal(meal.isSettled || meal.hasAnyCheck ? meal.eaten.kcal : meal.planned.kcal)).font(.subheadline).foregroundStyle(Color.muted)
                }
                Spacer()
                if !meal.isSettled, day <= store.today {
                    Button("Ate all") { store.edit(day) { $0.eatAll(meal.slot) } }.font(.subheadline.weight(.semibold))
                }
                Menu {
                    Button("Add an ingredient", systemImage: "plus") { adding = true }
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
                } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36) }
                    .accessibilityLabel("\(meal.slot.name) options")
            }
            if meal.items.isEmpty {
                Button("Add an ingredient", systemImage: "plus") { adding = true }.buttonStyle(SoftButton())
            } else {
                Card { IngredientList(day: day, meal: meal) }.opacity(meal.skipped ? 0.5 : 1)
                if meal.skipped { Text("Skipped").font(.footnote).foregroundStyle(Color.muted) }
                // Without a usual, tomorrow starts blank again, so say so in plain sight.
                else if usual?.items.isEmpty ?? true {
                    Button("Make this my usual \(meal.slot.name.lowercased())", systemImage: "repeat", action: makeUsual).font(.subheadline.weight(.semibold))
                }
            }
        }
        .sheet(isPresented: $adding) {
            AddFoodSheet(title: "Add to \(meal.slot.name.lowercased())") { item in
                store.edit(day) { $0.update(meal.slot) { $0.items.append(item); $0.skipped = false } }
            }
        }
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
            ScrollView { if let m = store.day(day).meal(slot) { MealSection(day: day, meal: m).padding(Space.edge) } }
                .background(Color.canvas)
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
                    VStack(spacing: 4) {
                        Text(d.weekday.short.prefix(1)).font(.caption2).foregroundStyle(d == day ? Color.onLavender : Color.muted)
                        Text("\(d.day)").font(.subheadline.weight(d == store.today ? .bold : .regular))
                            .foregroundStyle(d == day ? Color.onLavender : d == store.today ? Color.lavender : Color.ink)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(d == day ? Color.lavender : .clear, in: .rect(cornerRadius: 12))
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
        Button { day = day.adding(step) } label: { Image(systemName: symbol).font(.footnote).frame(width: 26, height: 50).contentShape(.rect) }
            .accessibilityLabel(label)
    }
}

/// Pick a saved food, or add one by barcode, product photo, label photo or typing.
struct AddFoodSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var title: String
    var add: (MealItem) -> Void
    @State private var search = ""
    @State private var path: [FoodStep] = []

    private var matches: [Food] {
        store.foods.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Button("Scan a barcode", systemImage: "barcode.viewfinder") { path = [.scan] }
                    Button("Photograph the product", systemImage: "shippingbox") { path = [.product(barcode: nil, note: nil)] }
                    Button("Photograph a label", systemImage: "camera") { path = [.label(FoodDraft(name: search), note: nil)] }
                    Button("Type it in", systemImage: "square.and.pencil") { path = [.review(FoodDraft(name: search), note: nil)] }
                }
                if !matches.isEmpty {
                    Section("Your foods") {
                        ForEach(matches) { f in
                            Button { path = [.amount(f)] } label: {
                                LabeledContent(f.name) { Text("\(kcal(f.macros.kcal)) per \(amount(f.quantity, f.unit))\(f.estimated == true ? ", estimate" : "")").font(.footnote) }
                            }
                            .foregroundStyle(Color.ink)
                            .swipeActions {
                                Button("Delete", role: .destructive) { store.deleteFood(f) }.tint(.red)
                                Button("Edit") { path = [.edit(f)] }.tint(.lavender)
                            }
                        }
                    }
                } else if !store.foods.isEmpty {
                    Text("None of your foods match.").foregroundStyle(Color.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.canvas)
            .searchable(text: $search, prompt: "Search your foods")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .foodSteps($path) { f, quantity in
                add(MealItem(name: f.name, quantity: quantity, unit: f.unit, macros: f.macros(for: quantity), estimated: f.estimated))
                dismiss()
            }
        }
    }
}

/// "Any excess": describe it in words, check the estimate, add it.
struct ExtrasSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var day: DayKey
    @State private var text = ""
    @State private var found: [ExtraFood] = []
    @State private var busy = false
    @State private var problem: String?
    @State private var path: [FoodStep] = []
    @State private var addKey = false
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    TextField("2 samosas and a chai", text: $text, axis: .vertical).focused($typing).lineLimit(2...4)
                    Button { estimate() } label: {
                        let _ = store.connectionsVersion
                        HStack { Text(busy ? "Estimating" : "Estimate calories"); if busy { Spacer(); ProgressView() } }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || busy || !DeepSeekService.shared.isConnected)
                    if !DeepSeekService.shared.isConnected { Button("Add a DeepSeek key") { addKey = true } }
                    Button("Scan a barcode") { path = [.scan] }
                    Button("Photograph the product") { path = [.product(barcode: nil, note: nil)] }
                    Button("Photograph a label") { path = [.label(FoodDraft(), note: nil)] }
                    Button("Enter the numbers myself") { path = [.review(FoodDraft(name: text), note: nil)] }
                } header: { Text("What else did you eat?") } footer: {
                    if let problem { Text(problem).foregroundStyle(Color.rose) } else if !DeepSeekService.shared.isConnected {
                        Text("Estimates use DeepSeek. Add your key, or enter the numbers yourself.")
                    }
                }
                if !found.isEmpty {
                    Section("Check the estimate") {
                        ForEach($found) { $e in
                            VStack(alignment: .leading, spacing: 4) {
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
                                Text("\(e.amount)  P \(Int(e.macros.protein))  C \(Int(e.macros.carbs))  F \(Int(e.macros.fat))").font(.footnote).foregroundStyle(Color.muted)
                            }
                        }
                        .onDelete { found.remove(atOffsets: $0) }
                    }
                }
                if found.isEmpty, !store.recentExtras.isEmpty {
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
            .navigationTitle("Add extra").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { store.addExtras(found, on: day); dismiss() }.disabled(found.isEmpty)
                }
            }
            .sheet(isPresented: $addKey) { DeepSeekSheet() }
            .foodSteps($path) { f, quantity in
                store.addExtras([ExtraFood(name: f.name, amount: amount(quantity, f.unit), macros: f.macros(for: quantity), estimated: f.estimated == true)], on: day)
                dismiss()
            }
        }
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
            List {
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
                } else { ProgressView().frame(maxWidth: .infinity) }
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

    var body: some View {
        NavigationStack {
            Form {
                if let recipe {
                    Section {
                        Picker("Meal", selection: $slot) { ForEach(MealSlot.allCases) { Text($0.name).tag($0) } }
                        LabeledContent("Day", value: day.long)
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
                } else if let note { Text(note) } else { ProgressView().frame(maxWidth: .infinity) }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle(meal.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use for \(slot.name.lowercased())") {
                        store.edit(day) { d in
                            d.update(slot) { $0 = Meal(slot: slot, title: meal.name, items: items) }
                        }
                        dismiss()
                        done()
                    }
                    .disabled(items.isEmpty || busy)
                }
            }
        }
        .task {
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
            note = "Add a DeepSeek key in Settings to estimate calories per ingredient. You can still check them off."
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
