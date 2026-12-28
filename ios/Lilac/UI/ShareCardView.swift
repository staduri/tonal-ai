import ImageIO
import LilacCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ShareSubject: Identifiable {
    case activity(PlannedActivity, DayKey), week(DayKey)

    var id: String {
        switch self {
        case .activity(let a, _): a.id.uuidString
        case .week(let start): start.description
        }
    }
    var day: DayKey {
        switch self {
        case .activity(_, let day): day
        case .week(let start): start
        }
    }
}

/// Choose what the card says, see the very picture that will be sent, then share it. Nothing leaves without the tap.
struct ShareCardView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var subject: ShareSubject

    /// Worked out once when the screen opens, so a sync can't change the card while it's being looked at.
    @State private var content: ShareStats?
    @State private var on: Set<String> = []
    @State private var showsName = false
    @State private var showsExercises = true
    @State private var picture: CGImage?
    @State private var file: SharedFile?
    @State private var problem: String?

    private var stats: [ShareStat] { content?.stats ?? [] }
    private var isFull: Bool { stats.count { $0.place == .tile && on.contains($0.id) } >= ShareStats.tileLimit }
    private var name: String { store.profile.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            CardList {
                Section { preview }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                if let content {
                    let open = stats.filter { !$0.isPrivate }, personal = stats.filter(\.isPrivate)
                    if !open.isEmpty || !content.exercises.isEmpty {
                        Section {
                            if !content.exercises.isEmpty { Toggle("Exercises and sets", isOn: $showsExercises) }
                            ForEach(open, content: toggle)
                        } header: { Text("On the card") } footer: {
                            if isFull { Text("The card is full. Turn something off to add another.") }
                        }
                    }
                    if !personal.isEmpty || !name.isEmpty {
                        Section {
                            if !name.isEmpty { Toggle("Your name, \(name)", isOn: $showsName) }
                            ForEach(personal, content: toggle)
                        } header: { Text("Private") } footer: { Text("Off unless you turn it on for this card.") }
                    }
                }
            }
            .tint(.lavender)
            .scrollContentBackground(.hidden).background(Color.canvas)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let problem { Text(problem).font(.small).foregroundStyle(Color.rose) }
                    Button("Share this card", action: share).buttonStyle(FilledButton()).disabled(picture == nil || file != nil)
                }
                .padding(Space.edge).background(Color.canvas)
            }
            .background { ShareSheet(file: $file) }
            .navigationTitle("Share").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await load() }
        .onChange(of: on) { draw() }
        .onChange(of: showsName) { draw() }
        .onChange(of: showsExercises) { draw() }
        // Still set only if iOS never said how sharing ended. The next card clears that file.
        .onDisappear { if file == nil { SharedFile.removeAll() } }
    }

    @ViewBuilder private var preview: some View {
        Group {
            if let picture {
                Image(decorative: picture, scale: 3).resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 24))
                    .accessibilityElement().accessibilityLabel(spoken).accessibilityAddTraits(.isImage)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).aspectRatio(ShareCard.size, contentMode: .fit)
            }
        }
        .frame(maxWidth: 300).frame(maxWidth: .infinity).padding(.vertical, 8)
    }

    private var shown: [ShareStat] { stats.filter { on.contains($0.id) } }

    private var spoken: String {
        guard let content else { return "" }
        let exercises = showsExercises && !content.exercises.isEmpty ? ["\(content.exercises.count) exercises, \(content.sets) sets"] : []
        return (["Card preview", showsName ? name : "", content.title, content.date].filter { !$0.isEmpty } + shown.map(\.text) + exercises).joined(separator: ". ")
    }

    private func toggle(_ s: ShareStat) -> some View {
        Toggle(s.text, isOn: Binding(get: { on.contains(s.id) }, set: { if $0 { on.insert(s.id) } else { on.remove(s.id) } }))
            .disabled(s.place == .tile && isFull && !on.contains(s.id))
    }

    private func load() async {
        guard content == nil else { return }
        SharedFile.removeAll()
        // Older numbers are never stored, so they are read again here and kept only in memory.
        let first = ShareStats.firstDay(for: subject.day)
        let recent = store.health.workouts, known = Set(recent.map(\.id))
        var older = (try? await HealthService.shared.workouts(from: first.date())) ?? []
        if store.days.values.contains(where: { $0.day >= first && $0.activities.contains { DayHistory.lacksNumbers($0) && $0.completion?.source == .tonal } }) {
            older += await TonalService.shared.recorded(from: first)
        }
        let recordings = recent + older.filter { !known.contains($0.id) }
        let days = Array(store.days.values), today = store.today
        var card = switch subject {
        case .activity(let a, let day): ShareStats.activity(a, on: day, days: days, recordings: recordings, today: today)
        case .week(let start): ShareStats.week(start, days: days, recordings: recordings, today: today)
        }
        card.stats += ShareStats.body(weights: store.health.weight, bodyFat: store.health.bodyFat, measurements: store.measurements,
                                      sex: store.profile.sex, heightCm: store.profile.heightCm, asOf: min(today, subject.day.weekStart.adding(6)))
        on = card.startingChoice
        content = card
        draw()
    }

    private func draw() {
        guard let content else { return }
        let renderer = ImageRenderer(content: ShareCard(content: content, name: showsName ? name : nil, shown: shown, showsExercises: showsExercises))
        renderer.scale = 3
        renderer.isOpaque = true
        picture = renderer.cgImage
    }

    private func share() {
        guard let picture else { return }
        problem = nil
        do { file = try SharedFile(picture) } catch { problem = "The picture couldn't be made. Try again." }
    }
}

/// The picture on its way to another app. It exists only while the share sheet is open.
struct SharedFile {
    let url: URL
    private static var folder: URL { URL.temporaryDirectory.appending(path: "share", directoryHint: .isDirectory) }

    init(_ picture: CGImage) throws {
        Self.removeAll()
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        url = Self.folder.appending(path: "Lilac.png")
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(out, picture, nil)
        // Pixels only: no date, place or device goes along.
        guard CGImageDestinationFinalize(out), let clean = SharePicture.withoutMetadata(data as Data) else { throw CocoaError(.fileWriteUnknown) }
        try clean.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func removeAll() { try? FileManager.default.removeItem(at: folder) }
}

/// `ShareLink` never says when it is finished, and the file has to go then.
private struct ShareSheet: UIViewControllerRepresentable {
    @Binding var file: SharedFile?

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        guard let file, host.presentedViewController == nil, host.viewIfLoaded?.window != nil else { return }
        let sheet = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { chosen, completed, _, _ in
            // Backing out of one app returns to the sheet, where another can still be picked.
            guard completed || chosen == nil else { return }
            SharedFile.removeAll()
            self.file = nil
        }
        host.present(sheet, animated: true)
    }
}
