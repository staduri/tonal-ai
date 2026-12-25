import Foundation

/// A finished workout from Apple Health or Tonal, reduced to what matching needs.
public struct RecordedWorkout: Hashable, Sendable {
    public var id: String
    public var kind: ActivityKind
    public var start: Date
    public var end: Date
    public var kcal: Double?
    public var km: Double?
    public var fromTonal: Bool
    /// What Apple Health calls it, for kinds Lilac files under "other".
    public var name: String?

    public init(id: String, kind: ActivityKind, start: Date, end: Date, kcal: Double? = nil, km: Double? = nil, fromTonal: Bool = false, name: String? = nil) {
        self.name = name
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.kcal = kcal
        self.km = km
        self.fromTonal = fromTonal
    }

    public var minutes: Double { max(0, end.timeIntervalSince(start) / 60) }

    /// "Other" only matches its own name, so a tennis match never ticks off a golf round.
    func isSameKind(_ kind: ActivityKind, name other: String?) -> Bool {
        guard self.kind == kind else { return false }
        return kind != .other || name.map { $0.caseInsensitiveCompare((other ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame } ?? false
    }

    func overlaps(_ other: RecordedWorkout) -> Bool {
        let shared = min(end, other.end).timeIntervalSince(max(start, other.start))
        let shorter = min(end.timeIntervalSince(start), other.end.timeIntervalSince(other.start))
        return shorter > 0 && shared / shorter > 0.5
    }
}

public enum WorkoutMatcher {
    /// The Watch and Tonal both record the same lifting session. Overlapping records of one kind become a group,
    /// led by Tonal's record, then the longest. Whatever the Watch called it, a recording made during a Tonal
    /// session is that session.
    static func groups(_ workouts: [RecordedWorkout]) -> [[RecordedWorkout]] {
        var out: [[RecordedWorkout]] = []
        // Tonal's first, so one long Watch recording can't melt two Tonal sessions into one.
        for w in workouts.sorted(by: { ($0.fromTonal ? 0 : 1, $0.start) < ($1.fromTonal ? 0 : 1, $1.start) }) {
            let mine = out.indices.filter { out[$0].contains { ($0.fromTonal || $0.isSameKind(w.kind, name: w.name)) && $0.overlaps(w) } }
            guard let first = mine.first else {
                out.append([w])
                continue
            }
            out[first].append(w)
            // It can also tie an earlier piece to the group.
            for i in mine.dropFirst().reversed() where !out[i].contains(where: \.fromTonal) { out[first] += out.remove(at: i) }
        }
        return out.map { $0.sorted { ($0.fromTonal ? 1 : 0, $0.minutes) > ($1.fromTonal ? 1 : 0, $1.minutes) } }
            .sorted { ($0.map(\.start).min() ?? .distantPast) < ($1.map(\.start).min() ?? .distantPast) }
    }

    /// Applies one day's recorded workouts to that day's plan. Safe to run any number of times.
    public static func apply(_ workouts: [RecordedWorkout], to day: DayRecord) -> DayRecord {
        var day = day
        for group in groups(workouts) {
            guard let lead = group.first, lead.minutes >= 5 else { continue }
            let ids = Set(group.map(\.id))
            // Taking away the Watch's wrongly named copy says nothing about the Tonal session.
            let rejected = Set(day.rejectedWorkouts ?? [])
            if group.contains(where: { rejected.contains($0.id) && $0.isSameKind(lead.kind, name: lead.name) }) { continue }
            if lead.fromTonal { dropExtras(of: group, from: &day) }
            var completion = Completion(source: lead.fromTonal ? .tonal : .health, externalID: lead.id, recordIDs: ids.sorted(), minutes: lead.minutes.rounded(),
                                        kcal: group.compactMap(\.kcal).max(), km: group.compactMap(\.km).max())
            if let known = day.activities.firstIndex(where: { !($0.completion?.allIDs.isDisjoint(with: ids) ?? true) }), let old = day.activities[known].completion {
                // Seen before: refresh the numbers, which are not kept on disk.
                completion.recordIDs = old.allIDs.union(ids).sorted()
                if old.source == .tonal { (completion.source, completion.externalID) = (.tonal, old.externalID) }
                day.activities[known].completion = completion
                continue
            }
            if lead.kind == .walk, lead.minutes < 10 { continue }
            let open = planned(for: lead, in: day)
                ?? day.activities.firstIndex { lead.isSameKind($0.kind, name: $0.name) && $0.completion?.externalID == nil }
                // A dog walk recorded as a hike is still the dog walk.
                ?? (lead.kind == .hike ? day.activities.firstIndex { $0.kind == .walk && $0.status == .planned }
                    ?? day.activities.firstIndex { $0.kind == .walk && $0.status == .done && $0.completion?.externalID == nil } : nil)
            if let i = open {
                day.activities[i].status = .done
                day.activities[i].completion = completion
            } else if lead.kind != .walk {
                // Off-plan training still counts. Extra strolls would only be noise.
                day.activities.append(PlannedActivity(kind: lead.kind, minutes: Int(lead.minutes.rounded()), status: .done, completion: completion, name: lead.name))
            }
        }
        return day
    }

    /// The Watch's copy often arrives first and gets added as training of its own, such as HIIT. Once Tonal's record shows
    /// what it was, that entry goes. Only one that looks exactly as `apply` adds it, never something planned.
    private static func dropExtras(of group: [RecordedWorkout], from day: inout DayRecord) {
        day.activities.removeAll { a in
            guard a.status == .done, a.completion?.source == .health, a.startMinute == nil, a.workout == nil, a.focus == nil, a.kind != group[0].kind,
                  let copy = group.first(where: { $0.id == a.completion?.externalID }) else { return false }
            return copy.isSameKind(a.kind, name: a.name) && a.minutes == Int(copy.minutes.rounded())
        }
    }

    /// The planned session this recording belongs to. With several of a kind that all have a set time, the closest one.
    private static func planned(for w: RecordedWorkout, in day: DayRecord) -> Int? {
        let open = day.activities.indices.filter { day.activities[$0].status == .planned && w.isSameKind(day.activities[$0].kind, name: day.activities[$0].name) }
        guard open.count > 1, open.allSatisfy({ day.activities[$0].startMinute != nil }) else { return open.first }
        let began = w.start.minuteOfDay()
        return open.min { abs(day.activities[$0].startMinute! - began) < abs(day.activities[$1].startMinute! - began) }
    }
}
