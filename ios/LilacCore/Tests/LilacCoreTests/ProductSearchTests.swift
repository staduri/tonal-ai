import Foundation
import Testing
@testable import LilacCore

@Suite struct ProductSearchTests {
    @Test func aReadablePackGivesWordsToSearchFor() throws {
        let r = try AI.parseProduct(#"{"kind":"package","brand":"Acme","name":"Greek  Yogurt","variant":"Vanilla","size":"500 g","nutrition_label":false,"unclear":[],"photo_needed":""}"#)
        guard case .package(let g) = r else { Issue.record("\(r)"); return }
        #expect(g.searchText == "Acme Greek Yogurt Vanilla" && g.foodName == "Greek Yogurt Vanilla (Acme)" && g.size == "500 g")
    }

    @Test func repeatedWordsAreSaidOnce() {
        let g = ProductGuess(brand: "Acme", name: "Acme Oats", variant: "Oats")
        #expect(g.searchText == "Acme Oats" && g.foodName == "Acme Oats")
        #expect(ProductGuess(brand: "Acme").foodName == "Acme")
    }

    @Test func numbersFromTheModelAreIgnored() throws {
        let r = try AI.parseProduct(#"{"kind":"package","brand":"Acme","name":"Oats","kcal":370,"protein":13}"#)
        #expect(r == .package(ProductGuess(brand: "Acme", name: "Oats")))
    }

    @Test func anUnreadablePackAsksForThePartThatIsUnclear() throws {
        #expect(try AI.parseProduct(#"{"kind":"package","brand":"Acme","name":"Oa","unclear":["name"],"photo_needed":"Move closer to the name."}"#)
            == .unclear(ProductGuess(brand: "Acme"), ask: "Couldn't read the product name. Move closer to the name."))
        #expect(try AI.parseProduct(#"{"kind":"package","brand":null,"name":null}"#)
            == .unclear(ProductGuess(), ask: "Couldn't read the brand or product name. Take a closer photo of the front of the pack."))
        // A pack with no brand, or an unreadable size, is still worth searching for.
        #expect(try AI.parseProduct(#"{"kind":"package","brand":"null","name":"Oats","size":"5","unclear":["size"]}"#) == .package(ProductGuess(name: "Oats")))
    }

