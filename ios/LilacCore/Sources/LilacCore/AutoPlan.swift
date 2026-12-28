import Foundation

/// A Tonal program the person follows inside Lilac. Joining it on Tonal happens in Tonal's own app.
public struct FollowedProgram: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var started: DayKey
    public init(id: String, name: String, started: DayKey) {
        self.id = id
        self.name = name
        self.started = started
    }
}

/// What an automatic plan may touch: empty slots, the untouched usual week and its own earlier work.
public extension DayRecord {
    func canReplace(_ slot: MealSlot, usual: UsualWeek) -> Bool {
        guard !closed, let mine = meal(slot), !mine.skipped, !mine.hasAnyCheck else { return !closed && meal(slot) == nil }
        if mine.items.isEmpty { return true }
        return [usual.meals, autoMeals ?? []].contains { $0.first { $0.slot == slot }.map(mine.samePlan) ?? false }
    }

    /// The meal is the usual one, with the amounts the person set there.
    func followsUsual(_ slot: MealSlot, usual: UsualWeek) -> Bool {
        guard let mine = meal(slot), !mine.items.isEmpty, let theirs = usual.meals.first(where: { $0.slot == slot }) else { return false }
        return mine.samePlan(as: theirs)
    }

    func canReplaceActivities(usual: UsualWeek) -> Bool {
        guard !closed, activities.allSatisfy({ $0.status == .planned && $0.workout?.tonalID == nil && $0.workout?.sending != true && $0.workout?.custom != true }) else { return false }
        if activities.isEmpty { return true }
        let mine = activities.map(\.plan)
        return mine == usual.activities(on: day.weekday).map(\.plan) || mine == autoActivities?.map(\.plan)
    }
}
