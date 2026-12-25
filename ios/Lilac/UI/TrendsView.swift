import Charts
import LilacCore
import SwiftUI

struct TrendsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @AppStorage("health.asked") private var healthAsked = false
    @State private var health = TrendsHealth.shared
    @State private var findings: [TrendFinding]?
    @State private var problem: String?

    private struct LoadKey: Equatable { var today: DayKey, active: Bool }

    private var input: TrendInput {
        TrendInput(today: store.today, profile: store.profile, days: store.days, measurements: store.measurements,
                   weight: store.health.weight, bodyFat: store.health.bodyFat, leanMass: store.health.leanMass, readings: health.readings)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if health.needsAsking { askCard }
                    if let findings { sections(findings) }
                    if !health.finished { ProgressView("Reading Apple Health").frame(maxWidth: .infinity) }
                }
                .padding(.horizontal, Space.edge)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.canvas)
            .navigationTitle("Trends")
            .navigationDestination(for: String.self) { id in
                if let f = findings?.first(where: { $0.id == id }) { TrendDetail(finding: f, today: store.today) }
            }
        }
        .task(id: LoadKey(today: store.today, active: phase == .active)) {
            if phase == .active { await health.load(today: store.today) }
        }
        .task(id: input) {
            let input = input
            let new = await Task.detached(priority: .userInitiated) { input.findings() }.value
            if !Task.isCancelled { findings = new }
        }
    }

    @ViewBuilder private func sections(_ all: [TrendFinding]) -> some View {
        let changed = all.filter { if case .changed = $0.outcome { true } else { false } }
        let steady = all.filter { if case .steady = $0.outcome { true } else { false } }
        let waiting = all.filter { $0.missingText != nil }
        if !changed.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Changed")
                ForEach(changed) { TrendCard(finding: $0, today: store.today) }
            }
        } else if health.finished {
            Card {
                Text(steady.isEmpty ? "Trends show up after about eight weeks of readings from Apple Health or your own log." : "Nothing has clearly changed lately.")
                    .foregroundStyle(Color.muted)
            }
        }
        if !steady.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("No clear change")
                ForEach(steady) { TrendCard(finding: $0, today: store.today) }
            }
        }
        // Until Apple Health has answered, "not enough" could be wrong.
        if !waiting.isEmpty, health.finished {
            Card {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(waiting) { f in
                            Divider()
                            if f.points.isEmpty { waitingRow(f) } else {
                                NavigationLink(value: f.id) {
                                    HStack {
                                        waitingRow(f)
                                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.muted).accessibilityHidden(true)
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(PopButton())
                            }
                        }
                    }
                    .padding(.top, 10)
                } label: {
                    Text("Not enough data yet").font(.headline).foregroundStyle(Color.ink).frame(minHeight: 32)
                }
            }
        }
    }

    private func waitingRow(_ f: TrendFinding) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(f.sentence).foregroundStyle(Color.ink)
            Text(f.missingText ?? "").font(.footnote).foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var askCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("See more trends").font(.headline)
                Text(healthAsked ? "Lilac can now also read heart rate variability, exercise minutes and VO2 max from Apple Health. The readings stay on this iPhone."
                                 : "Lilac can compare your weight, sleep, heart rate and activity from Apple Health. The readings stay on this iPhone.")
                    .font(.subheadline).foregroundStyle(Color.muted)
                Button("Choose what to share") {
                    Task {
                        do {
                            problem = nil
                            try await health.ask(today: store.today)
                            healthAsked = true
                            AppDelegate.watchHealth()
                            await store.refresh()
                        } catch { problem = error.localizedDescription }
                    }
                }
                .buttonStyle(SoftButton())
                if let problem { Text(problem).font(.footnote).foregroundStyle(Color.rose) }
            }
        }
    }
}

private extension TrendFinding.Goal {
    var text: String { self == .closer ? "Closer to your goal" : "Further from your goal" }
}

private struct TrendCard: View {
    var finding: TrendFinding
    var today: DayKey

    var body: some View {
        if let c = finding.comparison {
            NavigationLink(value: finding.id) {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(finding.sentence).font(.headline).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.muted).accessibilityHidden(true)
                        }
                        if let goal = finding.goal { Text(goal.text).font(.subheadline).foregroundStyle(Color.muted) }
                        TrendChart(finding: finding, comparison: c, start: finding.metric.rule.start(today), end: c.end, blockDays: finding.metric.rule.blockDays, small: true)
                            .frame(height: 72)
                            .accessibilityHidden(true)
                        ComparisonNumbers(metric: finding.metric, comparison: c)
                    }
                }
            }
            .buttonStyle(PopButton())
            .accessibilityElement(children: .combine)
        }
    }
}

