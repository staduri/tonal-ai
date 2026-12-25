import LilacCore
import SwiftUI

// Stands in until the setup branch brings the real `TargetsView`. Delete this file then.

struct ProfileFields: View {
    @Binding var profile: Profile
    var body: some View {
        TextField("Name", text: $profile.name).textContentType(.givenName)
        Picker("Body type for the tape formula", selection: $profile.sex) { Text("Male").tag(Sex.male); Text("Female").tag(Sex.female) }
        number("Height", "cm", $profile.heightCm)
        OptionalNumber(title: "Goal weight", unit: "kg", value: $profile.goalWeightKg)
        OptionalNumber(title: "Goal body fat", unit: "%", value: $profile.goalBodyFat)
        number("Calories a day", "kcal", $profile.kcalTarget)
    }

    private func number(_ title: String, _ unit: String, _ v: Binding<Double>) -> some View {
        OptionalNumber(title: title, unit: unit, value: Binding(get: { v.wrappedValue > 0 ? v.wrappedValue : nil }, set: { v.wrappedValue = $0 ?? 0 }))
    }
}

struct TargetsView: View {
    @Environment(AppStore.self) private var store
    @State private var draft = Profile()
    @State private var was: Profile?

    init() {}

    var body: some View {
        Form {
            Section {
                ProfileFields(profile: $draft)
                share("Protein", $draft.proteinShare); share("Carbs", $draft.carbsShare); share("Fat", $draft.fatShare)
            } footer: {
                let total = Int(((draft.proteinShare + draft.carbsShare + draft.fatShare) * 100).rounded())
                if total != 100 { Text("Protein, carbs and fat add up to \(total)%. They should make 100%.").foregroundStyle(Color.rose) }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("You and targets").navigationBarTitleDisplayMode(.inline)
        .onAppear { if was == nil { (draft, was) = (store.profile, store.profile) } }
        .onDisappear(perform: save)
    }

    private func share(_ name: String, _ v: Binding<Double>) -> some View {
        Stepper("\(name) \(Int((v.wrappedValue * 100).rounded()))%", value: v, in: 0.05...0.7, step: 0.05)
    }

    private func save() {
        guard let was, draft.heightCm > 0, draft.kcalTarget > 0 else { return }
        var new = store.profile
        func take<T: Equatable>(_ path: WritableKeyPath<Profile, T>) {
            if draft[keyPath: path] != was[keyPath: path] { new[keyPath: path] = draft[keyPath: path] }
        }
        take(\.name); take(\.sex); take(\.heightCm); take(\.goalWeightKg); take(\.goalBodyFat)
        take(\.kcalTarget); take(\.proteinShare); take(\.carbsShare); take(\.fatShare)
        if new != store.profile { store.setProfile(new) }
        self.was = draft
    }
}
