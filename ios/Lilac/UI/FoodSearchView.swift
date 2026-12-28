import LilacCore
import Observation
import SwiftUI

/// Asks DeepSeek which known foods the typed text could mean. Run it from `.task(id:)`, so a new letter cancels the wait and the request.
@MainActor @Observable
final class FoodSuggester {
    private(set) var suggested = FoodSuggestions()
    private(set) var isAsking = false

    func suggest(_ text: String, from known: [Food]) async {
        isAsking = false
        guard suggested.typed(text), DeepSeekService.shared.isConnected, !known.isEmpty else { return }
        let list = Array(known.prefix(300))
        do {
            try await Task.sleep(for: FoodSuggestions.pause)
            isAsking = true
            let found = try await DeepSeekService.shared.ask(AI.foodMatchPrompt(text, foods: list)) { try AI.parseFoodMatches($0, foods: list) }
            guard !Task.isCancelled else { return }
            suggested.accept(found, for: text)
        } catch {
            // The matches found on the phone are already there, so a failure needs no message.
        }
        // A cancelled search leaves this to the one that replaced it.
        if !Task.isCancelled { isAsking = false }
    }
}

/// Known foods for the typed text: matches on the phone straight away, then DeepSeek's. Goes inside a List or Form.
struct FoodMatches: View {
    @Environment(AppStore.self) private var store
    var text: String
    var suggester: FoodSuggester
    /// Set to list everything before anything is typed, with swipes to edit and delete.
    var edit: ((Food) -> Void)?
    /// Set for ticking several foods: the amount of each ticked one, by food id.
    var picked: [UUID: Double]?
    /// Opens the amount of a ticked food.
    var change: ((Food) -> Void)?
    var pick: (Food) -> Void

    var body: some View {
        let known = store.knownFoods, asking = suggester.isAsking
        let local = edit == nil && text.trimmingCharacters(in: .whitespaces).count < 2 ? [] : FoodFinder.local(text, in: known)
        let shown = edit == nil ? Array(local.prefix(5)) : local
        // Only what isn't on screen already, and only while it still exists.
        let more = suggester.suggested.foods.filter { f in known.contains(f) && !shown.contains { $0.id == f.id } }
        if !shown.isEmpty { Section("Your foods") { ForEach(shown) { row($0) } } }
        if !more.isEmpty { Section("Could also be") { ForEach(more) { row($0) } } }
        if asking {
            Section { HStack { Text("Looking for close matches").foregroundStyle(Color.muted); Spacer(); ProgressView() } }
        } else if edit != nil, shown.isEmpty, more.isEmpty, !known.isEmpty {
            Section { Text("None of your foods match. Scan, photograph or type it in instead.").foregroundStyle(Color.muted) }
        }
    }

    @ViewBuilder private func row(_ f: Food) -> some View {
        if let picked {
            PickRow(food: f, chosen: picked[f.id], tap: { pick(f) }, change: { change?(f) })
                .swipeActions { swipes(f) }
        } else {
            Button { pick(f) } label: {
                LabeledContent(f.name) { Text(per(f)).font(.small) }
            }
            .foregroundStyle(Color.ink)
            .swipeActions { swipes(f) }
        }
    }

    @ViewBuilder private func swipes(_ f: Food) -> some View {
        if let edit {
            Button("Delete", role: .destructive) { store.forgetFood(f) }.tint(.red)
            Button("Edit") { edit(f) }.tint(.lavender)
        }
    }
}

private func per(_ f: Food) -> String { "\(kcal(f.macros.kcal)) per \(amount(f.quantity, f.unit))\(f.estimated == true ? ", estimate" : "")" }

