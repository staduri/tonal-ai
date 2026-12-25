import LilacCore
import SwiftUI

/// Every reminder, and what to do when a source goes quiet.
struct NotificationsPage: View {
    @Environment(AppStore.self) private var store
    var showsSources = false

    var body: some View {
        ScrollViewReader { scroll in
            Form {
                PermissionSection()
                DailyReminderSection()
                SummaryReminderSection(options: store.scheduled(\.options))
                MeasureReminderSection(options: store.scheduled(\.options))
                SourceReminderSection(options: store.scheduled(\.options))
            }
            .settingsPage("Notifications")
            .task {
                guard showsSources else { return }
                // Again once rows above have settled. The Watch row is in the middle, with the section's title above it.
                for wait in [100, 500] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    scroll.scrollTo(DataSource.watch.rawValue, anchor: .center)
                }
            }
        }
    }
}

private struct PermissionSection: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        if let state = store.sources.notifications, state != .allowed {
            Section { Button("Turn on notifications") { Task { await Notifier.shared.turnOn() } } } footer: {
                Text("None of these arrive until notifications are on.")
            }
        }
    }
}

private struct DailyReminderSection: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        Section {
            Toggle("Lunch and dinner", isOn: store.scheduled(\.remindMeals))
            Toggle("Workouts and walks", isOn: store.scheduled(\.remindActivities))
            if store.schedule.remindActivities { ActivityLeadPicker(options: store.scheduled(\.options)) }
            Toggle("Plan the week on Sunday", isOn: store.scheduled(\.remindWeekly))
            Toggle("Log your day, in the evening", isOn: store.scheduled(\.remindCloseOut))
        } footer: {
            if store.schedule.remindMeals || store.schedule.remindCloseOut { Text("Meal and evening reminders pause after 3 days with nothing logged. They come back when you log something.") }
        }
    }
}

/// How long before a workout or walk its reminder comes.
struct ActivityLeadPicker: View {
    @Binding var options: ReminderOptions
    var body: some View {
        Picker("Remind me", selection: $options.activityLead) {
            ForEach(choices([0, 5, 10, 15, 30, 60], options.activityLead), id: \.self) { Text($0 == 0 ? "When it starts" : "\($0) min before").tag($0) }
        }
    }
}

struct MeasureReminderSection: View {
    @Environment(AppStore.self) private var store
    @Binding var options: ReminderOptions

    var body: some View {
        Section {
            Toggle("Full body measurements", isOn: changing(\.measure))
            if options.measure {
                Picker("How often", selection: changing(\.measureEvery)) { ForEach(MeasureEvery.allCases) { Text($0.name).tag($0) } }
                Picker("Day", selection: changing(\.measureWeekday)) { ForEach(Weekday.allCases) { Text($0.name).tag($0) } }
                MinutePicker(title: "Time", minute: changing(\.measureMinute))
            }
        } footer: { if options.measure { Text("Skipped when you've just added tape measurements.") } }
    }

    /// A changed plan starts at its next chosen day instead of waiting a whole interval.
    private func changing<T>(_ path: WritableKeyPath<ReminderOptions, T>) -> Binding<T> {
        Binding(get: { options[keyPath: path] }, set: {
            var new = options
            new[keyPath: path] = $0
            new.measureSince = new.measureMinute > Date.now.minuteOfDay() ? store.today : store.today.adding(1)
            options = new
        })
    }
}

/// One switch per source, with what arrived last.
struct SourceReminderSection: View {
    @Environment(AppStore.self) private var store
    @AppStorage("health.asked") private var healthAsked = false
    @Binding var options: ReminderOptions

    var body: some View {
        let _ = store.connectionsVersion
        Section {
            ForEach(DataSource.allCases) { source in
                Toggle(isOn: $options[source].on) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name(source))
                        Text(last(source)).font(.footnote).foregroundStyle(Color.muted)
                        if source == .tonal, store.sources.tonalSignedOutOn == nil, let problem = store.sources.tonalProblem {
                            Text("Last sync failed. \(problem)").font(.footnote).foregroundStyle(Color.rose)
                        }
                    }
                }
                .id(source.rawValue)
                if options[source].on {
                    Picker("Remind me after", selection: $options[source].days) {
                        ForEach(choices([2, 3, 5, 7, 10, 14, 21, 30], options[source].days), id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days").tag($0) }
                    }
                    .accessibilityLabel("Remind me about \(name(source)) after")
                }
            }
        } header: { Text("When nothing arrives") } footer: {
            Text("One reminder each time a source goes quiet, and none for a source that has never sent anything. Tonal only counts when strength is in your week.")
        }
    }

    private func name(_ source: DataSource) -> String {
        switch source {
        case .weighIn: store.sources.fromHume ? "Hume weigh-ins" : "Weigh-ins"
        case .watch: "Apple Watch"
        case .tonal: "Tonal sessions"
        }
    }

    private func last(_ source: DataSource) -> String {
        if source == .tonal, store.sources.tonalSignedOutOn != nil { return "Tonal needs you to sign in again" }
        if source == .tonal, !TonalService.shared.isConnected { return "Not connected" }
        if source != .tonal, !healthAsked { return "Apple Health isn't connected" }
        switch store.sources.last[source] ?? .unknown {
        case .unknown: return "Not checked yet"
        case .never: return source == .tonal ? "No sessions yet" : "Nothing received. Lilac may not be allowed to read it in the Health app."
        case .on(let day):
            switch day.days(until: store.today) {
            case ...0: return "Last received today"
            case 1: return "Last received yesterday"
            case let n where n < 30: return "Last received \(n) days ago"
            default: return "Last received \(day.date(minute: 720).formatted(date: .abbreviated, time: .omitted))"
            }
        }
    }
}

/// A saved value that isn't on the list still shows as chosen.
private func choices(_ usual: [Int], _ current: Int) -> [Int] { Set(usual + [current]).sorted() }

/// Shown in Settings when Tonal ended the sign-in by itself.
struct TonalSignedOutRows: View {
    @Environment(AppStore.self) private var store
    var signIn: () -> Void

    var body: some View {
        if store.sources.tonalSignedOutOn != nil {
            Button(action: signIn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tonal needs you to sign in again").fontWeight(.semibold).foregroundStyle(Color.lavender)
                    Text("Lilac can't see your sessions until you do.").font(.footnote).foregroundStyle(Color.muted)
                }
            }
            Button("Stop using Tonal") { Task { await TonalService.shared.disconnect(); store.connectionsChanged() } }.foregroundStyle(Color.lavender)
        }
    }
}

/// One quiet line on Today while notifications are off, until it's dismissed.
struct RemindersOffNotice: View {
    @Environment(AppStore.self) private var store
    @AppStorage("notifications.noticeHidden") private var hidden = false

    var body: some View {
        if !hidden, let state = store.sources.notifications, state != .allowed {
            HStack(spacing: 0) {
                Button { Task { await Notifier.shared.turnOn() } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "bell.slash").foregroundStyle(Color.lavender)
                        VStack(alignment: .leading) {
                            Text("Reminders are off").font(.subheadline.weight(.semibold))
                            Text(state == .denied ? "Turn on notifications in iPhone Settings to get them." : "Turn on notifications to get them.")
                                .font(.footnote).foregroundStyle(Color.muted)
                        }
                        Spacer()
                    }
                    .contentShape(.rect)
                }
                Button { hidden = true } label: { Image(systemName: "xmark").font(.footnote).foregroundStyle(Color.muted).frame(width: 44, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Hide this notice")
            }
            .buttonStyle(.plain)
        }
    }
}
