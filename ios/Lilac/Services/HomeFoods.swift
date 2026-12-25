import Foundation

/// The household's own foods, bundled from a file that isn't in git. Empty in a build made without it.
enum HomeFoods {
    static var data: Data? { Bundle.main.url(forResource: "home-foods", withExtension: "json").flatMap { try? Data(contentsOf: $0) } }
}
