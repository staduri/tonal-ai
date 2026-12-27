import Foundation

/// What one tap on the Next up card changed, so it can be put back. The card that follows sits in the same place,
/// which makes a wrong tap easy.
public struct CardStep: Hashable, Sendable, Identifiable {
    private enum Change: Hashable, Sendable {
        case meal(was: Meal, now: Meal)
        case activity(was: PlannedActivity, now: PlannedActivity)
    }

    public let id = UUID()
    public let day: DayKey
    /// Such as "Lunch logged".
    public let text: String
    private let change: Change

    /// Nil when the tap changed nothing.
    public init?(meal slot: MealSlot, from old: DayRecord, to new: DayRecord) {
        guard let was = old.meal(slot), let now = new.meal(slot), was != now else { return nil }
        (day, change) = (new.day, .meal(was: was, now: now))
        text = "\(slot.name) \(now.skipped ? "skipped" : "logged")"
    }

    public init?(activity id: UUID, from old: DayRecord, to new: DayRecord) {
        guard let was = old.activities.first(where: { $0.id == id }), let now = new.activities.first(where: { $0.id == id }), was != now else { return nil }
        (day, change) = (new.day, .activity(was: was, now: now))
        text = "\(now.title) \(now.status == .skipped ? "skipped" : "done")"
    }

    /// False once something else has changed it, such as a recording from the Watch. Undoing would lose that.
    public func canUndo(in record: DayRecord) -> Bool {
        guard record.day == day else { return false }
        return switch change {
        case .meal(_, let now): record.meal(now.slot) == now
        case .activity(_, let now): record.activities.contains(now)
        }
    }

    public func undo(in record: inout DayRecord) {
        guard canUndo(in: record) else { return }
        switch change {
        case .meal(let was, _): record.update(was.slot) { $0 = was }
        case .activity(let was, _):
            guard let i = record.activities.firstIndex(where: { $0.id == was.id }) else { return }
            record.activities[i] = was
        }
    }
}
