import Foundation

// Pure routine detection and suggestion planning for "Set a timer for …?" notifications.
// No UserNotifications, SwiftData or UI in here: plain values in, plain values out.

/// A label the user tends to start on a given weekday around the same time.
nonisolated struct RoutinePattern: Sendable, Equatable, Identifiable {
    /// Stable, name-free key (FNV-1a of the label key), safe to put in a notification.
    var key: String
    var labelKey: String
    /// The most recent spelling of the label.
    var label: String
    /// 1...7, Sunday = 1.
    var weekday: Int
    /// Typical start, minutes after local midnight (median of the cluster).
    var minuteOfDay: Int
    /// What "Start" uses: the usual planned length, else the usual focused length (nil = open-ended).
    var usualMinutes: Int?
    /// Distinct days in the cluster within the lookback window.
    var occurrences: Int
    var lastSeen: Date
    var isPrivate: Bool

    var id: String { "\(key).\(weekday)" }

    /// More repetitions and more recent ones rank higher.
    func score(now: Date) -> Double {
        let ageDays = max(0, now.timeIntervalSince(lastSeen) / 86_400)
        return Double(occurrences) * pow(0.5, ageDays / 14)
    }
}

nonisolated enum RoutineDetector {
    struct Rules: Sendable, Equatable {
        /// Only the recent past counts: habits change.
        var lookbackDays = 56
        /// A cluster needs this many distinct days…
        var minimumOccurrences = 3
        /// …inside a window of ± this many minutes around its median…
        var windowMinutes = 45
        /// …and must have happened within this many days.
        var maximumAgeDays = 21
    }

    /// FNV-1a 64: deterministic across launches and devices (Swift's `Hasher` isn't).
    static func stableKey(_ labelKey: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in labelKey.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01b3
        }
        return String(h, radix: 16)
    }

    /// `history` must be sorted by start (as `LearningService.history` is); only its tail
    /// inside the lookback window is read.
    static func detect(history: [SessionSample], now: Date, calendar: Calendar = .current, rules: Rules = Rules()) -> [RoutinePattern] {
        let cutoff = now.addingTimeInterval(-Double(rules.lookbackDays) * 86_400)
        // Binary search for the first sample inside the window.
        var lo = 0, hi = history.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if history[mid].start < cutoff { lo = mid + 1 } else { hi = mid }
        }
        struct Hit { var minute: Int; var day: Date; var sample: SessionSample }
        var groups: [String: [Int: [Hit]]] = [:]   // labelKey → weekday → hits
        for s in history[lo...] where !s.labelKey.isEmpty && s.start <= now {
            let c = calendar.dateComponents([.hour, .minute], from: s.start)
            let minute = (c.hour ?? s.hour) * 60 + (c.minute ?? 0)
            groups[s.labelKey, default: [:]][s.weekday, default: []]
                .append(Hit(minute: minute, day: calendar.startOfDay(for: s.start), sample: s))
        }

        var out: [RoutinePattern] = []
        for (labelKey, byDay) in groups {
            for (weekday, hits) in byDay where hits.count >= rules.minimumOccurrences {
                // Densest window: for each hit as an anchor, the hits within ±window.
                var best: [Hit] = []
                for anchor in hits {
                    let near = hits.filter { abs($0.minute - anchor.minute) <= rules.windowMinutes }
                    let days = Set(near.map(\.day)).count
                    if days > Set(best.map(\.day)).count { best = near }
                }
                // One per day (the earliest start that day), so a day with two sessions
                // counts once.
                var perDay: [Date: Hit] = [:]
                for h in best where perDay[h.day].map({ h.minute < $0.minute }) ?? true { perDay[h.day] = h }
                let cluster = perDay.values.sorted { $0.sample.start < $1.sample.start }
                guard cluster.count >= rules.minimumOccurrences, let last = cluster.last else { continue }
                guard now.timeIntervalSince(last.sample.start) <= Double(rules.maximumAgeDays) * 86_400 else { continue }
                let minute = Int(Stats.median(cluster.map { Double($0.minute) }) ?? Double(last.minute))
                let planned = cluster.compactMap(\.sample.plannedMinutes)
                let usual: Int?
                if planned.count * 2 >= cluster.count, let p = Stats.median(planned) {
                    usual = Int(p.rounded())
                } else if planned.isEmpty {
                    usual = nil
                } else {
                    let f = Stats.median(cluster.map(\.sample.focusedMinutes)) ?? 25
                    usual = max(5, Int((f / 5).rounded()) * 5)
                }
                out.append(RoutinePattern(key: stableKey(labelKey), labelKey: labelKey,
                                          label: last.sample.label.trimmingCharacters(in: .whitespacesAndNewlines),
                                          weekday: weekday, minuteOfDay: minute, usualMinutes: usual,
                                          occurrences: cluster.count, lastSeen: last.sample.start,
                                          isPrivate: last.sample.isPrivate))
            }
        }
        return out.sorted { $0.id < $1.id }
    }
}

