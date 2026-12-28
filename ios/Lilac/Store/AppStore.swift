import Foundation
import LilacCore
import Observation
import WidgetKit

/// Everything on screen reads from here, and every change goes through here to the database.
@MainActor @Observable
final class AppStore {
    static let shared = AppStore()

    private(set) var profile = Profile()
    private(set) var schedule = Schedule()
    private(set) var usualWeek = UsualWeek(meals: MealSlot.allCases.map { Meal(slot: $0, items: []) }, days: [])
    private(set) var foods: [Food] = []
    private(set) var days: [DayKey: DayRecord] = [:]
    private(set) var measurements: [BodyMeasurement] = []
    private(set) var plannedWeeks: Set<DayKey> = []
    private(set) var recentExtras: [ExtraFood] = []
    private(set) var savedWorkouts: [SavedWorkout] = []
    private(set) var followedProgram: FollowedProgram?
    /// Names of built-in home foods the person deleted, so they don't come back.
    private(set) var hiddenHomeFoods: [String] = []
    private(set) var onboarded = false
    private(set) var health = HealthService.Snapshot()
    private var healthLoaded = false
    private(set) var readiness: [String: Int] = [:]
    var sources = SourceStatus()
    @ObservationIgnored var sourceCheck = 0
    private(set) var now = AppStore.clock
    private var later: [String: Set<String>] = [:]

    /// Shown once in an alert: a save that failed must never pass silently.
    var problem: String?
    /// Bumped when a connection changes so screens re-read the keychain.
    private(set) var connectionsVersion = 0

    private var db: Database?
    private var followUp: Task<Void, Never>?

    var today: DayKey { DayKey(now) }
    var minute: Int { now.minuteOfDay() }

    private static var clock: Date {
        #if DEBUG
        Demo.now
        #else
        .now
        #endif
    }

    private init() {
        open()
        #if DEBUG
        if Demo.isOn { try? restore(Demo.archive) }
        #endif
    }

    /// False while the saved data can't be read. Nothing is written and nothing is backed up until it can.
    private(set) var isOpen = false
    private(set) var openProblem: String?
    /// Good news shown once, such as a finished restore.
    var notice: String?

    /// Also runs when the app comes forward: right after a restart the file is locked until the first unlock.
    func open() {
        guard !isOpen else { return }
        do {
            db = try Database(url: Database.defaultURL)
            try load()
            (isOpen, openProblem) = (true, nil)
            PhotoStore.shared.settle(known: measurements)
        } catch {
            db = nil
            openProblem = error.localizedDescription
        }
    }

