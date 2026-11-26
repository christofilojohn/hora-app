import Foundation

// Pure, on-device learning. No SwiftData, CoreLocation, UI or NaturalLanguage types in here:
// everything works on plain values so it can be unit-tested and swapped out.

// MARK: - Inputs

/// Pause counts by reason for one session (or a sum of sessions).
nonisolated struct PauseTally: Sendable, Equatable, Codable {
    var takingBreak = 0
    var distracted = 0
    var interrupted = 0
    var other = 0
    var none = 0

    mutating func add(_ reason: PauseReason?) {
        switch reason {
        case .takingBreak: takingBreak += 1
        case .distracted: distracted += 1
        case .interrupted: interrupted += 1
        case .other: other += 1
        case nil: none += 1
        }
    }

    mutating func add(_ t: PauseTally) {
        takingBreak += t.takingBreak; distracted += t.distracted; interrupted += t.interrupted
        other += t.other; none += t.none
    }

    func count(for reason: PauseReason?) -> Int {
        switch reason {
        case .takingBreak: takingBreak
        case .distracted: distracted
        case .interrupted: interrupted
        case .other: other
        case nil: none
        }
    }

    var total: Int { takingBreak + distracted + interrupted + other + none }
}

/// One finished session, flattened into the features the learner uses.
nonisolated struct SessionSample: Sendable, Equatable, Codable {
    /// The session's id, so incremental updates can remove it again. Nil in synthetic data.
    var id: UUID?
    var label: String
    /// `LabelNormalizer.normalize(label)`, computed once (stored on the record).
    var labelKey: String
    var plannedMinutes: Double?
    var focusedMinutes: Double
    var wallMinutes: Double
    var start: Date
    /// 0...23 in the user's calendar.
    var hour: Int
    /// 1...7, Sunday = 1 (Calendar convention).
    var weekday: Int
    var placeID: UUID?
    var pauseCount: Int = 0
    var pauses = PauseTally()
    /// Opaque key of the session's category (the app passes a UUID string); nil = none.
    var categoryKey: String?
    /// Private session: learned from like any other; only notification copy changes.
    var isPrivate = false

    /// Whether the user stayed with it until the plan was met. Open-ended sessions count
    /// as completed (there was no target to miss).
    var reachedPlan: Bool {
        guard let plannedMinutes else { return true }
        return focusedMinutes >= plannedMinutes - 0.5
    }

    init(label: String, plannedMinutes: Double?, focusedMinutes: Double, wallMinutes: Double,
         start: Date, calendar: Calendar = .current, placeID: UUID? = nil, pauseCount: Int = 0, categoryKey: String? = nil) {
        self.init(id: nil, label: label, labelKey: LabelNormalizer.normalize(label), plannedMinutes: plannedMinutes,
                  focusedMinutes: focusedMinutes, wallMinutes: wallMinutes, start: start,
                  hour: calendar.component(.hour, from: start), weekday: calendar.component(.weekday, from: start),
                  placeID: placeID, pauseCount: pauseCount, categoryKey: categoryKey)
    }

    /// From precomputed fields (a stored record): no calendar or string work.
    init(id: UUID?, label: String, labelKey: String, plannedMinutes: Double?, focusedMinutes: Double, wallMinutes: Double,
         start: Date, hour: Int, weekday: Int, placeID: UUID? = nil, pauseCount: Int = 0, pauses: PauseTally = PauseTally(),
         categoryKey: String? = nil, isPrivate: Bool = false) {
        self.id = id
        self.label = label
        self.labelKey = labelKey
        self.plannedMinutes = plannedMinutes
        self.focusedMinutes = focusedMinutes
        self.wallMinutes = max(wallMinutes, focusedMinutes)
        self.start = start
        self.hour = hour
        self.weekday = weekday
        self.placeID = placeID
        self.pauseCount = pauseCount
        self.pauses = pauses
        self.categoryKey = categoryKey
        self.isPrivate = isPrivate
    }
}

