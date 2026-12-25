import Foundation
import LilacCore
import UIKit

/// Tonal has no public API. This speaks the same calls as the Tonal phone app and
/// `src/tonal` in this repo, so any of them can stop working when Tonal changes something.
actor TonalService {
    static let shared = TonalService()

    private let base = URL(string: "https://api.tonal.com/v6")!
    private let auth = URL(string: "https://tonal.auth0.com/oauth/token")!
    private let clientID = "ERCyexW-xoVG_Yy3RDe-eV4xsOnRHP6L"

    private var idToken: String?
    private var expires = Date.distantPast
    private var refreshing: Task<String, Error>?
    private var userID: String?
    private var movementCache: [TonalMovement]?
    private var sessionCache: (read: Date, all: [RecordedWorkout])?
    private var workoutCache: [String: TonalWorkoutDetail] = [:]

    nonisolated var isConnected: Bool { Keychain.get(.tonalRefresh) != nil }

    /// The day Tonal ended the sign-in. Nil when connected or disconnected by hand.
    private(set) static var signedOutOn: DayKey? {
        get { UserDefaults.standard.string(forKey: "tonal.signedOutOn").flatMap { DayKey($0) } }
        set { UserDefaults.standard.set(newValue?.description, forKey: "tonal.signedOutOn") }
    }

    // MARK: Sign in

    /// The password is used for this one call and never stored.
    func connect(email: String, password: String) async throws {
        let (data, code) = try await token(["grant_type": "password", "username": email, "password": password, "scope": "offline_access"])
        guard code == 200 else {
            throw code >= 500 ? ServiceError.server("Tonal", code) : ServiceError.rejected("Tonal didn't accept that email and password.")
        }
        let t = try decode(Tokens.self, data)
        guard let refresh = t.refresh_token else { throw ServiceError.unreadable("Tonal") }
        guard Keychain.set(.tonalRefresh, refresh) else { throw ServiceError.rejected("Couldn't save the Tonal sign-in to this iPhone's keychain.") }
        accept(t)
        (userID, sessionCache, workoutCache) = (nil, nil, [:])
        Self.signedOutOn = nil
    }

    func disconnect() {
        Keychain.set(.tonalRefresh, nil)
        Self.signedOutOn = nil
        idToken = nil
        expires = .distantPast
        (userID, sessionCache, workoutCache) = (nil, nil, [:])
    }

    private struct Tokens: Decodable { var id_token: String; var refresh_token: String?; var expires_in: Double? }

    private func accept(_ t: Tokens) {
        idToken = t.id_token
        expires = Date.now.addingTimeInterval((t.expires_in ?? 3600) - 60)
    }

    private func token(_ fields: [String: String]) async throws -> (Data, Int) {
        var body = fields
        body["client_id"] = clientID
        return try await HTTP.send(HTTP.request("POST", auth, json: try JSONEncoder().encode(body)))
    }

    /// One refresh at a time: Auth0 may retire a refresh token the moment it is used.
    private func bearer(force: Bool = false) async throws -> String {
        if let refreshing { return try await refreshing.value }
        if !force, let idToken, expires > .now { return idToken }
        // iOS must not suspend Lilac between Auth0 retiring the old token and the new one being saved.
        let task = Task {
            let hold = await BackgroundHold.begin("Tonal sign-in")
            do {
                let token = try await self.refresh()
                await hold.end()
                return token
            } catch {
                await hold.end()
                throw error
            }
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func refresh() async throws -> String {
        guard let saved = Keychain.get(.tonalRefresh) else { throw ServiceError.signedOut("Tonal") }
        let (data, code) = try await token(["grant_type": "refresh_token", "refresh_token": saved])
        guard code == 200 else {
            struct Problem: Decodable { var error: String? }
            if (try? JSONDecoder().decode(Problem.self, from: data))?.error == "invalid_grant" {
                disconnect()
                Self.signedOutOn = DayKey(.now)
                throw ServiceError.signedOut("Tonal")
            }
            throw ServiceError.server("Tonal", code)
        }
        let t = try decode(Tokens.self, data)
        if let next = t.refresh_token { Keychain.set(.tonalRefresh, next) }
        accept(t)
        return t.id_token
    }

    // MARK: Calls

    private func call(_ method: String, _ path: String, headers: [String: String] = [:], json: Data? = nil) async throws -> Data {
        var token = try await bearer()
        for attempt in 0..<2 {
            var h = headers
            h["Authorization"] = "Bearer \(token)"
            h["Content-Type"] = "application/json"
            let (data, code) = try await HTTP.send(HTTP.request(method, URL(string: base.absoluteString + path)!, headers: h, json: json))
            if (200..<300).contains(code) { return data }
            if code == 401, attempt == 0 {
                token = try await bearer(force: true)
                continue
            }
            throw code == 401 ? ServiceError.signedOut("Tonal") : ServiceError.server("Tonal", code)
        }
        throw ServiceError.signedOut("Tonal")
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ServiceError.unreadable("Tonal") }
    }

    private func user() async throws -> String {
        if let userID { return userID }
        struct User: Decodable { var id: String }
        let id = try decode(User.self, try await call("GET", "/users/userinfo")).id
        userID = id
        return id
    }

    /// The movement library changes rarely, so it is kept for a week. After that an old copy still beats none,
    /// so a workout can be prepared offline or signed out.
    func movements() async throws -> [TonalMovement] {
        if let movementCache { return movementCache }
        let file = URL.cachesDirectory.appending(path: "tonal-movements.json")
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([TonalMovement].self, from: $0) } ?? []
        if let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           modified > Date.now.addingTimeInterval(-7 * 86_400), !saved.isEmpty {
            movementCache = saved
            return saved
        }
        let fresh: [TonalMovement]
        do {
            fresh = try decode([TonalMovement].self, try await call("GET", "/movements"))
            // Tonal sometimes answers with an empty list; never remember that.
            guard !fresh.isEmpty else { throw ServiceError.unreadable("Tonal") }
        } catch {
            if !saved.isEmpty { return saved }
            throw error
        }
        movementCache = fresh
        try? JSONEncoder().encode(fresh).write(to: file, options: .atomic)
        return fresh
    }

    func readiness() async throws -> [String: Int] {
        let id = try await user()
        struct Loose: Decodable {
            var values: [String: Int] = [:]
            struct Key: CodingKey { var stringValue: String; var intValue: Int? { nil }; init(stringValue: String) { self.stringValue = stringValue }; init?(intValue: Int) { nil } }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Key.self)
                for k in c.allKeys { if let v = try? c.decode(Double.self, forKey: k) { values[k.stringValue] = Int(v) } }
            }
        }
        return try decode(Loose.self, try await call("GET", "/users/\(id)/muscle-readiness/current")).values
    }

    /// Finished Tonal sessions, newest history included. External activities that Tonal copied from Apple Health are left out.
    func sessions() async throws -> [RecordedWorkout] {
        struct Summary: Decodable {
            var id: String
            var deletedAt: String?
            var UTCTimestamp: String?
            var timestamp: String?
            var duration: Double?
            var totalReps: Int?
            var timeUnderTension: Double?
        }
        let id = try await user()
        // One odd row must not hide the whole history.
        struct Row: Decodable { var summary: Summary?; init(from d: Decoder) throws { summary = try? Summary(from: d) } }
        let rows = try decode([Row].self, try await call("GET", "/users/\(id)/activity-summaries"))
        guard rows.isEmpty || rows.contains(where: { $0.summary != nil }) else { throw ServiceError.unreadable("Tonal") }
        let all = rows.compactMap(\.summary).compactMap { s -> RecordedWorkout? in
            guard s.deletedAt == nil, (s.totalReps ?? 0) > 0 || (s.timeUnderTension ?? 0) > 0,
                  let start = Self.date(s.UTCTimestamp) ?? Self.date(s.timestamp), let duration = s.duration, duration > 0 else { return nil }
            return RecordedWorkout(id: "tonal-\(s.id)", kind: .strength, start: start, end: start.addingTimeInterval(duration), fromTonal: true)
        }
        sessionCache = (.now, all)
        return all
    }

    /// Finished Tonal sessions from `first` through `last`, for putting back lengths that are never stored. Each `id` is what
    /// `Completion.externalID` holds, and `minutes` its length. Kept in memory for ten minutes. Without a connection it
    /// gives what was read before, or nothing.
    func recorded(from first: DayKey, through last: DayKey? = nil) async -> [RecordedWorkout] {
        guard isConnected else { return [] }
        if sessionCache.map({ Date.now.timeIntervalSince($0.read) > 600 }) ?? true { _ = try? await sessions() }
        return (sessionCache?.all ?? []).filter { let day = DayKey($0.start); return day >= first && last.map { day <= $0 } ?? true }
    }

    private static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        return (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(s, strategy: .iso8601))
    }

    func estimateMinutes(_ exercises: [ExercisePick]) async throws -> Int {
        struct Body: Encodable { var sets: [TonalSet] }
        struct Reply: Decodable { var duration: Double }
        let body = try JSONEncoder().encode(Body(sets: TonalWorkoutBuilder.sets(for: exercises)))
        return Int((try decode(Reply.self, try await call("POST", "/user-workouts/estimate", json: body)).duration / 60).rounded())
    }

    // MARK: Calendar, library and programs. Reading only: no call that joins a program is known, so none is made.

    /// Ids come from Tonal's answers and go into an address, so anything unusual is refused.
    private func path(_ start: String, _ id: String) throws -> String {
        guard !id.isEmpty, id.count <= 80, id.utf8.allSatisfy({ $0 == 45 || $0 == 95 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else {
            throw ServiceError.unreadable("Tonal")
        }
        return start + id
    }

    func calendar() async throws -> TonalCalendar {
        try decode(TonalCalendar.self, try await call("GET", "/users/\(try await user())/calendar/home"))
    }

    func shelves() async throws -> [TonalShelf] {
        let list = try decode(LooseList<TonalShelf>.self, try await call("GET", "/explore/workouts"))
        guard !list.isUnreadable else { throw ServiceError.unreadable("Tonal") }
        return list.rows
    }

    /// Kept in memory, because a list asks for the same workout every time it scrolls by.
    func workout(_ id: String) async throws -> TonalWorkoutDetail {
        if let known = workoutCache[id] { return known }
        let detail = try decode(TonalWorkoutDetail.self, try await call("GET", try path("/workouts/", id)))
        workoutCache[id] = detail
        return detail
    }

    func program(_ id: String) async throws -> TonalProgram {
        try decode(TonalProgram.self, try await call("GET", try path("/programs/", id)))
    }

    /// The program the person's Tonal calendar points at, if any. Only a few workouts are looked up.
    func calendarProgram(_ calendar: TonalCalendar, today: DayKey) async throws -> (id: String, workoutID: String, day: DayKey)? {
        var seen = Set<String>()
        for (day, tile) in calendar.programTiles(today: today).filter({ seen.insert($0.tile.workoutID).inserted }).prefix(6) {
            do { if let id = try await workout(tile.workoutID).programID { return (id, tile.workoutID, day) } } catch let e as ServiceError {
                // One missing workout says nothing about the next. A lost connection does.
                if e == .offline || e == .signedOut("Tonal") { throw e }
            }
        }
        return nil
    }

    private struct Listed: Decodable { var id: String; var title: String? }

    private func recentWorkouts() async throws -> [Listed] {
        try decode([Listed].self, try await call("GET", "/user-workouts", headers: ["x-paginate-offset": "0", "x-paginate-limit": "50"]))
    }

    /// Titles already on Tonal. A new workout needs its own, because an unclear send is settled by looking for its title.
    func recentTitles() async throws -> Set<String> { Set(try await recentWorkouts().compactMap(\.title)) }

    /// Creates the workout once. When an earlier attempt ended unclearly, looks for it on Tonal by its
    /// dated title first, so a dropped connection never leaves two copies.
    func create(title: String, exercises: [ExercisePick], checkFirst: Bool) async throws -> String {
        if checkFirst {
            if let existing = try await recentWorkouts().first(where: { $0.title == title }) { return existing.id }
        }
        struct Body: Encodable { var title: String; var sets: [TonalSet]; var createdSource = "WorkoutBuilder"; var shortDescription = "Made with Lilac"; var description = "" }
        let body = try JSONEncoder().encode(Body(title: title, sets: TonalWorkoutBuilder.sets(for: exercises)))
        return try decode(Listed.self, try await call("POST", "/user-workouts", json: body)).id
    }
}

/// Asks iOS for a little more time when the app leaves the screen.
@MainActor
final class BackgroundHold {
    private var id = UIBackgroundTaskIdentifier.invalid
    static func begin(_ name: String) -> BackgroundHold {
        let hold = BackgroundHold()
        hold.id = UIApplication.shared.beginBackgroundTask(withName: name) { hold.end() }
        return hold
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
