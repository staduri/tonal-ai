import Foundation
import LilacCore
import Observation

/// Every screen sends through here, so two of them, or leaving and coming back, never make a second copy on Tonal.
/// A workout has to be on a day first: that is where the send is recorded.
@MainActor @Observable
final class TonalSender {
    static let shared = TonalSender()

    private let queue = WorkoutSendQueue(.init(
        titles: { try await TonalService.shared.recentTitles() },
        create: { title, exercises, checkFirst in
            // Leaving the app must not cut the answer off.
            let hold = BackgroundHold.begin("Send to Tonal")
            defer { hold.end() }
            return try await TonalService.shared.create(title: title, exercises: exercises, checkFirst: checkFirst)
        },
        find: { AppStore.shared.session($0) },
        change: { id, change in
            guard let day = AppStore.shared.session(id)?.day else { return }
            AppStore.shared.edit(day) { d in
                guard let i = d.activities.firstIndex(where: { $0.id == id }) else { return }
                change(&d.activities[i])
            }
        },
        sentTitles: {
            Set(AppStore.shared.days.values.flatMap(\.activities).compactMap { a in a.workout.flatMap { $0.tonalID != nil || $0.sending == true ? $0.title : nil } })
        },
        name: { "\($0.title), \($1.brief)" },
        wasRefused: { error in
            switch error as? ServiceError {
            case .signedOut, .rejected: true
            case .server(_, let code): (400..<500).contains(code)
            default: false
            }
        }))

    /// The session being sent this moment.
    var current: UUID? { queue.current }
    func isSending(_ id: UUID) -> Bool { queue.isSending(id) }

    /// Returns what went wrong, by session. Nothing for a session means it is on Tonal.
    func send(_ items: [(day: DayKey, id: UUID)]) async -> [UUID: String] {
        for item in items where AppStore.shared.days[item.day] == nil {
            // A day that only exists as the usual week has to be saved before anything on it can be marked.
            AppStore.shared.edit(item.day) { _ in }
        }
        return await queue.send(items.map(\.id))
    }
}