nonisolated struct PredictionContext: Sendable, Equatable {
    var label: String
    var plannedMinutes: Double?
    var hour: Int
    var weekday: Int
    var placeID: UUID?
    var categoryKey: String?

    init(label: String, plannedMinutes: Double?, date: Date, calendar: Calendar = .current, placeID: UUID? = nil, categoryKey: String? = nil) {
        self.label = label
        self.plannedMinutes = plannedMinutes
        self.hour = calendar.component(.hour, from: date)
        self.weekday = calendar.component(.weekday, from: date)
        self.placeID = placeID
        self.categoryKey = categoryKey
    }
}

nonisolated struct DurationPrediction: Sendable, Equatable {
    var focusedMinutes: Double
    var wallMinutes: Double
    /// 0...1: how much of the estimate comes from sessions similar to this one rather than
    /// from the global prior.
    var confidence: Double
    /// Number of past sessions judged similar enough to inform the estimate.
    var similarSessions: Int

    /// Only worth showing when there is real evidence and a meaningful gap.
    func isWorthShowing(plannedMinutes: Double?) -> Bool {
        guard similarSessions >= 2, confidence >= 0.4 else { return false }
        guard let plannedMinutes else { return true }
        return abs(wallMinutes - plannedMinutes) >= max(3, plannedMinutes * 0.15)
    }
}

// MARK: - Protocols (swappable models)

nonisolated protocol LabelSimilarity: Sendable {
    /// 0 (unrelated) ... 1 (same task).
    func similarity(_ a: String, _ b: String) -> Double
}

nonisolated protocol DurationPredicting: Sendable {
    func predict(_ context: PredictionContext, history: [SessionSample]) -> DurationPrediction
}

/// Produces a vector for a short piece of text, or nil if unavailable. Implemented with
/// NaturalLanguage in the app; faked in tests.
nonisolated protocol TextVectorizing: Sendable {
    func vector(for text: String) -> [Double]?
    /// Cosine similarity at the low end counts as "unrelated", at the high end as "same task".
    /// Different embeddings have different baselines, so the vectorizer says what's normal.
    var cosineRange: ClosedRange<Double> { get }
}

nonisolated extension TextVectorizing {
    var cosineRange: ClosedRange<Double> { 0.55...0.92 }
}

// MARK: - Similarity

nonisolated enum LabelNormalizer {
    static let stopwords: Set<String> = [
        "a", "an", "the", "for", "to", "of", "and", "on", "my", "with", "in", "at", "some", "do", "doing", "work", "task",
    ]

    static func normalize(_ s: String) -> String {
        tokens(s).joined(separator: " ")
    }

    static func tokens(_ s: String) -> [String] {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let raw = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return raw.filter { !stopwords.contains($0) }.map(stem)
    }

    /// Deliberately crude suffix stripping: good enough to match "emails"/"email",
    /// "writing"/"write", "reviewed"/"review".
    static func stem(_ w: String) -> String {
        var base = w
        for suffix in ["ing", "ies", "es", "ed", "s"] where w.count > suffix.count + 2 && w.hasSuffix(suffix) {
            base = String(w.dropLast(suffix.count))
            if suffix == "ies" { base += "y" }
            break
        }
        // Drop a trailing "e" so "write"/"writing" and "note"/"notes" meet in the middle.
        if base.count > 3 && base.hasSuffix("e") { base.removeLast() }
        return base
    }
}

/// Fallback similarity: Jaccard overlap of normalised tokens.
nonisolated struct TokenOverlapSimilarity: LabelSimilarity {
    func similarity(_ a: String, _ b: String) -> Double {
        let ta = Set(LabelNormalizer.tokens(a)), tb = Set(LabelNormalizer.tokens(b))
        if ta.isEmpty || tb.isEmpty {
            return a.trimmingCharacters(in: .whitespaces).lowercased() == b.trimmingCharacters(in: .whitespaces).lowercased() ? 1 : 0
        }
        if ta == tb { return 1 }
        let inter = ta.intersection(tb).count
        guard inter > 0 else { return 0 }
        // Blend Jaccard with overlap coefficient so "email" vs "reply to emails" still matches.
        let jaccard = Double(inter) / Double(ta.union(tb).count)
        let overlap = Double(inter) / Double(min(ta.count, tb.count))
        return 0.5 * jaccard + 0.5 * overlap * 0.9
    }
}

