import Foundation

/// A made-up, filled-in week for the widget gallery and the tests. A new phone starts empty and never gets this.
public enum SampleWeek {
    public static let foods: [Food] = [
        food("Oats", 100, 380, 13, 67, 7),
        food("Milk", 100, 50, 3.4, 4.8, 1.8),
        food("Banana", 1, 105, 1.3, 27, 0.4, unit: "pc"),
        food("Pasta", 100, 355, 13, 71, 1.5),
        food("Tomato Sauce", 100, 45, 1.5, 8, 1),
        food("Chicken Breast", 100, 165, 31, 0, 3.6),
        food("Broccoli", 100, 35, 2.8, 7, 0.4),
        food("Apple", 1, 95, 0.5, 25, 0.3, unit: "pc"),
        food("Almonds", 30, 175, 6.4, 6.5, 15),
        food("Potatoes", 100, 87, 1.9, 20, 0.1),
        food("Salmon", 100, 208, 20, 0, 13),
        food("Olive Oil", 10, 88, 0, 0, 10),
    ]

    private static func food(_ name: String, _ qty: Double, _ kcal: Double, _ p: Double, _ c: Double, _ f: Double, unit: String = "g") -> Food {
        Food(name: name, quantity: qty, unit: unit, macros: Macros(kcal: kcal, protein: p, carbs: c, fat: f))
    }

    private static func item(_ name: String, _ quantity: Double) -> MealItem {
        guard let f = foods.first(where: { $0.name == name }) else { preconditionFailure("Unknown food \(name)") }
        return MealItem(name: name, quantity: quantity, unit: f.unit, macros: f.macros(for: quantity))
    }

    public static var meals: [Meal] {
        [
            Meal(slot: .breakfast, items: [item("Oats", 70), item("Milk", 200), item("Banana", 1)]),
            Meal(slot: .lunch, items: [item("Pasta", 90), item("Tomato Sauce", 150), item("Chicken Breast", 120), item("Broccoli", 150)]),
            Meal(slot: .snack, items: [item("Apple", 1), item("Almonds", 30)]),
            Meal(slot: .dinner, items: [item("Potatoes", 300), item("Salmon", 150), item("Broccoli", 150), item("Olive Oil", 10)]),
        ]
    }

    public static var usualWeek: UsualWeek {
        func tonal(_ focus: Focus) -> PlannedActivity { PlannedActivity(kind: .strength, focus: focus, minutes: 40) }
        let walk = PlannedActivity(kind: .walk, minutes: 20)
        return UsualWeek(meals: meals, days: [
            ActivityTemplate(weekday: .monday, activities: [PlannedActivity(kind: .swim, minutes: 30)]),
            ActivityTemplate(weekday: .tuesday, activities: [tonal(.fullBody)]),
            ActivityTemplate(weekday: .wednesday, activities: [tonal(.chestTriceps), PlannedActivity(kind: .bike, minutes: 30)]),
            ActivityTemplate(weekday: .thursday, activities: [walk]),
            ActivityTemplate(weekday: .friday, activities: [tonal(.fullBody)]),
            ActivityTemplate(weekday: .saturday, activities: [walk]),
            ActivityTemplate(weekday: .sunday, activities: [PlannedActivity(kind: .run, minutes: 45)]),
        ])
    }
}
