import Foundation
import LilacCore

/// The person's foods with the built-in home foods under them. The built-in ones are never saved or shared.
extension AppStore {
    private static let homeFoods = HomeFoods.data.map(HomeFoodList.decode) ?? []

    var knownFoods: [Food] { HomeFoodList.merged(home: Self.homeFoods, own: foods, hidden: hiddenHomeFoods) }

    /// Deletes a food for good, including the built-in one of the same name that would otherwise come back.
    func forgetFood(_ food: Food) {
        if let hidden = HomeFoodList.hiding(food, home: Self.homeFoods, hidden: hiddenHomeFoods) { setHiddenHomeFoods(hidden) }
        if foods.contains(where: { $0.id == food.id }) { deleteFood(food) }
    }
}
