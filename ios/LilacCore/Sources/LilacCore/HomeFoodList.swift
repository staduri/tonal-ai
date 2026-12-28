import CryptoKit
import Foundation

/// Foods built into the app. They sit under the person's own list and are never copied into it, so an update can improve them.
public enum HomeFoodList {
    /// Reads row by row: one odd row must not hide the rest.
    public static func decode(_ data: Data) -> [Food] {
        struct Row: Decodable {
            var food: Food?
            struct Raw: Decodable { var name: String; var quantity: Double; var unit: String; var macros: Macros }
            init(from decoder: Decoder) throws {
                guard let r = try? Raw(from: decoder) else { return }
                let name = r.name.trimmingCharacters(in: .whitespacesAndNewlines), unit = r.unit.trimmingCharacters(in: .whitespacesAndNewlines)
                let f = Food(id: HomeFoodList.id(name), name: name, quantity: r.quantity, unit: unit, macros: r.macros)
                if !name.isEmpty, !unit.isEmpty, f.hasSaneNumbers { food = f }
            }
        }
        var seen = Set<String>()
        return ((try? JSONDecoder().decode([Row].self, from: data)) ?? []).compactMap(\.food).filter { seen.insert(key($0.name)).inserted }
    }

    /// The person's version of a food wins, even after they renamed it. Deleted ones stay away.
    public static func merged(home: [Food], own: [Food], hidden: [String]) -> [Food] {
        let gone = Set(hidden.map(key) + own.map { key($0.name) }), ids = Set(own.map(\.id))
        return own + home.filter { !gone.contains(key($0.name)) && !ids.contains($0.id) }
    }

    /// What to remember after `food` is deleted, or nil when it has no built-in version that could come back.
    public static func hiding(_ food: Food, home: [Food], hidden: [String]) -> [String]? {
        guard let built = home.first(where: { $0.id == food.id || key($0.name) == key(food.name) }), !hidden.map(key).contains(key(built.name)) else { return nil }
        return hidden + [built.name]
    }

    public static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The same id in every build, so an edited copy still replaces the food it came from.
    static func id(_ name: String) -> UUID {
        let b = Array(SHA256.hash(data: Data("home|\(key(name))".utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

extension Food {
    var hasSaneNumbers: Bool {
        quantity.isFinite && quantity > 0 && quantity <= 100_000
            && [macros.kcal, macros.protein, macros.carbs, macros.fat].allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 100_000 }
    }
}

// MARK: - Foods someone doesn't eat

public enum FoodAvoidance {
    /// "No peanuts, dairy and pork" becomes three entries.
    public static func list(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.replacingOccurrences(of: #"\s+(and|or)\s+|[,;&/\n]"#, with: ",", options: [.regularExpression, .caseInsensitive])
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "."))) }
            .filter { !words($0).isEmpty && seen.insert($0.lowercased()).inserted }.prefix(20).map { String($0.prefix(100)) }
    }

    /// Goes by the words in the name only. It can't know what is inside a product.
    public static func avoids(_ name: String, _ avoided: [String]) -> Bool {
        let has = Set(words(name))
        return avoided.contains { a in
            let all = words(a), w = all.filter { !asking.contains($0) && !allergy.contains($0) }
            guard !w.isEmpty else { return false }
            if w.allSatisfy(has.contains) { return true }
            // With an allergy, any food named counts. Leaving out too much is the safe mistake.
            if !allergy.isDisjoint(with: all), !has.isDisjoint(with: w) { return true }
            return !groupsNamed(in: w).isDisjoint(with: has)
        }
    }

    /// Every food in the groups a phrase names, whatever other words are around them. A kind of a group is only itself:
    /// avoiding almond milk says nothing about dairy, or goat meat about chicken.
    private static func groupsNamed(in w: [String]) -> Set<String> {
        var found = Set<String>()
        for (i, word) in w.enumerated() {
            let before = i > 0 ? w[i - 1] : ""
            if let pair = groups["\(before) \(word)"] { found.formUnion(pair); continue }
            if word == "milk" && plantMilks.contains(before) || word == "meat" && meat.contains(before) { continue }
            found.formUnion(groups[word] ?? [])
        }
        return found
    }

    private static let plantMilks: Set<String> = ["almond", "oat", "soy", "soya", "coconut", "rice", "cashew", "hazelnut", "hemp", "pea"]
    /// Words around the food in what someone types. They stay in food names, where "tree" or "free" may matter.
    private static let asking = set("a an the my our your his her their he she we they it is am are be has have had having get got of to in on from for with without free tree please really very severe severely mild strict strictly bad badly reaction sensitive sensitivity can't cant cannot can won't wont avoid avoiding hate like dislike love contain containing anything made like also never so too diet based kind type every wife husband kid son daughter partner")
    private static let allergy = set("allergy allergic allergen intolerant intolerance anaphylaxis anaphylactic")

    private static let filler: Set<String> = ["no", "not", "any", "i", "don't", "dont", "do", "eat", "all", "food", "product", "stuff", "none", "nothing", "anything"]

    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && $0 != "'" }.map { singular(String($0)) }.filter { !filler.contains($0) }
    }

    private static func singular(_ w: String) -> String {
        if w.count > 4, w.hasSuffix("ies") { return w.dropLast(3) + "y" }
        if w.count > 4, ["oes", "shes", "ches", "xes"].contains(where: w.hasSuffix) { return String(w.dropLast(2)) }
        return w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") && !w.hasSuffix("us") ? String(w.dropLast()) : w
    }

    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    private static let dairy = set("milk cheese yogurt yoghurt curd paneer butter cream ghee whey kefir cheddar mozzarella parmesan feta ricotta skyr quark dairy lactose buttermilk casein lassi")
    private static let fish = set("fish salmon tuna cod trout sardine anchovy mackerel haddock tilapia halibut herring seabass")
    private static let shellfish = set("shellfish shrimp prawn crab lobster scallop mussel clam oyster squid")
    private static let pork = set("pork bacon ham prosciutto salami chorizo pancetta pepperoni")
    private static let redMeat = pork.union(set("beef steak lamb mutton veal goat"))
    private static let meat = redMeat.union(set("meat chicken turkey duck sausage mince keema meatball burger"))
    private static let egg = set("egg omelette omelet mayonnaise mayo")
    private static let nuts = set("nut peanut almond cashew walnut pistachio hazelnut pecan macadamia praline marzipan nutella")
    private static let gluten = set("gluten wheat bread pasta noodle spaghetti penne macaroni flour roti chapati naan paratha toast bagel cracker couscous barley rye seitan semolina croissant tortilla wrap")
    private static let groups: [String: Set<String>] = [
        "dairy": dairy, "lactose": dairy, "milk": dairy, "fish": fish, "seafood": fish.union(shellfish), "shellfish": shellfish, "pork": pork, "red meat": redMeat,
        "meat": meat, "egg": egg, "nut": nuts, "gluten": gluten, "coeliac": gluten, "celiac": gluten, "pescatarian": meat, "wheat": gluten.subtracting(["barley", "rye"]), "soy": set("soy soya tofu tempeh edamame"),
        "vegetarian": meat.union(fish).union(shellfish), "veggie": meat.union(fish).union(shellfish),
        "vegan": meat.union(fish).union(shellfish).union(dairy).union(egg).union(["honey"]),
    ]
}