/// The two averages, side by side while they fit.
private struct ComparisonNumbers: View {
    var metric: TrendMetric
    var comparison: TrendComparison

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) { earlier; recent }
            VStack(alignment: .leading, spacing: 10) { earlier; recent }
        }
    }

    private var earlier: some View { number("Average before", comparison.earlier, .muted) }
    private var recent: some View { number("Average since \(comparison.recentFrom.brief)", comparison.recent, .lavender) }

    private func number(_ title: String, _ value: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Capsule().fill(color).frame(width: 14, height: 3).accessibilityHidden(true)
                Text(title).font(.footnote).foregroundStyle(Color.muted)
            }
            Text(metric.text(value)).font(.title3.weight(.semibold).monospacedDigit()).fontDesign(.rounded).foregroundStyle(Color.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Dots for the readings and a flat line for each average. Dots aren't joined, so a gap looks like a gap.
private struct TrendChart: View {
    var finding: TrendFinding
    var comparison: TrendComparison?
    var start: DayKey
    var end: DayKey
    var blockDays: Int
    var small = false

    var body: some View {
        let dots = finding.averages(blockDays: blockDays, from: start, to: end)
        let c = comparison
        Chart {
            ForEach(dots) { PointMark(x: .value("Day", noon($0.day)), y: .value(finding.metric.name, $0.value)).symbolSize(small ? 14 : 22).foregroundStyle(Color.lavender.opacity(0.4)) }
            if let c {
                if c.recentFrom > start { line(max(c.earlierFrom, start), c.recentFrom.adding(-1), c.earlier, .muted) }
                line(max(c.recentFrom, start), c.end, c.recent, .lavender)
            }
        }
        .chartXScale(domain: start.adding(-blockDays / 2).date()...end.adding(1).date())
        .chartYScale(domain: range(dots.map(\.value) + (c.map { [$0.earlier, $0.recent] } ?? [])))
        .chartXAxis(small ? .hidden : .automatic)
        .chartYAxis(small ? .hidden : .automatic)
    }

    private func noon(_ day: DayKey) -> Date { day.date(minute: 720) }

    private func line(_ from: DayKey, _ to: DayKey, _ value: Double, _ color: Color) -> some ChartContent {
        RuleMark(xStart: .value("From", noon(from)), xEnd: .value("To", noon(to)), y: .value("Average", value))
            .lineStyle(.init(lineWidth: 3, lineCap: .round)).foregroundStyle(color)
    }

    /// The automatic range draws upside down when every value is close together.
    private func range(_ values: [Double]) -> ClosedRange<Double> {
        let low = values.min() ?? 0, high = values.max() ?? 1
        let room = max((high - low) * 0.12, abs(high) * 0.01, 0.1)
        return (low >= 0 ? max(0, low - room) : low - room)...(high + room)
    }
}

private struct TrendDetail: View {
    var finding: TrendFinding
    var today: DayKey
    @State private var range = 182

    private var metric: TrendMetric { finding.metric }
    private var end: DayKey { metric.rule.end(today) }
    private var start: DayKey { end.adding(1 - range) }
    private var weekly: Bool { metric.chartsByWeek || range > 100 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Range", selection: $range) {
                    Text("1 mo").accessibilityLabel("1 month").tag(30)
                    Text("3 mo").accessibilityLabel("3 months").tag(91)
                    Text("6 mo").accessibilityLabel("6 months").tag(182)
                    Text("12 mo").accessibilityLabel("12 months").tag(365)
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 4) {
                    Text(finding.missingText ?? finding.sentence).font(.title3.weight(.semibold)).fontDesign(.rounded)
                    if let goal = finding.goal { Text(goal.text).foregroundStyle(Color.muted) }
                }
                Card { chart }
                if let c = finding.comparison {
                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            ComparisonNumbers(metric: metric, comparison: c)
                            Text("Compares \(c.recentFrom.brief) to \(c.end.brief) with \(c.earlierFrom.brief) to \(c.recentFrom.adding(-1).brief).\(metric.rule.dropsOutliers ? " Readings far from the rest are left out of the averages." : "")")
                                .font(.footnote).foregroundStyle(Color.muted)
                        }
                    }
                }
            }
            .padding(.horizontal, Space.edge)
            .padding(.bottom, 32)
        }
        .background(Color.canvas)
        .navigationTitle(metric.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var chart: some View {
        let dots = finding.averages(blockDays: weekly ? 7 : 1, from: start, to: end)
        if dots.isEmpty {
            Text("No readings in this range.").foregroundStyle(Color.muted)
        } else if dots.count == 1 {
            Text("One \(weekly ? "week" : "day") with readings in this range: \(metric.text(dots[0].value)).").foregroundStyle(Color.muted)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                TrendChart(finding: finding, comparison: finding.comparison, start: start, end: end, blockDays: weekly ? 7 : 1)
                    .frame(height: 240)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(metric.name) over time")
                    .accessibilityValue("From \(metric.text(dots.map(\.value).min() ?? 0)) to \(metric.text(dots.map(\.value).max() ?? 0))")
                Text("\(weekly ? "Each dot is a week's average" : "Each dot is a day"), in \(metric.unitName).").font(.footnote).foregroundStyle(Color.muted)
            }
        }
    }
}
