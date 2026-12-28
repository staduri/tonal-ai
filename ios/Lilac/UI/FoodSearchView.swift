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

    private func row(_ f: Food) -> some View {
        Button { pick(f) } label: {
            LabeledContent(f.name) { Text("\(kcal(f.macros.kcal)) per \(amount(f.quantity, f.unit))\(f.estimated == true ? ", estimate" : "")").font(.small) }
        }
        .foregroundStyle(Color.ink)
        .swipeActions {
            if let edit {
                Button("Delete", role: .destructive) { store.forgetFood(f) }.tint(.red)
                Button("Edit") { edit(f) }.tint(.lavender)
            }
        }
    }
}

/// Pick a known food, or add one by barcode, photo of the pack or typing.
struct AddFoodSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var title: String
    var add: (MealItem) -> Void
    @State private var search = ""
    @State private var suggester = FoodSuggester()
    @State private var path: [FoodStep] = []
    @State private var added: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !added.isEmpty {
                    Section { Label("\(added.formatted()) added", systemImage: "checkmark.circle.fill").foregroundStyle(Color.lavender) }
                }
                if search.isEmpty { newFood }
                FoodMatches(text: search, suggester: suggester, edit: { path = [.edit($0)] }) { path = [.amount($0)] }
                // While searching, the foods come first.
                if !search.isEmpty { newFood }
            }
            .task(id: search) { await suggester.suggest(search, from: store.knownFoods) }
            .scrollContentBackground(.hidden)
            .background(Color.canvas)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your foods")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if added.isEmpty { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                else { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
            .foodSteps($path) { f, quantity in
                add(MealItem(name: f.name, quantity: quantity, unit: f.unit, macros: f.macros(for: quantity), estimated: f.estimated))
                // The alert about a failed save opens under this sheet, so get out of its way.
                guard store.problem == nil else { return dismiss() }
                // A meal is rarely one food, so stay here for the next one.
                added.append(f.name)
                (search, path) = ("", [])
                AccessibilityNotification.Announcement("\(f.name) added").post()
            }
        }
    }

    private var newFood: some View {
        Section {
            Button("Scan a barcode", systemImage: "barcode.viewfinder") { path = [.scan] }
            Button("Photograph the pack", systemImage: "camera") { path = [.product(barcode: nil, note: nil)] }
            Button("Type it in", systemImage: "square.and.pencil") { path = [.review(FoodDraft(name: search), note: nil)] }
        }
    }
}
