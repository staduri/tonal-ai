import LilacCore
import SwiftUI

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
                        if source == .tonal, let problem = store.sources.tonalProblem {
                            Text("Last sync failed. \(problem)").font(.footnote).foregroundStyle(Color.rose)
                        }
                    }
                }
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
