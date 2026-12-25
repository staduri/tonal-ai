import Foundation
import LilacCore
import UIKit

/// What each source last sent, for reminders and Settings. The dates are in memory only.
struct SourceStatus {
    var last: [DataSource: LastReceived] = [:]
    var fromHume = false
    /// The day Apple Health woke Lilac on a locked phone, almost always for Watch data it couldn't read yet.
    /// Only delays the reminder; Settings shows real dates.
    var watchWokeLocked: DayKey?
    /// Why the latest Tonal sync failed. Nil after one that worked.
    private(set) var tonalProblem: String?
    private var tonalSignedOut = false
    /// Set while Tonal has ended the sign-in by itself, also after a restart.
    var tonalSignedOutOn = TonalService.signedOutOn
    /// What iOS says about notifications. Nil until asked.
    var notifications: Notifier.Permission?
    /// Which kinds of data the current burst of wake-ups was for.
    var wokeForWatch = false, wokeForBody = false

    mutating func tonalAnswered(_ sessions: [RecordedWorkout]) {
        last[.tonal] = sessions.map(\.start).max().map { .on(DayKey($0)) } ?? .never
        (tonalProblem, tonalSignedOut) = (nil, false)
    }

    mutating func tonalFailed(_ error: Error) {
        guard !(error is CancellationError) else { return }
        tonalProblem = error.localizedDescription
        tonalSignedOut = error as? ServiceError == .signedOut("Tonal")
    }

    /// An expired sign-in keeps its message until Tonal is connected again. Disconnecting by hand clears everything.
    mutating func tonalConnection(_ connected: Bool) {
        if !connected { last[.tonal] = nil }
        if connected == tonalSignedOut { (tonalProblem, tonalSignedOut) = (nil, false) }
        tonalSignedOutOn = TonalService.signedOutOn
    }
}

extension AppStore {
    /// The last day with any tape measurement. A typed weight alone doesn't count.
    var lastTape: DayKey? { measurements.first { m in BodyMeasurement.fields.contains { m[keyPath: $0.path] != nil } }?.day }

    var reminderFacts: ReminderFacts {
        var facts = ReminderFacts(lastMeasured: lastTape, received: sources.last, fromHume: sources.fromHume)
        // A weight typed in Lilac is a weigh-in too, but it doesn't make Apple Health a source.
        if case .on(let day) = facts.received[.weighIn], let typed = measurements.first(where: { $0.weightKg != nil })?.day, typed > day {
            facts.received[.weighIn] = .on(typed)
            facts.fromHume = false
        }
        if let woke = sources.watchWokeLocked {
            if facts.received[.watch] != .never { facts.received[.watch] = .on(woke) }
        }
        if Keychain.isMissing(.tonalRefresh) { facts.received[.tonal] = .never }
        facts.tonalSignedOut = sources.tonalSignedOutOn
        facts.summary = summaryNote
        let used = days.values.filter { $0.day <= today }
        facts.lastFood = used.filter(\.hasFoodLog).map(\.day).max()
        // Someone who hasn't logged anything yet gets the same few days, counted from the first one.
        facts.lastLogged = [used.filter { !$0.handLog.isEmpty }.map(\.day).max(), used.map(\.day).min(), Self.lastHandLog,
                            measurements.map(\.day).filter { $0 <= today }.max()].compactMap { $0 }.max().map { min($0, today) }
        facts.past = used.filter { $0.day < today }
        return facts
    }

    /// The day something was last logged by hand, which can be later than the day it was logged for.
    static var lastHandLog: DayKey? {
        get { UserDefaults.standard.string(forKey: "log.byHand").flatMap { DayKey($0) } }
        set { UserDefaults.standard.set(newValue?.description, forKey: "log.byHand") }
    }

    func checkNotifications() async {
        let now = await Notifier.shared.permission()
        if now != sources.notifications { sources.notifications = now }
    }

    func rebuildReminders() async {
        guard isOpen, onboarded else { return }
        await checkNotifications()
        // Any call to Tonal can find the sign-in gone, not only a sync.
        if sources.tonalSignedOutOn != TonalService.signedOutOn { sources.tonalSignedOutOn = TonalService.signedOutOn }
        WeeklyRefresh.schedule(schedule.options, today: today, minute: minute)
        await Notifier.shared.rebuild(days: (0..<7).map { day(today.adding($0)) }, schedule: schedule, today: today, minute: minute,
                                      plannedWeeks: plannedWeeks, facts: reminderFacts)
    }

    /// A failed look, for example on a locked phone, keeps what was known before.
    func readSources() async {
        guard UserDefaults.standard.bool(forKey: "health.asked") else { return }
        if let found = try? await HealthFreshness.shared.weighIn() { (sources.last[.weighIn], sources.fromHume) = (found.last, found.fromHume) }
        if let found = try? await HealthFreshness.shared.watch() { (sources.last[.watch], sources.watchWokeLocked) = (found, nil) }
    }

    /// The short version of `refresh` for when Apple Health wakes the app: no network, no widget.
    func sourcesChanged(watch: Bool) async {
        if watch { sources.wokeForWatch = true } else { sources.wokeForBody = true }
        sourceCheck += 1
        let mine = sourceCheck
        // Several kinds of data arrive together; only the last one does the work.
        try? await Task.sleep(for: .milliseconds(300))
        guard mine == sourceCheck else { return }
        // Every kind answers once when Lilac starts, so a burst with body data in it says nothing about the Watch.
        let fromWatch = sources.wokeForWatch && !sources.wokeForBody
        (sources.wokeForWatch, sources.wokeForBody) = (false, false)
        guard isOpen, onboarded else { return }
        tick()
        // A waiting reminder means the Watch has sent data before. Without one there is nothing to delay.
        if fromWatch, !UIApplication.shared.isProtectedDataAvailable, await Notifier.shared.isWaiting(for: .watch) { sources.watchWokeLocked = today }
        await readSources()
        await rebuildReminders()
    }
}
