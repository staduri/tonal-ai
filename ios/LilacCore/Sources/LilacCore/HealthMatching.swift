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

    public init(id: String, kind: ActivityKind, start: Date, end: Date, kcal: Double? = nil, km: Double? = nil, fromTonal: Bool = false) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.kcal = kcal
        self.km = km
        self.fromTonal = fromTonal
    }

    public var minutes: Double { max(0, end.timeIntervalSince(start) / 60) }

    func overlaps(_ other: RecordedWorkout) -> Bool {
        let shared = min(end, other.end).timeIntervalSince(max(start, other.start))
        let shorter = min(end.timeIntervalSince(start), other.end.timeIntervalSince(other.start))
        return shorter > 0 && shared / shorter > 0.5
    }
}

public enum WorkoutMatcher {
    /// The Watch and Tonal both record the same lifting session. Overlapping records of one
    /// kind become a group, led by Tonal's record, then the longest.
    static func groups(_ workouts: [RecordedWorkout]) -> [[RecordedWorkout]] {
        var out: [[RecordedWorkout]] = []
        for w in workouts.sorted(by: { $0.start < $1.start }) {
            if let i = out.firstIndex(where: { $0.contains { $0.kind == w.kind && $0.overlaps(w) } }) {
                out[i].append(w)
            } else {
                out.append([w])
            }
        }
        return out.map { $0.sorted { ($0.fromTonal ? 1 : 0, $0.minutes) > ($1.fromTonal ? 1 : 0, $1.minutes) } }
    }

    /// Applies one day's recorded workouts to that day's plan. Safe to run any number of times.
    public static func apply(_ workouts: [RecordedWorkout], to day: DayRecord) -> DayRecord {
        var day = day
        for group in groups(workouts) {
            guard let lead = group.first, lead.minutes >= 5 else { continue }
            let ids = Set(group.map(\.id))
            if day.rejectedWorkouts?.contains(where: ids.contains) ?? false { continue }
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
            let open = day.activities.firstIndex { $0.kind == lead.kind && $0.status == .planned }
                ?? day.activities.firstIndex { $0.kind == lead.kind && $0.completion?.externalID == nil }
            if let i = open {
                day.activities[i].status = .done
                day.activities[i].completion = completion
            } else if lead.kind != .walk {
                // Off-plan training still counts. Extra strolls would only be noise.
                day.activities.append(PlannedActivity(kind: lead.kind, minutes: Int(lead.minutes.rounded()), status: .done, completion: completion))
            }
        }
        return day
    }
}
