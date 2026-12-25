import Foundation
import LilacCore
import UIKit
import UserNotifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Notifier()
    private let center = UNUserNotificationCenter.current()

    /// Must run before launch finishes, or a tap on a notification's button is lost.
    func start() {
        center.delegate = self
        let snooze = UNNotificationAction(identifier: "snooze", title: "Remind me in 30 min")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Reminder.Kind.meal.rawValue, actions: [UNNotificationAction(identifier: "eatAll", title: "Ate all of it"), snooze], intentIdentifiers: []),
            UNNotificationCategory(identifier: Reminder.Kind.activity.rawValue, actions: [UNNotificationAction(identifier: "done", title: "Done"), snooze], intentIdentifiers: []),
            UNNotificationCategory(identifier: Reminder.Kind.planWeek.rawValue, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: Reminder.Kind.closeOut.rawValue, actions: [snooze], intentIdentifiers: []),
            UNNotificationCategory(identifier: Reminder.Kind.measure.rawValue, actions: [snooze], intentIdentifiers: []),
            UNNotificationCategory(identifier: Reminder.Kind.stale.rawValue, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: Reminder.Kind.summary.rawValue, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: Reminder.Kind.pickUp.rawValue, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: Reminder.Kind.signIn.rawValue, actions: [], intentIdentifiers: []),
        ])
    }

    func askPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func canAsk() async -> Bool { await center.notificationSettings().authorizationStatus == .notDetermined }

    enum Permission { case allowed, notAsked, denied }

    func permission() async -> Permission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }

    /// iOS shows its question only once. After that the switch is in iPhone Settings.
    @MainActor
    func turnOn() async {
        if await canAsk() {
            _ = await askPermission()
            await AppStore.shared.publish()
        } else if let u = URL(string: UIApplication.openNotificationSettingsURLString) { await UIApplication.shared.open(u) }
    }

    /// Which one-time reminders were really scheduled.
    @MainActor private var sent: SentReminders {
        get { UserDefaults.standard.data(forKey: "reminders.sent").flatMap { try? JSONDecoder().decode(SentReminders.self, from: $0) } ?? SentReminders() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "reminders.sent") }
    }

    func isWaiting(for source: DataSource) async -> Bool {
        await center.pendingNotificationRequests().contains { $0.identifier.hasSuffix("-stale-\(source.rawValue)") }
    }

    @MainActor private var latest = 0
    @MainActor private var running: Task<Void, Never>?

    /// One at a time, and only the newest: two at once could bring back a reminder for something already done.
    @MainActor
    func rebuild(days: [DayRecord], schedule: Schedule, today: DayKey, minute: Int, plannedWeeks: Set<DayKey>, facts: ReminderFacts) async {
        latest += 1
        let (mine, before) = (latest, running)
        let task = Task { @MainActor in
            await before?.value
            guard mine == latest else { return }
            await schedulePending(days: days, schedule: schedule, today: today, minute: minute, plannedWeeks: plannedWeeks, facts: facts)
        }
        running = task
        await task.value
    }

    @MainActor
    private func schedulePending(days: [DayRecord], schedule: Schedule, today: DayKey, minute: Int, plannedWeeks: Set<DayKey>, facts: ReminderFacts) async {
        var facts = facts
        let allowed = await permission() == .allowed
        // With notifications off nothing waiting will be shown, so it doesn't count as sent.
        facts.sent = allowed ? sent : sent.withoutWaiting(now: today, minute: minute)
        let plan = ReminderPlanner.plan(days: days, schedule: schedule, now: today, minute: minute, facts: facts) { plannedWeeks.contains($0) }
        let wanted = Set(plan.reminders.map(\.id))
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        // A snooze belongs to the user. It goes only when its item is done.
        let open = Set(wanted.map { "snooze-" + $0 })
        let done = Set(pending.filter { id in
            id.hasPrefix("snooze-") ? !open.contains(id) && !ReminderPlanner.isOpen(String(id.dropFirst(7)), days: days, lastMeasured: facts.lastMeasured) : !wanted.contains(id) && !plan.leavesAlone(id)
        })
        center.removePendingNotificationRequests(withIdentifiers: Array(done))
        // Snoozes and the two notes below need their places too.
        let reminders = plan.fitting(beside: pending.count { !done.contains($0) && !wanted.contains($0) } + 2)
        center.removePendingNotificationRequests(withIdentifiers: wanted.subtracting(reminders.map(\.id)).filter(pending.contains))
        var failed = false
        for r in reminders {
            let c = UNMutableNotificationContent()
            c.title = r.title
            c.body = r.body
            c.sound = .default
            c.categoryIdentifier = r.kind.rawValue
            c.userInfo = ["day": r.day.description, "target": r.target]
            c.threadIdentifier = r.kind.rawValue
            let at = DateComponents(year: r.day.year, month: r.day.month, day: r.day.day, hour: r.minute / 60, minute: r.minute % 60)
            do { try await center.add(UNNotificationRequest(identifier: r.id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false))) } catch { failed = true }
        }
        // What iOS refused doesn't count as sent either. The next planning tries again.
        sent = allowed && !failed ? plan.sent : facts.sent.withoutWaiting(now: today, minute: minute)
        await addSafetyNets(after: today, warnsWhenOut: plan.warnsWhenOut)
    }

    /// Reminders cover a week. If the app stays shut that long, one last note says so.
    private func addSafetyNets(after today: DayKey, warnsWhenOut: Bool) async {
        func add(_ id: String, _ title: String, _ body: String, _ day: DayKey) async {
            let c = UNMutableNotificationContent()
            c.title = title
            c.body = body
            let at = DateComponents(year: day.year, month: day.month, day: day.day, hour: 10)
            try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false)))
        }
        if warnsWhenOut { await add("quiet", "Your plan has gone quiet", "Open Lilac to bring back your reminders.", today.adding(7)) }
        if let expiry = BuildInfo.expires { await add("expiry", "Lilac needs an update", "This TestFlight build stops opening on \(expiry.formatted(date: .abbreviated, time: .omitted)).", DayKey(expiry).adding(-14)) }
    }

    // MARK: Delegate

    // Completion handlers, not async: iOS expects the answer on the main thread.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            await self.handle(response.actionIdentifier, response.notification.request)
            completionHandler()
        }
    }

    @MainActor
    private func handle(_ action: String, _ request: UNNotificationRequest) async {
        let info = request.content.userInfo, store = AppStore.shared
        let target = info["target"] as? String
        guard let day = (info["day"] as? String).flatMap({ DayKey($0) }), let target else { return }
        store.open()
        switch action {
        case "eatAll":
            guard let slot = MealSlot(rawValue: target) else { return }
            store.edit(day) { $0.eatAll(slot) }
            await store.publish()
        case "done":
            guard let id = UUID(uuidString: target) else { return }
            store.edit(day) { $0.setStatus(.done, activity: id) }
            await store.publish()
        case "snooze":
            guard let c = request.content.mutableCopy() as? UNMutableNotificationContent else { return }
            let base = request.identifier.hasPrefix("snooze-") ? String(request.identifier.dropFirst(7)) : request.identifier
            try? await center.add(UNNotificationRequest(identifier: "snooze-" + base, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1800, repeats: false)))
        case UNNotificationDefaultActionIdentifier: Router.shared.open(kind: request.content.categoryIdentifier, target: target, day: day)
        default: break
        }
    }
}

enum BuildInfo {
    /// TestFlight builds stop opening 90 days after upload.
    static var expires: Date? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "LilacBuildTime") as? String, let time = Double(raw), time > 0 else { return nil }
        return Date(timeIntervalSince1970: time).addingTimeInterval(90 * 86_400)
    }
}