    private func load() throws {
        guard let db else { return }
        profile = try db.get(.setting, "profile", as: Profile.self) ?? profile
        schedule = try db.get(.setting, "schedule", as: Schedule.self) ?? schedule
        usualWeek = try db.get(.setting, "usualWeek", as: UsualWeek.self) ?? usualWeek
        foods = try db.get(.setting, "foods", as: [Food].self) ?? foods
        plannedWeeks = try db.get(.setting, "plannedWeeks", as: Set<DayKey>.self) ?? []
        recentExtras = try db.get(.setting, "recentExtras", as: [ExtraFood].self) ?? []
        savedWorkouts = try db.get(.setting, "savedWorkouts", as: [SavedWorkout].self) ?? []
        followedProgram = try db.get(.setting, "followedProgram", as: FollowedProgram?.self) ?? nil
        hiddenHomeFoods = try db.get(.setting, "hiddenHomeFoods", as: [String].self) ?? []
        onboarded = try db.get(.setting, "onboarded", as: Bool.self) ?? false
        measurements = try db.all(.measurement, as: BodyMeasurement.self).sorted { $0.day > $1.day }
        days = Dictionary(try db.all(.day, as: DayRecord.self).map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Saving

    /// Writes first and updates the screen only when that worked.
    private func save(_ work: (Database) throws -> Void, then apply: () -> Void) {
        guard let db else {
            problem = "Lilac couldn't open its data, so this change wasn't saved."
            return
        }
        do {
            try db.transaction { try work(db) }
            apply()
            scheduleFollowUp()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func setting<T: Encodable>(_ key: String, _ value: T, then apply: () -> Void) {
        save({ try $0.put(.setting, key, value) }, then: apply)
    }

    /// Reminders and the widget follow the data, once per burst of changes.
    private func scheduleFollowUp() {
        followUp?.cancel()
        followUp = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self.publish()
        }
    }

    func publish() async {
        guard isOpen, onboarded else { return }
        var contexts = (0..<3).map { context(for: today.adding($0)) }
        if !healthLoaded, let old = WidgetSnapshot.load() {
            // Started in the background before Apple Health answered: keep what the widget knew about weigh-ins.
            for i in contexts.indices where contexts[i].lastWeighIn == nil {
                contexts[i].lastWeighIn = old.days.first { $0.today.day == contexts[i].today.day }?.lastWeighIn
            }
        }
        WidgetSnapshot(days: contexts).save()
        WidgetCenter.shared.reloadAllTimelines()
        await rebuildReminders()
    }

    // MARK: Days

    func day(_ key: DayKey) -> DayRecord { days[key] ?? usualWeek.makeDay(key) }

    /// Gives every day its own copy: from the last recorded day up to the end of next week.
    func fillDays() {
        guard isOpen, onboarded else { return }
        let end = today.weekStart.adding(13)
        var key = min(days.keys.max().map { $0.adding(1) } ?? today, today)
        var fresh: [DayRecord] = []
        while key <= end {
            if days[key] == nil { fresh.append(usualWeek.makeDay(key)) }
            key = key.adding(1)
        }
        guard !fresh.isEmpty else { return }
        write(fresh)
    }

    private func write(_ records: [DayRecord]) {
        save({ db in for r in records { try db.put(.day, r.id, r.withoutHealthData()) } }, then: {
            for r in records { days[r.day] = r }
        })
    }

    func edit(_ key: DayKey, _ change: (inout DayRecord) -> Void) {
        var record = day(key)
        change(&record)
        guard record != days[key] else { return }
        if record.handLog != day(key).handLog { Self.lastHandLog = DayKey(.now) }
        write([record])
    }

    /// Saves an accepted plan in one go. A day that changed since the draft was made, or has passed, is left alone and returned.
    /// `week` is marked as planned; nil for a plan of one day's meals.
    @discardableResult
    func applyPlan(_ changes: [(was: DayRecord, now: DayRecord)], together: [Set<DayKey>] = [], week: DayKey?) -> Set<DayKey> {
        let stale = WeekDraft.stale(changes, today: today, current: day)
        // Half a trade would lose one session and keep the other twice.
        let held = together.filter { !$0.isDisjoint(with: stale) }.reduce(stale) { $0.union($1) }
        let good = changes.map(\.now).filter { !held.contains($0.day) }
        let weeks = plannedWeeks.union(week.map { [$0] } ?? [])
        var saved = false
        save({ db in
            for r in good { try db.put(.day, r.id, r.withoutHealthData()) }
            try db.put(.setting, "plannedWeeks", weeks)
        }, then: {
            for r in good { days[r.day] = r }
            plannedWeeks = weeks
            saved = true
        })
        return Set(changes.map(\.now.day)).subtracting(saved ? good.map(\.day) : [])
    }

    /// Adds an activity to a day. False when it wasn't saved.
    @discardableResult
    func place(_ a: PlannedActivity, on key: DayKey) -> Bool {
        edit(key) { $0.activities.append(a) }
        return days[key]?.activities.contains { $0.id == a.id } == true
    }

    // MARK: Next up

    func context(for key: DayKey) -> NextUpContext {
        let lastWeight = [health.weight.last?.day, measurements.first { $0.weightKg != nil }?.day].compactMap { $0 }.max()
        // The widget keeps this on disk, so it gets no Health numbers, only whether a weigh-in is recent.
        let recent = lastWeight.map { $0.days(until: key) < 7 } ?? false
        return NextUpContext(today: day(key).withoutHealthData(), schedule: schedule, lastWeighIn: recent ? key : nil, lastMeasured: lastTape,
                             nextWeekPlanned: plannedWeeks.contains(key.weekStart.adding(7)), later: later[key.description] ?? [],
                             hasUsual: usualWeek.days.contains { !$0.activities.isEmpty } || usualWeek.meals.contains { !$0.items.isEmpty }
                                 // A plan that starts tomorrow isn't an empty app.
                                 || (1...7).contains { !NextUpEngine.isEmpty(day(key.adding($0))) })
    }

    var nextUp: NextUp { NextUpEngine.next(context(for: today), minute: minute) }

    func pushBack(_ next: NextUp) {
        later[today.description, default: []].insert(next.key)
        scheduleFollowUp()
    }

    var shortSleep: Bool { (health.sleepHours ?? 8) < 6 }

    // MARK: Food

    func addExtras(_ items: [ExtraFood], on key: DayKey) {
        guard !items.isEmpty else { return }
        edit(key) { $0.extras += items }
        let recent = (items + recentExtras).reduce(into: [ExtraFood]()) { out, e in
            if !out.contains(where: { $0.name.lowercased() == e.name.lowercased() && $0.amount == e.amount }) { out.append(e) }
        }
        let kept = Array(recent.prefix(8))
        setting("recentExtras", kept) { recentExtras = kept }
    }

    func addFood(_ food: Food) {
        // Scanning or editing the same food again replaces it.
        let all = foods.filter { $0.id != food.id && (food.barcode == nil || $0.barcode != food.barcode) } + [food]
        setting("foods", all) { foods = all }
    }

    func food(barcode: String) -> Food? { foods.first { $0.barcode == barcode } }

    func deleteFood(_ food: Food) {
        let all = foods.filter { $0.id != food.id }
        setting("foods", all) { foods = all }
    }

    // MARK: Plan

    /// Changes the usual week and carries it into the days ahead. The past keeps its copy.
    func setUsualWeek(_ week: UsualWeek) {
        let affected = days.values.filter { $0.day >= today }.compactMap { d in
            let new = d.following(week, insteadOf: usualWeek)
            return new == d ? nil : new.withoutHealthData()
        }
        save({ db in
            try db.put(.setting, "usualWeek", week)
            for r in affected { try db.put(.day, r.id, r) }
        }, then: {
            usualWeek = week
            for r in affected { days[r.day] = r }
        })
    }

    func confirmWeek(_ start: DayKey) {
        let weeks = plannedWeeks.union([start])
        setting("plannedWeeks", weeks) { plannedWeeks = weeks }
    }

    /// Adds a saved workout, or replaces the one with the same id.
    func saveWorkout(_ w: SavedWorkout) {
        let all = savedWorkouts.contains { $0.id == w.id } ? savedWorkouts.map { $0.id == w.id ? w : $0 } : savedWorkouts + [w]
        setting("savedWorkouts", all) { savedWorkouts = all }
    }

    func deleteWorkout(_ id: UUID) {
        let all = savedWorkouts.filter { $0.id != id }
        setting("savedWorkouts", all) { savedWorkouts = all }
    }

    func setProgram(_ p: FollowedProgram?) { setting("followedProgram", p) { followedProgram = p } }
    func setHiddenHomeFoods(_ names: [String]) { setting("hiddenHomeFoods", names) { hiddenHomeFoods = names } }

    // MARK: Profile

    func setProfile(_ p: Profile) { setting("profile", p) { profile = p } }
    func setSchedule(_ s: Schedule) { setting("schedule", s) { schedule = s } }
    func setMeasurement(_ m: BodyMeasurement) {
        save({ try $0.put(.measurement, m.id.uuidString, m) }, then: {
            measurements = (measurements.filter { $0.id != m.id } + [m]).sorted { $0.day > $1.day }
        })
    }
    func deleteMeasurement(_ m: BodyMeasurement) {
        // Its photos go only if the measurement really does.
        PhotoStore.shared.hold(m.id)
        defer { PhotoStore.shared.settle(known: measurements) }
        save({ try $0.delete(.measurement, m.id.uuidString) }, then: { measurements.removeAll { $0.id == m.id } })
    }

    func finishOnboarding() {
        setting("onboarded", true) { onboarded = true }
        fillDays()
        BackupService.shared.run()
        Task { await refresh() }
    }

    func connectionsChanged() {
        sources.tonalConnection(TonalService.shared.isConnected)
        connectionsVersion += 1
    }

    // MARK: Refresh

    /// Moves the clock and starts the new day when midnight has passed.
    func tick() {
        now = Self.clock
        fillDays()
    }

    /// Runs on every open and when Apple Health wakes the app.
    func refresh() async {
        tick()
        guard isOpen, onboarded else { return }
        let from = today.weekStart.adding(-7)
        health = await HealthService.shared.snapshot(from: from, today: today, keeping: health)
        healthLoaded = health.answered
        await readSources()
        var recorded = health.workouts
        if TonalService.shared.isConnected {
            do {
                let sessions = try await TonalService.shared.sessions()
                recorded += sessions.filter { DayKey($0.start) >= from }
                sources.tonalAnswered(sessions)
            } catch { sources.tonalFailed(error) }
            if let r = try? await TonalService.shared.readiness() { readiness = r }
            if !TonalService.shared.isConnected { connectionsChanged() }
        }
        let byDay = Dictionary(grouping: recorded) { DayKey($0.start) }
        let changed = byDay.compactMap { key, workouts -> DayRecord? in
            // Only days Lilac was already in use for: history from before is not a plan that was followed.
            guard let old = days[key] else { return nil }
            let new = WorkoutMatcher.apply(workouts, to: old)
            return new == old ? nil : new
        }
        if !changed.isEmpty { write(changed) }
        await publish()
    }

    /// Only Apple Health, so a weigh-in shows up without waiting for Tonal.
    func readHealth() async {
        health = await HealthService.shared.snapshot(from: today.weekStart.adding(-7), today: today, keeping: health)
        healthLoaded = health.answered
        scheduleFollowUp()
    }

    // MARK: Files

    func archive() -> Archive {
        Archive(createdAt: .now, profile: profile, schedule: schedule, usualWeek: usualWeek, foods: foods,
                days: days.values.sorted { $0.day < $1.day }, measurements: measurements, plannedWeeks: plannedWeeks.sorted(), savedWorkouts: savedWorkouts,
                followedProgram: followedProgram, hiddenHomeFoods: hiddenHomeFoods)
    }

    /// Replaces everything in one transaction. On failure the current data stays.
    func restore(_ a: Archive) throws {
        // Finish any interrupted photo save against the old measurements. A restore itself never removes a photo.
        PhotoStore.shared.settle(known: isOpen ? measurements : nil)
        if db == nil {
            try Database.setAside()
            db = try Database(url: Database.defaultURL)
        }
        guard let db else { return }
        try db.transaction {
            try db.removeEverything()
            try db.put(.setting, "profile", a.profile)
            try db.put(.setting, "schedule", a.schedule)
            try db.put(.setting, "usualWeek", a.usualWeek)
            try db.put(.setting, "foods", a.foods)
            try db.put(.setting, "plannedWeeks", Set(a.plannedWeeks))
            try db.put(.setting, "savedWorkouts", a.savedWorkouts ?? [])
            try db.put(.setting, "followedProgram", a.followedProgram)
            try db.put(.setting, "hiddenHomeFoods", a.hiddenHomeFoods ?? [])
            try db.put(.setting, "onboarded", true)
            for d in a.days { try db.put(.day, d.id, d) }
            for m in a.measurements { try db.put(.measurement, m.id.uuidString, m) }
        }
        try load()
        (isOpen, openProblem) = (true, nil)
        Task { await refresh() }
    }

    /// Adds measurements by date and replaces the usual week. Never adds a second entry for a day.
    func importPlan(_ file: PlanFile) -> String {
        var parts: [String] = []
        if let new = file.measurements {
            let known = Set(measurements.map(\.day))
            let fresh = new.filter { !known.contains($0.day) }
            save({ db in for m in fresh { try db.put(.measurement, m.id.uuidString, m) } }, then: {
                measurements = (measurements + fresh).sorted { $0.day > $1.day }
                parts.append(fresh.isEmpty ? "Those measurements were already here." : "Added \(fresh.count) measurements.")
            })
        }
        if let f = file.foods {
            let names = Set(foods.map { $0.name.lowercased() })
            let all = foods + f.filter { !names.contains($0.name.lowercased()) }
            setting("foods", all) { foods = all }
        }
        if let week = file.usualWeek {
            setUsualWeek(week)
            parts.append("Updated your usual week.")
        }
        return parts.isEmpty ? "There was nothing to import in that file." : parts.joined(separator: " ")
    }
}
