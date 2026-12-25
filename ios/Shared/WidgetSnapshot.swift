import Foundation
import LilacCore

/// What the widget needs to work out the next step by itself for a few days. Holds no weight or other body data.
struct WidgetSnapshot: Codable {
    var version = 1
    var days: [NextUpContext]

    static let kind = "NextUp"
    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.nuvenapp.lilac")?.appending(path: "next-up.json")
    }

    func save() {
        guard let url = Self.url, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func load() -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}

/// Words for a next-up card, shared by the app and the widget.
struct NextUpText {
    var title: String
    var detail: String
    var symbol: String

    init(_ next: NextUp, day: DayRecord, schedule: Schedule) {
        func foods(_ slot: MealSlot) -> String {
            let names = day.meal(slot)?.items.filter { !$0.isChecked }.map(\.name) ?? []
            return names.count > 3 ? names.prefix(3).joined(separator: ", ") + " +\(names.count - 3)" : names.joined(separator: ", ")
        }
        switch next {
        case .weighIn:
            (title, detail, symbol) = ("Step on the scale", "One reading a week keeps your trend going.", "scalemass.fill")
        case .activity(let a, let late):
            title = a.isOnTonal ? "\(a.title) on Tonal" : a.title
            detail = late ? "Still open from \(ReminderPlanner.clock(schedule.start(of: a)))" : "\(a.minutes) min, planned for \(ReminderPlanner.clock(schedule.start(of: a)))"
            symbol = a.kind.symbol
        case .meal(let slot):
            (title, detail, symbol) = (day.meal(slot)?.title ?? slot.name, foods(slot), slot.symbol)
        case .planNextWeek:
            (title, detail, symbol) = ("Plan next week", "Check next week's workouts and meals.", "calendar")
        case .measure:
            (title, detail, symbol) = ("Take your measurements", "A few minutes with a tape measure.", "ruler.fill")
        case .closeDay:
            (title, detail, symbol) = ("Close out today", "A few things aren't logged yet.", "moon.stars.fill")
        case .upcomingMeal(let slot, let minute):
            (title, detail, symbol) = ("\(day.meal(slot)?.title ?? slot.name) at \(ReminderPlanner.clock(minute))", foods(slot), slot.symbol)
        case .upcomingActivity(let a, let minute):
            (title, detail, symbol) = ("\(a.title) at \(ReminderPlanner.clock(minute))", "\(a.minutes) min\(a.isOnTonal ? " on Tonal" : "")", a.kind.symbol)
        case .emptyPlan:
            (title, detail, symbol) = ("Set up your day", "Add your first meal or workout.", "plus.circle.fill")
        case .allDone where NextUpEngine.isEmpty(day):
            (title, detail, symbol) = ("Nothing planned today", "Enjoy the day off.", "leaf.fill")
        case .allDone where NextUpEngine.hasOpenEnds(day):
            (title, detail, symbol) = ("Today is closed", "You can still log things below.", "moon.stars.fill")
        case .allDone:
            (title, detail, symbol) = ("Done for today", "Everything on today's plan is logged.", "checkmark.seal.fill")
        }
    }
}

extension MealSlot {
    var symbol: String {
        switch self {
        case .breakfast: "sunrise.fill"
        case .lunch: "sun.max.fill"
        case .snack: "leaf.fill"
        case .dinner: "moon.fill"
        }
    }
}
