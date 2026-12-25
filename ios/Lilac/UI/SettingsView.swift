import LilacCore
import SwiftUI
import UniformTypeIdentifiers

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

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var profile = Profile()
    @State private var schedule = Schedule()
    @State private var loaded = false
    @State private var importing = false
    @State private var message: String?
    /// Opens at "When nothing arrives" instead of the top.
    var showsSources = false
    @State private var signIn: SignInSheet.Service?

    var body: some View {
        let _ = store.connectionsVersion
        NavigationStack {
            ScrollViewReader { scroll in
            Form {
                Section("Connections") {
                    TonalSignedOutRows { signIn = .tonal }
                    ConnectionRows()
                }
                Section { BackupRows(); RestoreButton(done: { (profile, schedule) = (store.profile, store.schedule) }, offersUndo: true) } header: { Text("Backup") } footer: {
                    Text("Backups are encrypted and leave out anything read from Apple Health, which syncs back by itself. Progress photos aren't in them either: they stay only on this iPhone.")
                }
                Section {
                    ProfileFields(profile: $profile)
                    share("Protein", $profile.proteinShare); share("Carbs", $profile.carbsShare); share("Fat", $profile.fatShare)
                } header: { Text("You") } footer: {
                    let total = Int(((profile.proteinShare + profile.carbsShare + profile.fatShare) * 100).rounded())
                    if total != 100 { Text("Protein, carbs and fat add up to \(total)%. They should make 100%.").foregroundStyle(Color.rose) }
                }
                Section {
                    if let state = store.sources.notifications, state != .allowed {
                        Button("Turn on notifications") { Task { await Notifier.shared.turnOn() } }
                    }
                    Toggle("Lunch and dinner", isOn: $schedule.remindMeals)
                    Toggle("Workouts and walks", isOn: $schedule.remindActivities)
                    if schedule.remindActivities { ActivityLeadPicker(options: $schedule.options) }
                    Toggle("Plan the week on Sunday", isOn: $schedule.remindWeekly)
                    Toggle("Log your day, in the evening", isOn: $schedule.remindCloseOut)
                } header: { Text("Reminders") } footer: {
                    if schedule.remindMeals || schedule.remindCloseOut { Text("Meal and evening reminders pause after 3 days with nothing logged. They come back when you log something.") }
                }
                SummaryReminderSection(options: $schedule.options)
                MeasureReminderSection(options: $schedule.options)
                SourceReminderSection(options: $schedule.options)
                Section("Usual times") {
                    MinutePicker(title: "Breakfast", minute: $schedule.breakfast)
                    MinutePicker(title: "Lunch", minute: $schedule.lunch)
                    MinutePicker(title: "Snack", minute: $schedule.snack)
                    MinutePicker(title: "Dinner", minute: $schedule.dinner)
                    MinutePicker(title: "Strength", minute: $schedule.strength)
                    MinutePicker(title: "Cardio", minute: $schedule.cardio)
                    MinutePicker(title: "Dog walk", minute: $schedule.walk)
                    MinutePicker(title: "Close-out", minute: $schedule.closeOut)
                }
                Section {
                    if let data = try? PlanFile(usualWeek: store.usualWeek, foods: store.foods).data() {
                        ShareLink("Send my usual week", item: SharedPlan(data: data), preview: SharePreview("Lilac plan"))
                    }
                    Button("Open a plan or history file") { importing = true }
                        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { open($0) }
                } header: { Text("Share") } footer: { Text("A plan file holds meals, foods and workouts only. AirDrop it to the other iPhone.") }
                if let e = BuildInfo.expires {
                    Section { LabeledContent("This build works until", value: e.formatted(date: .abbreviated, time: .omitted)) }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .task {
                guard showsSources else { return }
                // Again once rows above have settled. The Watch row is in the middle, with the section's title above it.
                for wait in [100, 500] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    scroll.scrollTo(DataSource.watch.rawValue, anchor: .center)
                }
            }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} }
        }
        .onAppear {
            guard !loaded else { return }
            (profile, schedule, loaded) = (store.profile, store.schedule, true)
        }
        .task { await store.checkNotifications() }
        .sheet(item: $signIn) { SignInSheet(service: $0) }
        // "Last received" should be current. Its own task, so closing Settings doesn't cut a sync short.
        .onChange(of: store.connectionsVersion, initial: true) { Task { await store.refresh() } }
        .onDisappear {
            guard loaded else { return }
            if profile != store.profile, profile.heightCm > 0, profile.kcalTarget > 0 { store.setProfile(profile) }
            if schedule != store.schedule { store.setSchedule(schedule) }
        }
    }

    private func share(_ name: String, _ v: Binding<Double>) -> some View {
        Stepper("\(name) \(Int((v.wrappedValue * 100).rounded()))%", value: v, in: 0.05...0.7, step: 0.05)
    }

    private func open(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { message = store.importPlan(try PlanFile.read(try Data(contentsOf: url))) } catch { message = "Lilac couldn't read that file." }
    }
}

struct SharedPlan: Transferable {
    var data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { $0.data }.suggestedFileName("Lilac plan.json")
    }
}