    @Test func labelsLooseFoodAndNonsense() throws {
        #expect(try AI.parseProduct(#"{"kind":"none","nutrition_label":true}"#) == .label(ProductGuess()))
        #expect(try AI.parseProduct(#"{"kind":"loose","name":"banana"}"#) == .loose("banana"))
        guard case .unclear = try AI.parseProduct(#"{"kind":"none"}"#) else { Issue.record("no food"); return }
        #expect(throws: AI.Failure.unusable) { try AI.parseProduct(#"{"kind":"weapon"}"#) }
        #expect(throws: AI.Failure.unusable) { try AI.parseProduct("   ") }
    }

    @Test func searchWordsCannotBreakTheQuery() throws {
        #expect(OpenFoodFacts.searchTerms("Kellogg’s: Corn (Flakes) \"500 AND corn 2%") == ["kellogg's", "corn", "flakes", "500", "and", "2%"])
        #expect(OpenFoodFacts.searchBody(" -:\"' ") == nil)
        let body = try #require(try JSONSerialization.jsonObject(with: OpenFoodFacts.searchBody("Acme Oats")!) as? [String: Any])
        #expect(body["q"] as? String == "acme OR oats")
    }

    @Test func matchesAreTrimmedToOnesWorthShowing() throws {
        let json = #"""
        {"hits":[
        {"code":"0016000123151","product_name":"Kellogg’s Corn Flakes","brands":["xx:kellogg-s"],"quantity":"500 g","image_front_small_url":"https://images.openfoodfacts.org/a.jpg","nutriments":{"energy-kcal_100g":378}},
        {"code":"0016000123152","product_name":"Kellogg’s Corn Flakes","brands":["xx:kellogg-s"],"quantity":"500 g"},
        {"code":"0016000123153","product_name":"Corn Flakes","brands":["xx:kellogg-s"],"image_front_small_url":"https://example.com/a.jpg"},
        {"code":"0016000123154","product_name":"Corn tortillas","brands":"Acme"},
        {"code":"../../x","product_name":"Kellogg's corn flakes"},
        {"code":"0016000123155","brands":["xx:kellogg-s"]}
        ],"count":6}
        """#
        let m = try #require(OpenFoodFacts.parseMatches(Data(json.utf8), for: "Kelloggs corn flakes"))
        #expect(m.map(\.code) == ["0016000123151", "0016000123153"])
        #expect(m[0].brand == "" && m[0].size == "500 g" && m[0].picture != nil && m[0].hasCalories)
        #expect(m[1].brand == "Kellogg's" && m[1].picture == nil && !m[1].hasCalories)
    }

    @Test func ofTwoIdenticalEntriesTheOneWithCaloriesIsShown() {
        let json = #"{"hits":[{"code":"11111111","product_name":"Acme Oats"},{"code":"22222222","product_name":"Acme oats","nutriments":{"energy_100g":1550}}]}"#
        #expect(OpenFoodFacts.parseMatches(Data(json.utf8), for: "acme oats")?.map(\.code) == ["22222222"])
    }

    @Test func noMatchesIsNotTheSameAsABrokenReply() {
        #expect(OpenFoodFacts.parseMatches(Data(#"{"hits":[],"count":0}"#.utf8), for: "oats") == [])
        #expect(OpenFoodFacts.parseMatches(Data("<html>".utf8), for: "oats") == nil)
        #expect(OpenFoodFacts.parseMatches(Data(#"{"errors":[]}"#.utf8), for: "oats") == nil)
    }

    @Test func accentsDoNotHideAMatch() {
        let json = #"{"hits":[{"code":"8000300331158","product_name":"NESTLE Crunch"}]}"#
        #expect(OpenFoodFacts.parseMatches(Data(json.utf8), for: "Nestlé crunch")?.count == 1)
    }

    @Test func searchesStayUnderTheLimit() {
        var pace = RequestPace(limit: 2, window: 60)
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect([0, 1, 2, 60].map { pace.take(at: t + $0) } == [true, true, false, true])
        pace.hold(at: t + 200)
        #expect([230, 260].map { pace.take(at: t + $0) } == [false, true])
        // The clock going back must not lock searching.
        pace.hold(at: t + 300)
        let earlier = pace.take(at: t - 10_000)
        #expect(earlier)
    }

    @Test func anEstimateStaysMarkedInMeals() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"Egg","quantity":1,"unit":"pc","macros":{"kcal":78,"protein":6,"carbs":1,"fat":5}}"#
        #expect(try JSONDecoder().decode(MealItem.self, from: Data(old.utf8)).estimated == nil)

        var item = MealItem(name: "Banana", quantity: 100, macros: Macros(kcal: 89), estimated: true)
        let meal = Meal(slot: .snack, items: [item])
        let saved = try JSONDecoder().decode(Meal.self, from: JSONEncoder().encode(meal))
        #expect(saved.items[0].estimated == true && saved.freshCopy().items[0].estimated == true)
        // The usual week is how a meal reaches every later day.
        let monday = DayKey("2026-01-05")!
        let week = UsualWeek(meals: [meal], days: [])
        #expect(week.makeDay(monday).meal(.snack)?.items.first?.estimated == true)

        item.setQuantity(150)
        #expect(item.estimated == true)
        item.setQuantity(100)
        item.estimated = nil
        #expect(meal.samePlan(as: Meal(slot: .snack, items: [item])))
    }

    @Test func recipeEstimatesAreMarkedAndUnknownOnesAreNot() throws {
        let rows = [MealItem(name: "Rice", quantity: 100, macros: .zero, macrosUnknown: true), MealItem(name: "Spice", quantity: 1, macros: .zero, macrosUnknown: true)]
        let out = try AI.applyIngredients(#"{"items":[{"n":0,"kcal":130}]}"#, to: rows, total: nil)
        #expect(out.map(\.estimated) == [true, nil])
    }

    @Test func anEstimateStaysMarkedAndOldFoodsStillOpen() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"Egg","quantity":1,"unit":"pc","macros":{"kcal":78,"protein":6,"carbs":1,"fat":5}}"#
        let egg = try JSONDecoder().decode(Food.self, from: Data(old.utf8))
        #expect(egg.estimated == nil && !FoodDraft(egg).estimated)
        let guess = Food(name: "Banana", quantity: 100, unit: "g", macros: Macros(kcal: 89), estimated: true)
        #expect(FoodDraft(try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(guess))).estimated)
    }
}