// MARK: - Finding a food by typing

public enum FoodFinder {
    /// Instant and offline. Best matches first; no text means everything by name.
    public static func local(_ text: String, in foods: [Food]) -> [Food] {
        let byName = foods.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let query = terms(text)
        guard !query.isEmpty else { return text.trimmingCharacters(in: .whitespaces).isEmpty ? byName : [] }
        let whole = query.joined(separator: " ")
        func rank(_ f: Food) -> Int? {
            let words = terms(f.name), name = words.joined(separator: " ")
            if name == whole { return 0 }
            if name.hasPrefix(whole) { return 1 }
            if query.allSatisfy({ q in words.contains { $0.hasPrefix(q) } }) { return 2 }
            if name.contains(whole) { return 3 }
            // "two samosas and chai" still finds chai.
            return query.contains { q in q.count >= 3 && words.contains { $0 == q || q.count >= 4 && $0.hasPrefix(q) } } ? 4 : nil
        }
        return byName.compactMap { f in rank(f).map { ($0, f) } }.enumerated()
            .sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1)
    }

    /// Letters only, so "200g chicken" looks for chicken.
    private static func terms(_ text: String) -> [String] {
        let all = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let named = all.filter { $0.first?.isNumber != true }
        return named.isEmpty ? all : named
    }
}

/// DeepSeek's matches for exactly the text on screen. Answers to anything typed earlier are dropped.
public struct FoodSuggestions: Sendable, Equatable {
    public private(set) var text = ""
    public private(set) var foods: [Food] = []
    public init() {}

    public static let shortest = 3
    public static let pause = Duration.milliseconds(500)

    /// True when this text is worth asking about.
    @discardableResult
    public mutating func typed(_ new: String) -> Bool {
        let t = Self.clean(new)
        if t != text { (text, foods) = (t, []) }
        return t.count(where: \.isLetter) >= Self.shortest && foods.isEmpty
    }

    @discardableResult
    public mutating func accept(_ found: [Food], for asked: String) -> Bool {
        guard Self.clean(asked) == text else { return false }
        foods = found
        return true
    }

    private static func clean(_ t: String) -> String { String(t.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().prefix(100)) }
}
