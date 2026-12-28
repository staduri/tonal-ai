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

/// A change to one or more meals that Lilac made in one tap (fitting amounts, planning empty meals), so it can be put back.
public struct MealStep: Hashable, Sendable, Identifiable {
    public let id = UUID()
    public let day: DayKey
    /// Such as "Amounts fitted".
    public let text: String
    private let was: [MealSlot: Meal], now: [MealSlot: Meal]
    private let wasAuto: [Meal]
    private let hadAuto: Bool

    /// Nil when no meal changed.
    public init?(from old: DayRecord, to new: DayRecord, text: String) {
        guard old.day == new.day else { return nil }
        let slots = MealSlot.allCases.filter { old.meal($0) != new.meal($0) }
        guard !slots.isEmpty else { return nil }
        (day, self.text) = (new.day, text)
        was = Dictionary(uniqueKeysWithValues: slots.compactMap { s in old.meal(s).map { (s, $0) } })
        now = Dictionary(uniqueKeysWithValues: slots.compactMap { s in new.meal(s).map { (s, $0) } })
        wasAuto = (old.autoMeals ?? []).filter { slots.contains($0.slot) }
        hadAuto = old.autoMeals != nil
    }

    private var slots: [MealSlot] { MealSlot.allCases.filter { was[$0] != nil || now[$0] != nil } }

    /// False once any of those meals changed again. Undoing would lose that.
    public func canUndo(in record: DayRecord) -> Bool {
        record.day == day && slots.allSatisfy { record.meal($0) == now[$0] }
    }

    public func undo(in record: inout DayRecord) {
        guard canUndo(in: record) else { return }
        let changed = slots
        record.meals = MealSlot.allCases.compactMap { changed.contains($0) ? was[$0] : record.meal($0) }
        let auto = (record.autoMeals ?? []).filter { !changed.contains($0.slot) } + wasAuto
        record.autoMeals = auto.isEmpty && !hadAuto ? nil : auto
    }
}