/// Embedding-based similarity with a token-overlap fallback. Exact/near-exact token matches
/// always win; otherwise cosine similarity between text vectors, rescaled so that the
/// typical "unrelated" baseline of sentence embeddings maps to 0.
nonisolated struct EmbeddingLabelSimilarity: LabelSimilarity {
    let vectorizer: any TextVectorizing
    var fallback: any LabelSimilarity = TokenOverlapSimilarity()

    func similarity(_ a: String, _ b: String) -> Double {
        let lexical = fallback.similarity(a, b)
        if lexical >= 0.999 { return 1 }
        guard let va = vectorizer.vector(for: a), let vb = vectorizer.vector(for: b),
              let cos = Self.cosine(va, vb) else {
            return lexical
        }
        let range = vectorizer.cosineRange
        let scaled = min(1, max(0, (cos - range.lowerBound) / (range.upperBound - range.lowerBound)))
        return max(lexical, scaled)
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices {
            dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i]
        }
        guard na > 0, nb > 0 else { return nil }
        return dot / (na.squareRoot() * nb.squareRoot())
    }
}

// MARK: - Duration model

/// Similarity-weighted k-nearest-neighbours on log(actual / planned), shrunk toward a global
/// prior. With no data it predicts the plan; with a little data it leans on the user's
/// overall tendency; with lots of similar sessions it trusts those.
nonisolated struct KNNDurationModel: DurationPredicting {
    var similarity: any LabelSimilarity
    /// Pseudo-count of the prior. Larger = more data needed before similar sessions dominate.
    var shrinkage: Double = 2
    /// Below this, a past label is ignored for the label-specific estimate.
    var minimumSimilarity: Double = 0.35
    /// Half-life of a sample's weight, in days. Recent habits matter more.
    var halfLifeDays: Double = 45

    func predict(_ context: PredictionContext, history: [SessionSample]) -> DurationPrediction {
        let now = history.map(\.start).max() ?? Date()

        // Target: log ratio when a plan exists (scale-free), log minutes otherwise.
        func targets(_ s: SessionSample) -> (focus: Double, wall: Double)? {
            if context.plannedMinutes != nil {
                guard let p = s.plannedMinutes, p > 0 else { return nil }
                return (log(max(s.focusedMinutes, 0.5) / p), log(max(s.wallMinutes, 0.5) / p))
            } else {
                return (log(max(s.focusedMinutes, 0.5)), log(max(s.wallMinutes, 0.5)))
            }
        }

        // Global prior, itself shrunk toward "plan is accurate" (log ratio 0) when planned.
        var gF = 0.0, gW = 0.0, gN = 0.0
        for s in history {
            guard let t = targets(s) else { continue }
            gF += t.focus; gW += t.wall; gN += 1
        }
        let priorStrength = context.plannedMinutes == nil ? 0.0 : 1.0
        let neutral = context.plannedMinutes == nil ? log(25.0) : 0.0
        let priorF: Double, priorW: Double
        if gN + priorStrength > 0 {
            priorF = (gF + priorStrength * neutral) / (gN + priorStrength)
            priorW = (gW + priorStrength * neutral) / (gN + priorStrength)
        } else {
            priorF = neutral; priorW = neutral
        }

        // Similarity-weighted neighbours. Histories repeat the same few labels, so each
        // distinct label is compared with the query once, not once per session.
        var simByLabel: [String: Double] = [:]
        var wSum = 0.0, wF = 0.0, wW = 0.0, similar = 0
        for s in history {
            guard let t = targets(s) else { continue }
            let sim: Double
            if let cached = simByLabel[s.label] {
                sim = cached
            } else {
                sim = similarity.similarity(context.label, s.label)
                simByLabel[s.label] = sim
            }
            guard sim >= minimumSimilarity else { continue }
            similar += 1
            var w = sim * sim
            // Mild context boosts: same time of day, same weekday, same place.
            let dh = abs(s.hour - context.hour), circ = min(dh, 24 - dh)
            if circ <= 2 { w *= 1.2 }
            if s.weekday == context.weekday { w *= 1.1 }
            if let p = context.placeID, s.placeID == p { w *= 1.25 }
            if let c = context.categoryKey, s.categoryKey == c { w *= 1.2 }
            let ageDays = max(0, now.timeIntervalSince(s.start) / 86_400)
            w *= pow(0.5, ageDays / halfLifeDays)
            wSum += w; wF += w * t.focus; wW += w * t.wall
        }

        let estF = (wF + shrinkage * priorF) / (wSum + shrinkage)
        var estW = (wW + shrinkage * priorW) / (wSum + shrinkage)
        estW = max(estW, estF) // wall time can never be shorter than focused time

        let scale = context.plannedMinutes ?? 1
        return DurationPrediction(
            focusedMinutes: exp(estF) * scale,
            wallMinutes: exp(estW) * scale,
            confidence: wSum / (wSum + shrinkage),
            similarSessions: similar
        )
    }
}

