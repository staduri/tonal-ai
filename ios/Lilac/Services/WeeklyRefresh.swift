import BackgroundTasks
import LilacCore

/// Asks iOS for a moment shortly before the weekly summary, so its text knows about that day too. iOS may not give one,
/// and then the text written last still stands.
enum WeeklyRefresh {
    static let id = "com.nuvenapp.lilac.weekly"
    private static let lead = 90

    static func schedule(_ options: ReminderOptions, today: DayKey, minute: Int) {
        guard options.summary else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
        var day = options.nextSummary(from: today, minute: minute)
        // Already in the window: everything was just refreshed, so aim for the next one.
        if day.date(minute: options.summaryMinute).timeIntervalSince(today.date(minute: minute)) <= Double(lead * 60) { day = day.adding(7) }
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = day.date(minute: options.summaryMinute).addingTimeInterval(Double(-lead * 60))
        // Not available in the simulator or with background refresh turned off.
        try? BGTaskScheduler.shared.submit(request)
    }
}

extension AppStore {
    /// Everything the weekly check looks at. Apple Health readings stay in memory.
    func weekInput(_ readings: TrendReadings = TrendReadings()) -> TrendInput {
        var readings = readings
        // The latest sync can be newer than the trends history.
        let known = Set(readings.workouts.map(\.id))
        readings.workouts += health.workouts.filter { !known.contains($0.id) }
        return TrendInput(today: today, profile: profile, days: days, measurements: measurements,
                          weight: health.weight, bodyFat: health.bodyFat, leanMass: health.leanMass, readings: readings)
    }

    var summaryNote: SummaryNote {
        WeeklyCheck.note(for: schedule.options.nextSummary(from: today, minute: minute), options: schedule.options, weekInput())
    }

    func weeklyRefresh() async {
        open()
        await refresh()
    }
}