/// A food that can be ticked for a meal. Once ticked, its amount sits beside it and opens the amount page.
private struct PickRow: View {
    var food: Food
    var chosen: Double?
    var tap: () -> Void
    var change: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: tap) {
                HStack(spacing: 8) {
                    CheckMark(on: chosen != nil)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(food.name).foregroundStyle(Color.ink)
                        Text(per(food)).font(.small).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(food.name)
            .accessibilityValue(chosen.map { "Picked, \(amount($0, food.unit))" } ?? "Not picked")
            .accessibilityAddTraits(chosen != nil ? .isSelected : [])
            if let chosen {
                Button(action: change) {
                    Text(amount(chosen, food.unit))
                        .font(.small.monospacedDigit())
                        .foregroundStyle(Color.lavender)
                        .frame(minWidth: 56, minHeight: Space.touch, alignment: .trailing)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change amount of \(food.name), \(amount(chosen, food.unit))")
            }
        }
        .frame(minHeight: Space.touch)
        .sensoryFeedback(.selection, trigger: chosen != nil)
    }
}

/// Tick several foods for a meal, each with the amount it will get, then add them all, fitted or as they are.
/// Scanning, photographing or typing a food in ends with it ticked too.
struct AddFoodSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var title: String
    var slot: MealSlot
    /// The day it was opened for, so the last amounts come from the right days.
    var day: DayKey
    /// The ticked foods as items, and whether to fit their amounts.
    var add: (_ items: [MealItem], _ fit: Bool) -> Void
    @State private var search = ""
    @State private var suggester = FoodSuggester()
    @State private var path: [FoodStep] = []
    @State private var picks: [Pick] = []
    @State private var isAdded = false
    /// False for a moment after the amount page closes: its button sat where "Add" now is, so a double tap would add the meal.
    @State private var steady = true

    struct Pick: Equatable { var food: Food; var amount: Double }

    private var amounts: [UUID: Double] { Dictionary(picks.map { ($0.food.id, $0.amount) }, uniquingKeysWith: { a, _ in a }) }

    var body: some View {
        NavigationStack(path: $path) {
            CardList {
                if search.isEmpty { newFood }
                FoodMatches(text: search, suggester: suggester, edit: { path = [.edit($0)] }, picked: amounts, change: { f in
                    path = [.amount(f, start: amounts[f.id])]
                }) { toggle($0) }
                // While searching, the foods come first.
                if !search.isEmpty { newFood }
            }
            .task(id: search) { await suggester.suggest(search, from: store.knownFoods) }
            .scrollContentBackground(.hidden)
            .background(Color.canvas)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your foods")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) { if !picks.isEmpty { buttons } }
            .foodSteps($path) { f, quantity in
                // A new food, or a new amount for a ticked one.
                if let i = picks.firstIndex(where: { $0.food.id == f.id }) { picks[i].amount = quantity } else { picks.append(Pick(food: f, amount: quantity)) }
                (search, path) = ("", [])
                steady = false
                Task { try? await Task.sleep(for: .milliseconds(700)); steady = true }
                AccessibilityNotification.Announcement("\(f.name), \(amount(quantity, f.unit))").post()
            }
        }
        .interactiveDismissDisabled(!picks.isEmpty)
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            Button("Add \(picks.count) and fit amounts") { finish(fit: true) }.buttonStyle(FilledButton())
            Button("Add as they are") { finish(fit: false) }.font(.strong).frame(maxWidth: .infinity, minHeight: Space.touch)
        }
        .padding(Space.edge)
        .background(Color.canvas)
        .allowsHitTesting(steady)
    }

    private func toggle(_ f: Food) {
        if let i = picks.firstIndex(where: { $0.food.id == f.id }) {
            picks.remove(at: i)
            return
        }
        let start = store.lastAmount(of: f, in: slot, upTo: day) ?? MealPlanner.typicalAmount(of: f)
        picks.append(Pick(food: f, amount: start))
    }

    private func finish(fit: Bool) {
        guard !isAdded, !picks.isEmpty else { return }
        isAdded = true
        add(picks.map { MealItem(name: $0.food.name, quantity: $0.amount, unit: $0.food.unit, macros: $0.food.macros(for: $0.amount), estimated: $0.food.estimated) }, fit)
        dismiss()
    }

    private var newFood: some View {
        Section {
            Button("Scan a barcode", systemImage: "barcode.viewfinder") { path = [.scan] }
            Button("Photograph the pack", systemImage: "camera") { path = [.product(barcode: nil, note: nil)] }
            Button("Type it in", systemImage: "square.and.pencil") { path = [.review(FoodDraft(name: search), note: nil)] }
        }
    }
}