// MARK: - Label suggestions

nonisolated struct LabelSuggestion: Sendable, Equatable, Identifiable {
    var label: String
    var score: Double
    /// Median planned minutes the user picked for this label, if any.
    var typicalPlannedMinutes: Double?
    var id: String { label }
}

nonisolated enum LabelSuggester {
    /// Ranks past labels by how often they happened around this hour, on this weekday and at
    /// this place, with recent sessions counting more.
    /// With `categoryKey`, only that category's sessions are considered.
    static func suggest(hour: Int, weekday: Int, placeID: UUID?, now: Date,
                        history: [SessionSample], categoryKey: String? = nil, limit: Int = 5) -> [LabelSuggestion] {
        struct Bucket { var display: String; var lastSeen: Date; var score: Double; var planned: [Double] }
        var buckets: [String: Bucket] = [:]
        for s in history {
            if let categoryKey, s.categoryKey != categoryKey { continue }
            let key = s.labelKey
            guard !key.isEmpty else { continue }
            let dh = Double(min(abs(s.hour - hour), 24 - abs(s.hour - hour)))
            var w = exp(-(dh * dh) / (2 * 2.0 * 2.0))
            w *= (s.weekday == weekday) ? 1.0 : 0.6
            if let placeID {
                w *= (s.placeID == placeID) ? 1.6 : 0.7
            }
            let ageDays = max(0, now.timeIntervalSince(s.start) / 86_400)
            w *= pow(0.5, ageDays / 21)
            var b = buckets[key] ?? Bucket(display: s.label, lastSeen: s.start, score: 0, planned: [])
            if s.start >= b.lastSeen { b.display = s.label; b.lastSeen = s.start }
            b.score += w
            if let p = s.plannedMinutes { b.planned.append(p) }
            buckets[key] = b
        }
        return buckets.values
            .filter { $0.score >= 0.15 }
            .sorted { $0.score == $1.score ? $0.display < $1.display : $0.score > $1.score }
            .prefix(limit)
            .map { LabelSuggestion(label: $0.display.trimmingCharacters(in: .whitespaces), score: $0.score, typicalPlannedMinutes: Stats.median($0.planned)) }
    }
}

// MARK: - Insights

nonisolated struct FocusWindow: Sendable, Equatable {
    var startHour: Int
    var endHour: Int
    var averageFocusedMinutes: Double
    var completionRate: Double
    var sessions: Int
}

