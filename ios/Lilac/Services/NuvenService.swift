import Foundation
import LilacCore

/// Reads planned meals from Nuven. Only called when the user asks: these reads touch the
/// Nuven account (they save the timezone and count a recipe as viewed), so nothing polls.
struct NuvenService: Sendable {
    static let shared = NuvenService()
    private let base = "https://api.nuvenapp.com"

    struct PlannedMeal: Identifiable, Hashable, Sendable {
        var id: String
        var recipeID: String
        var name: String
        var day: DayKey?
        var slot: MealSlot?
    }

    var isConnected: Bool { Keychain.get(.nuvenToken) != nil }

    /// The sign-in lasts 30 days and cannot be renewed, so warn a few days ahead.
    var expires: Date? {
        guard let parts = Keychain.get(.nuvenToken)?.split(separator: "."), parts.count == 3 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        struct Claims: Decodable { var exp: Double? }
        guard let data = Data(base64Encoded: b64), let exp = (try? JSONDecoder().decode(Claims.self, from: data))?.exp else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    func connect(email: String, password: String) async throws {
        let body = try JSONEncoder().encode(["username": email, "password": password])
        let (data, code) = try await HTTP.send(HTTP.request("POST", URL(string: base + "/api/auth/login")!, json: body))
        struct Reply: Decodable { var token: String?; var message: String? }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        switch code {
        case 200:
            guard let token = reply?.token else { throw ServiceError.unreadable("Nuven") }
            guard Keychain.set(.nuvenToken, token) else { throw ServiceError.rejected("Couldn't save the Nuven sign-in to this iPhone's keychain.") }
        case 401: throw ServiceError.rejected("Nuven didn't accept that email and password. \(GoogleSignIn.isAvailable ? "If you use Google with Nuven, use the Google button. Accounts made with Apple" : "Accounts made with Apple or Google") can't connect yet.")
        case 403: throw ServiceError.rejected(reply?.message ?? "Nuven needs you to finish setting up this account in its own app.")
        case 429: throw ServiceError.rejected("Too many tries. Wait 15 minutes, then try again.")
        default: throw ServiceError.server("Nuven", code)
        }
    }

    /// False when Nuven didn't know the address and made a new, empty account. That one isn't kept.
    func connect(google account: GoogleOAuth.Account) async throws -> Bool {
        let body = try JSONEncoder().encode(["provider": "google", "token": account.idToken])
        let (data, code) = try await HTTP.send(HTTP.request("POST", URL(string: base + "/api/auth/social-login")!, json: body))
        try Task.checkCancellation()
        switch NuvenGoogleReply(data, code: code) {
        case .newAccount: return false
        case .connected(let token):
            guard Keychain.set(.nuvenToken, token) else { throw ServiceError.rejected("Couldn't save the Nuven sign-in to this iPhone's keychain.") }
            return true
        case .unreadable: throw ServiceError.unreadable("Nuven")
        case .refused(let message):
            switch code {
            case 401: throw ServiceError.rejected("Nuven didn't accept that Google sign-in. It may have waited too long. Try again.")
            case 403: throw ServiceError.rejected(message ?? "Nuven needs you to finish setting up this account in its own app.")
            case 429: throw ServiceError.rejected("Too many tries. Wait 15 minutes, then try again.")
            default: throw ServiceError.server("Nuven", code)
            }
        }
    }

    func disconnect() { Keychain.set(.nuvenToken, nil) }

    private func get(_ path: String, _ headers: [String: String]) async throws -> Data {
        guard let token = Keychain.get(.nuvenToken) else { throw ServiceError.signedOut("Nuven") }
        var h = headers
        h["Authorization"] = "Bearer \(token)"
        let (data, code) = try await HTTP.send(HTTP.request("GET", URL(string: base + path)!, headers: h))
        if code == 401 {
            disconnect()
            throw ServiceError.signedOut("Nuven")
        }
        guard code == 200 else { throw code == 404 ? ServiceError.rejected("Nuven couldn't find that.") : ServiceError.server("Nuven", code) }
        return data
    }

    func plannedMeals() async throws -> [PlannedMeal] {
        struct Row: Decodable { var meal_id: String; var recipe_id: String?; var name: String?; var display_name: String?; var slot: String?; var day: String? }
        struct Section: Decodable { var rows: [Row]? }
        struct Page: Decodable { var today: Section?; var coming_up: [Section]? }
        let zone = TimeZone.current.identifier.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "UTC"
        let data = try await get("/api/v2/meal-plan/page?tz=\(zone)", ["X-Nuven-Caps": "chat_overhaul"])
        guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw ServiceError.unreadable("Nuven") }
        let rows = (page.today?.rows ?? []) + (page.coming_up ?? []).flatMap { $0.rows ?? [] }
        return rows.compactMap { r in
            guard let recipe = r.recipe_id, let name = r.display_name ?? r.name else { return nil }
            return PlannedMeal(id: r.meal_id, recipeID: recipe, name: name, day: r.day.flatMap { DayKey($0) }, slot: r.slot.flatMap { MealSlot(rawValue: $0) })
        }
    }

    func recipe(_ id: String) async throws -> ImportedRecipe {
        let safe = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_"))) ?? id
        let data = try await get("/api/recipes/\(safe)", ["x-plateful-supports-null-macros": "true"])
        struct Wrapped: Decodable { var recipe: ImportedRecipe }
        if let wrapped = try? JSONDecoder().decode(Wrapped.self, from: data) { return wrapped.recipe }
        guard let recipe = try? JSONDecoder().decode(ImportedRecipe.self, from: data) else { throw ServiceError.unreadable("Nuven") }
        return recipe
    }
}
