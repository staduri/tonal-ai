import LilacCore
import SwiftUI

/// Workouts kept under a name. Using one puts a copy on the day, so later edits here never change a planned day.
struct WorkoutLibraryView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SavedWorkout?
    @State private var deleting: SavedWorkout?
    @State private var note: String?
    @State private var creating: Creating?

    private struct Creating: Identifiable { let id = UUID(); var copying: CreatorDraft? }

    var body: some View {
        NavigationStack {
            CardList {
                Section {
                    Button("Create a workout", systemImage: "sparkles") { creating = Creating() }
                    NavigationLink { TonalBrowseView(day: nil) { creating = Creating(copying: $0) } } label: {
                        Label("Suggestions, programs and library from Tonal", systemImage: "square.stack")
                    }
                } footer: { Text("Describe what you want, or start from something Tonal made.") }
                if store.savedWorkouts.isEmpty {
                    Text("Nothing saved yet. Build a workout here, or save one while editing a day.").foregroundStyle(Color.muted)
                }
                ForEach(store.savedWorkouts) { w in
                    HStack {
                        Button { editing = w } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(w.name).foregroundStyle(Color.ink)
                                Text("\(w.exercises.count) exercise\(w.exercises.count == 1 ? "" : "s"), planned for \(w.minutes) min").font(.small).foregroundStyle(Color.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Edits it")
                        Menu {
                            Menu("Use on", systemImage: "calendar.badge.plus") {
                                ForEach(0..<14, id: \.self) { n in
                                    let day = store.today.adding(n)
                                    Button(day.long) { use(w, on: day) }
                                }
                            }
                            Button("Duplicate", systemImage: "plus.square.on.square") { store.saveWorkout(w.copy(among: store.savedWorkouts)) }
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = w }
                        } label: { Image(systemName: "ellipsis").frame(width: Space.touch, height: Space.touch).contentShape(.rect) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Use, duplicate or delete \(w.name)")
                    }
                    .swipeActions { Button("Delete") { deleting = w }.tint(.red) }
                }
                Section {
                    Button("Build one by hand", systemImage: "plus") {
                        editing = SavedWorkout(name: "", minutes: 40, exercises: [])
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle("Workouts").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            // The list can be long, so this stays in view.
            .safeAreaInset(edge: .bottom) {
                if let note {
                    Label(note, systemImage: "checkmark.circle.fill").foregroundStyle(Color.ink)
                        .frame(maxWidth: .infinity, minHeight: Space.touch, alignment: .leading)
                        .padding(.horizontal, Space.gap).background(Color.lavenderSoft, in: .rect(cornerRadius: 16)).padding(Space.edge)
                }
            }
            .sheet(item: $editing) { w in
                WorkoutEditorView(edit: WorkoutEdit(w), day: nil, isOnTonal: false) { edit in
                    let others = Set(store.savedWorkouts.filter { $0.id != w.id }.map(\.name))
                    let name = String(edit.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
                    store.saveWorkout(SavedWorkout(id: w.id, name: FreeName.pick(name, taken: others), minutes: edit.minutes, exercises: edit.exercises))
                }
            }
            .confirmationDialog("Delete \(deleting?.name ?? "this workout")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { w in
                Button("Delete", role: .destructive) { store.deleteWorkout(w.id) }
            } message: { _ in Text("Days that already use it keep their copy.") }
        }
        // Outside the stack, because a copy is handed over from a page pushed on top.
        .fullScreenCover(item: $creating) { WorkoutCreatorView(day: nil, copying: $0.copying) }
    }

    private func use(_ w: SavedWorkout, on day: DayKey) {
        var a = PlannedActivity(kind: .strength, minutes: w.minutes)
        a.apply(WorkoutEdit(w))
        store.edit(day) { $0.activities.append(a) }
        if store.day(day).activities.contains(where: { $0.id == a.id }) {
            note = "Added \(w.name) to \(day.long)."
            AccessibilityNotification.Announcement(note ?? "").post()
        }
    }
}
