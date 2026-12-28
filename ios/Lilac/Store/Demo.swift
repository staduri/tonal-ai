#if DEBUG
import Foundation
import LilacCore

/// A made-up person for screenshots and the tour, in a throwaway database. Started with `-demo`, never in a release build.
/// `-demoMinute 765` holds the clock at 12:45.
enum Demo {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-demo")
    static let url = URL.temporaryDirectory.appending(path: "demo-\(ProcessInfo.processInfo.processIdentifier)/lilac.sqlite")

    static var now: Date {
        guard isOn, UserDefaults.standard.object(forKey: "demoMinute") != nil else { return .now }
        return DayKey(.now).date(minute: UserDefaults.standard.integer(forKey: "demoMinute"))
    }

    static var archive: Archive {
        let today = DayKey(.now), week = SampleWeek.usualWeek
        var days: [DayRecord] = (1...84).reversed().map { back in
            var d = week.makeDay(today.adding(-back))
            for slot in MealSlot.allCases where !(slot == .snack && back % 5 == 0) { d.eatAll(slot) }
            for a in d.activities where back % 9 != 0 { d.setStatus(.done, activity: a.id) }
            if back % 6 == 0 { d.extras = [ExtraFood(name: "Dark chocolate", amount: "2 squares", macros: Macros(kcal: 120, protein: 2, carbs: 9, fat: 8))] }
            return d
        }
        var now = week.makeDay(today)
        now.eatAll(.breakfast)
        var walk = PlannedActivity(kind: .walk, minutes: 20, startMinute: 7 * 60)
        (walk.status, walk.completion) = (.done, Completion(source: .manual))
        now.activities = [walk, PlannedActivity(kind: .run, minutes: 30, startMinute: 12 * 60), PlannedActivity(kind: .strength, focus: .fullBody, minutes: 40, startMinute: 18 * 60)]
        days.append(now)
        var p = Profile(name: "Sam", heightCm: 170, goalWeightKg: 70, kcalTarget: 2000)
        (p.activity, p.goal) = (.active, .lose)
        let tape = (0..<12).map { w in
            BodyMeasurement(day: today.adding(-7 * w - 1), neck: 38, chest: 100, stomach: 86 + Double(w) * 0.3, hip: 98, weightKg: 74 + Double(w) * 0.25)
        }
        return Archive(createdAt: .now, profile: p, schedule: Schedule(), usualWeek: week, foods: SampleWeek.foods, days: days, measurements: tape,
                       plannedWeeks: [today.weekStart], savedWorkouts: [], followedProgram: nil, hiddenHomeFoods: [])
    }
}
#endif
