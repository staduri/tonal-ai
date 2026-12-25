import Foundation
import LilacCore
import UIKit

/// What each source last sent, for reminders and Settings. In memory only.
struct SourceStatus {
    var last: [DataSource: LastReceived] = [:]
    var fromHume = false
    /// The day Apple Health woke Lilac on a locked phone, almost always for Watch data it couldn't read yet.
    /// Only delays the reminder; Settings shows real dates.
    var watchWokeLocked: DayKey?
    /// Why the latest Tonal sync failed. Nil after one that worked.
    private(set) var tonalProblem: String?
    private var tonalSignedOut = false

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
        facts.summary = summaryNote
        return facts
    }

    func rebuildReminders() async {
        guard isOpen, onboarded else { return }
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
    func sourcesChanged() async {
        sourceCheck += 1
        let mine = sourceCheck
        // Several kinds of data arrive together; only the last one does the work.
        try? await Task.sleep(for: .milliseconds(300))
        guard mine == sourceCheck, isOpen, onboarded else { return }
        tick()
        // A waiting reminder means the Watch has sent data before. Without one there is nothing to delay.
        if !UIApplication.shared.isProtectedDataAvailable, await Notifier.shared.isWaiting(for: .watch) { sources.watchWokeLocked = today }
        await readSources()
        await rebuildReminders()
    }
}
