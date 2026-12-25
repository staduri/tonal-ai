import Foundation
import LilacCore

extension AppStore {
    /// A strength session as it is saved now, on whatever day it has been moved to.
    func session(_ id: UUID) -> (day: DayKey, activity: PlannedActivity)? {
        for d in days.values { if let a = d.activities.first(where: { $0.id == id }) { return (d.day, a) } }
        return nil
    }

    /// Puts a finished workout on a day. `placed` is where it already is: that session changes, and moves if the day
    /// did. Returns the session, or nil when it wasn't saved.
    func put(_ edit: WorkoutEdit, on day: DayKey, placed: UUID?) -> UUID? {
        var id = placed
        if let placed, let old = session(placed) {
            if old.activity.isUnsettled { return placed }
            if old.activity.status != .planned || old.activity.isOnTonal {
                id = nil
            } else if old.day != day {
                self.edit(day) { $0.activities.append(old.activity) }
                guard days[day]?.activities.contains(where: { $0.id == placed }) == true else { return nil }
                self.edit(old.day) { $0.remove(activity: placed) }
            }
        }
        var out: UUID?
        self.edit(day) { out = $0.place(edit, on: id) }
        guard let out, session(out)?.activity.workout?.exercises == edit.exercises.regrouped() else { return nil }
        return out
    }

    /// Puts one of Tonal's workouts on a day as it is. False when it wasn't saved.
    func put(tonals a: PlannedActivity, on day: DayKey) -> Bool {
        edit(day) { $0.fill(withTonals: a) }
        return days[day]?.activities.contains { $0.workout?.tonalID == a.workout?.tonalID } == true
    }

    /// Places a program's workouts and remembers it. Returns how many days changed, or nil when something wasn't saved.
    func follow(_ p: TonalProgram, from start: DayKey, details: [String: TonalWorkoutDetail], movements: [TonalMovement]) -> Int? {
        if let old = followedProgram, old.id != p.id || old.started != start { guard stopFollowing() else { return nil } }
        // First, so an interrupted follow can still be stopped or finished.
        let mark = FollowedProgram(id: p.id, name: p.name, started: start)
        setProgram(mark)
        guard followedProgram == mark else { return nil }
        let changed = p.placed(from: start, today: today, days: days, usual: usualWeek, details: details, movements: movements)
        return saveAll(changed) ? changed.count : nil
    }

    /// Takes the program's sessions still ahead off the plan. What was done or edited stays.
    @discardableResult
    func stopFollowing() -> Bool {
        guard let p = followedProgram else { return true }
        guard saveAll(TonalProgram.removed(p.id, today: today, days: days, usual: usualWeek)) else { return false }
        setProgram(nil)
        return followedProgram == nil
    }

    private func saveAll(_ records: [DayRecord]) -> Bool {
        for r in records {
            edit(r.day) { $0 = r }
            guard days[r.day] == r else { return false }
        }
        return true
    }
}