/// Device-local memory of how suggestions were received, for backing off.
nonisolated struct SuggestionLedger: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var consecutiveDismissals = 0
        var snoozedUntil: Date?
    }

    /// Keyed by `RoutinePattern.id` (name-free key + weekday).
    var entries: [String: Entry] = [:]
    /// Identifiers of the notifications currently scheduled, so they can be replaced.
    var scheduledIDs: [String] = []

    /// After this many "Not today"s in a row a pattern rests for `snoozeDays`.
    static let dismissalLimit = 3
    static let snoozeDays = 28

    mutating func dismissed(_ patternID: String, now: Date) {
        var e = entries[patternID] ?? Entry()
        e.consecutiveDismissals += 1
        if e.consecutiveDismissals >= Self.dismissalLimit {
            e.snoozedUntil = now.addingTimeInterval(Double(Self.snoozeDays) * 86_400)
            e.consecutiveDismissals = 0
        }
        entries[patternID] = e
    }

    mutating func accepted(_ patternID: String) {
        entries[patternID] = nil
    }

    func isResting(_ patternID: String, now: Date) -> Bool {
        guard let until = entries[patternID]?.snoozedUntil else { return false }
        return now < until
    }
}

nonisolated struct PlannedSuggestion: Sendable, Equatable {
    var pattern: RoutinePattern
    var fireDate: Date

    /// e.g. "hora.suggest.1a2b3c.20261118"
    func identifier(calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: fireDate)
        return "\(SuggestionPlanner.identifierPrefix)\(pattern.key).\(String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0))"
    }
}

nonisolated enum SuggestionPlanner {
    static let identifierPrefix = "hora.suggest."
    static let perDay = 2
    static let leadMinutes = 10
    static let horizonDays = 7

    /// The suggestions to schedule from `now` over the next `horizonDays`: at most `perDay`
    /// per day (best patterns first), none for a label already done today, none while a
    /// session is running (`busyUntil`), none for resting patterns, none in the past.
    static func plan(patterns: [RoutinePattern], now: Date, calendar: Calendar = .current,
                     doneToday: Set<String>, ledger: SuggestionLedger, busyUntil: Date? = nil,
                     horizonDays: Int = horizonDays, perDay: Int = perDay, leadMinutes: Int = leadMinutes) -> [PlannedSuggestion] {
        let today = calendar.startOfDay(for: now)
        var out: [PlannedSuggestion] = []
        for offset in 0..<horizonDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            var candidates: [PlannedSuggestion] = []
            for p in patterns where p.weekday == weekday {
                if offset == 0 && doneToday.contains(p.labelKey) { continue }
                guard let start = calendar.date(byAdding: .minute, value: p.minuteOfDay, to: day) else { continue }
                let fire = start.addingTimeInterval(-Double(leadMinutes) * 60)
                guard fire > now else { continue }
                if let busyUntil, fire < busyUntil { continue }
                if ledger.isResting(p.id, now: fire) { continue }
                candidates.append(PlannedSuggestion(pattern: p, fireDate: fire))
            }
            // One per label per day (patterns are per weekday, so this only guards input).
            var seen = Set<String>()
            let best = candidates
                .sorted { $0.pattern.score(now: now) == $1.pattern.score(now: now) ? $0.fireDate < $1.fireDate : $0.pattern.score(now: now) > $1.pattern.score(now: now) }
                .filter { seen.insert($0.pattern.labelKey).inserted }
                .prefix(perDay)
            out.append(contentsOf: best.sorted { $0.fireDate < $1.fireDate })
        }
        return out
    }

    /// The notification's words. A private pattern never shows its name.
    static func copy(for p: RoutinePattern) -> (title: String, body: String) {
        let length = p.usualMinutes.map { "Usually \(Format.minutesShort($0))." } ?? "Usually open-ended."
        if p.isPrivate || p.label.isEmpty { return ("Your usual timer?", length) }
        return ("Set a timer for “\(p.label)”?", length)
    }
}

nonisolated extension Format {
    /// "25 min", "1 h 30 min" (pure; usable off the main actor).
    static func minutesShort(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}