nonisolated struct FocusInsights: Sendable, Equatable {
    var totalSessions: Int
    var totalFocusedMinutes: Double
    var totalPausedMinutes: Double
    /// Best 2-hour windows of the day, best first.
    var bestWindows: [FocusWindow]
    /// Median focused length of sessions the user saw through.
    var typicalCompletedMinutes: Double?
    /// Longest planned length the user completes at least 70% of the time.
    var sweetSpotPlannedMinutes: Double?
    /// Overall actual/planned ratio of focused time, for sessions with a plan.
    var plannedToActualRatio: Double?
    var currentStreakDays: Int
    var longestStreakDays: Int

    static func compute(from history: [SessionSample], now: Date, calendar: Calendar = .current) -> FocusInsights {
        InsightsAggregate.compute(from: history, now: now, calendar: calendar).insights
    }

    static func bucket(_ minutes: Double) -> Double {
        for b in [5.0, 10, 15, 20, 25, 30, 45, 50, 60, 90] where minutes <= b + 2 { return b }
        return 120
    }

    /// Current streak counts today or, if nothing yet today, up to yesterday: a streak
    /// isn't "lost" just because today's session hasn't happened yet.
    static func streaks(_ dates: [Date], now: Date, calendar: Calendar) -> (current: Int, longest: Int) {
        streaks(days: Set(dates.map { calendar.startOfDay(for: $0) }), now: now, calendar: calendar)
    }

    /// `days` are start-of-day dates.
    static func streaks(days daySet: Set<Date>, now: Date, calendar: Calendar) -> (current: Int, longest: Int) {
        let days = daySet.sorted()
        guard !days.isEmpty else { return (0, 0) }
        var longest = 1, run = 1
        for i in days.indices.dropFirst() {
            let gap = calendar.dateComponents([.day], from: days[i - 1], to: days[i]).day ?? 0
            run = gap == 1 ? run + 1 : 1
            longest = max(longest, run)
        }
        let today = calendar.startOfDay(for: now)
        var cursor = daySet.contains(today) ? today : calendar.date(byAdding: .day, value: -1, to: today)!
        var current = 0
        while daySet.contains(cursor) {
            current += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor)!
        }
        return (current, longest)
    }
}

nonisolated enum Stats {
    static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

// MARK: - Places

nonisolated struct PlacePoint: Sendable, Equatable {
    var id: UUID
    var latitude: Double
    var longitude: Double
    var visits: Int
    /// The user gave it a name ("Home", "Library"): it wins over unnamed places nearby.
    var isNamed: Bool = false
}

/// Matching a location reading to the user's places. Pure, so it's unit-tested.
nonisolated enum PlaceClusterer {
    /// A reading within this distance of a place's centre is at that place.
    static let radiusMeters = 150.0
    /// Readings less certain than this are ignored: they can't tell neighbouring places apart.
    static let maxAccuracyMeters = 200.0

    enum Assignment: Equatable {
        /// Matched an existing place; `updated` is its new running-mean centroid.
        case existing(PlacePoint)
        case new
    }

    static func isUsable(accuracy: Double) -> Bool {
        accuracy >= 0 && accuracy <= maxAccuracyMeters
    }

    /// The place a reading is at: of the places within `radius`, a named one wins over an
    /// unnamed one (the user said what this spot is), then the nearest wins.
    static func match(latitude: Double, longitude: Double, in places: [PlacePoint], radius: Double = radiusMeters) -> PlacePoint? {
        let within = places
            .map { ($0, distanceMeters(latitude, longitude, $0.latitude, $0.longitude)) }
            .filter { $0.1 <= radius }
        let pool = within.contains { $0.0.isNamed } ? within.filter { $0.0.isNamed } : within
        return pool.min { $0.1 < $1.1 }?.0
    }

    static func assign(latitude: Double, longitude: Double, to places: [PlacePoint], radius: Double = radiusMeters) -> Assignment {
        guard let place = match(latitude: latitude, longitude: longitude, in: places, radius: radius) else { return .new }
        var updated = place
        let n = Double(place.visits)
        // Running mean, capped so a long-visited place still drifts slowly toward new fixes.
        let weight = 1 / min(n + 1, 20)
        updated.latitude += (latitude - place.latitude) * weight
        updated.longitude += (longitude - place.longitude) * weight
        updated.visits += 1
        return .existing(updated)
    }

    /// Unnamed places that are really the same spot as `target` (centres within `radius`):
    /// once the user names a place, these fold into it.
    static func mergeable(into target: PlacePoint, from places: [PlacePoint], radius: Double = radiusMeters) -> [PlacePoint] {
        places.filter {
            !$0.isNamed && $0.id != target.id
                && distanceMeters(target.latitude, target.longitude, $0.latitude, $0.longitude) <= radius
        }
    }

    /// Haversine distance.
    static func distanceMeters(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = (lat2 - lat1) * .pi / 180, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(a.squareRoot(), (1 - a).squareRoot())
    }
}
