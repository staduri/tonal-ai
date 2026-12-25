import Foundation
import Observation

/// The one way a workout reaches Tonal. Tonal's create call can work and still time out, so a second copy is only
/// avoided by marking the workout first, sending one at a time, and looking for it before trying again.
/// Work runs in its own task: closing the screen that asked for it never stops it halfway.
@MainActor @Observable
public final class WorkoutSendQueue {
    public struct Port {
        /// Titles already on Tonal.
        public var titles: @MainActor () async throws -> Set<String>
        /// Makes the workout and returns its id. With `checkFirst` it looks for the title before making another.
        public var create: @MainActor (_ title: String, _ exercises: [ExercisePick], _ checkFirst: Bool) async throws -> String
        /// The session as it is stored right now, wherever it has been moved to.
        public var find: @MainActor (UUID) -> (day: DayKey, activity: PlannedActivity)?
        /// Changes the stored session.
        public var change: @MainActor (UUID, (inout PlannedActivity) -> Void) -> Void
        /// Titles Lilac has sent or tried to send.
        public var sentTitles: @MainActor () -> Set<String>
        /// The title before it is made unique.
        public var name: @MainActor (PlannedActivity, DayKey) -> String
        /// True when the answer proves nothing was made.
        public var wasRefused: @MainActor (Error) -> Bool

        public init(titles: @escaping @MainActor () async throws -> Set<String>, create: @escaping @MainActor (String, [ExercisePick], Bool) async throws -> String,
                    find: @escaping @MainActor (UUID) -> (day: DayKey, activity: PlannedActivity)?, change: @escaping @MainActor (UUID, (inout PlannedActivity) -> Void) -> Void,
                    sentTitles: @escaping @MainActor () -> Set<String>, name: @escaping @MainActor (PlannedActivity, DayKey) -> String, wasRefused: @escaping @MainActor (Error) -> Bool) {
            (self.titles, self.create, self.find, self.change) = (titles, create, find, change)
            (self.sentTitles, self.name, self.wasRefused) = (sentTitles, name, wasRefused)
        }
    }

    @ObservationIgnored private let port: Port
    @ObservationIgnored private var last: Task<[UUID: String], Never>?
    private var waiting: [UUID: Task<[UUID: String], Never>] = [:]
    /// The session being sent this moment.
    public private(set) var current: UUID?

    public init(_ port: Port) { self.port = port }

    public func isSending(_ id: UUID) -> Bool { waiting[id] != nil }

    /// Sends the sessions and returns what went wrong, by session. One that is already on its way is waited for, not sent again.
    public func send(_ ids: [UUID]) async -> [UUID: String] {
        var fresh: [UUID] = []
        for id in ids where waiting[id] == nil && !fresh.contains(id) { fresh.append(id) }
        if !fresh.isEmpty {
            let before = last
            let batch = Task {
                _ = await before?.value
                let problems = await self.run(fresh)
                for id in fresh { self.waiting[id] = nil }
                return problems
            }
            last = batch
            for id in fresh { waiting[id] = batch }
        }
        // Collected before the first wait, because a finished batch takes itself off the list.
        let batches = ids.compactMap { id in waiting[id].map { (id, $0) } }
        var problems: [UUID: String] = [:]
        for (id, batch) in batches { problems[id] = await batch.value[id] }
        return problems
    }

    private func run(_ ids: [UUID]) async -> [UUID: String] {
        defer { current = nil }
        var problems: [UUID: String] = [:]
        // Two sessions can share a name and a day, and a resend is matched by title, so every new one gets its own.
        var taken: Set<String>?, unread: Error?
        if ids.contains(where: { port.find($0)?.activity.workout.map { $0.tonalID == nil } ?? false }) {
            do { taken = try await port.titles().union(port.sentTitles()) } catch { unread = error }
        }
        for id in ids {
            current = id
            guard let (day, activity) = port.find(id), let draft = activity.workout else {
                problems[id] = "Not sent. This workout isn't on your plan any more."
                continue
            }
            guard draft.tonalID == nil else { continue }
            guard !draft.exercises.isEmpty else { problems[id] = "Not sent. This workout has no exercises."; continue }
            let unclear = draft.sending == true
            guard let title = draft.sendTitle(port.name(activity, day), taken: taken) else {
                problems[id] = "Not sent. Lilac first has to see what's already on your Tonal. \(unread?.localizedDescription ?? "")"
                continue
            }
            taken?.insert(title)
            port.change(id) { a in
                a.workout?.title = title
                a.workout?.sending = true
            }
            // Without the mark on disk, a lost answer could lead to a second copy.
            guard let marked = port.find(id)?.activity.workout, marked.sending == true, marked.title == title else {
                problems[id] = "Lilac couldn't save this workout, so it wasn't sent."
                continue
            }
            do {
                let made = try await port.create(title, draft.exercises, unclear)
                port.change(id) { a in
                    guard a.workout?.exercises == draft.exercises else { return }
                    a.workout?.tonalID = made
                    a.workout?.sending = nil
                }
                if port.find(id)?.activity.workout?.tonalID != made {
                    problems[id] = port.find(id) == nil ? "It's on your Tonal, but it was taken off your plan in the meantime."
                        : "It's on your Tonal, but Lilac couldn't save that. Send it again to settle it."
                }
            } catch {
                // A clear no means nothing was made, so the draft can change again. Anything else stays unsettled.
                if port.wasRefused(error), !unclear { port.change(id) { $0.workout?.sending = nil } }
                problems[id] = "\(error.localizedDescription) Your plan is saved. Sending again won't make a second copy."
            }
        }
        return problems
    }
}
