import Foundation
import NaturalLanguage
import Observation

/// On-device text vectors from Apple's built-in NaturalLanguage embeddings. Sentence
/// embedding first, averaged word vectors second; nil if neither exists for the language.
nonisolated final class NLTextVectorizer: TextVectorizing, @unchecked Sendable {
    private let sentence: NLEmbedding?
    private let word: NLEmbedding?
    private let lock = NSLock()
    private var cache: [String: [Double]] = [:]
    private var misses: Set<String> = []

    init(language: NLLanguage = NLTextVectorizer.preferredLanguage) {
        sentence = NLEmbedding.sentenceEmbedding(for: language) ?? NLEmbedding.sentenceEmbedding(for: .english)
        word = NLEmbedding.wordEmbedding(for: language) ?? NLEmbedding.wordEmbedding(for: .english)
    }

    static var preferredLanguage: NLLanguage {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return NLLanguage(rawValue: code)
    }

    /// Averaged word vectors sit much closer together than sentence vectors, so they need
    /// a lower "unrelated" floor. Calibrated on short task labels (e.g. "Answer emails" vs
    /// "Reply to messages" ≈ 0.64, "Gym" vs "Tax return" ≈ 0.11).
    var cosineRange: ClosedRange<Double> {
        sentence != nil ? 0.55...0.92 : 0.38...0.78
    }

    var kind: String {
        if sentence != nil { return "Sentence embeddings" }
        if word != nil { return "Word embeddings" }
        return "Word overlap (embeddings unavailable)"
    }

    func vector(for text: String) -> [Double]? {
        let key = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        if let hit = lock.withLock({ cache[key] }) { return hit }
        if lock.withLock({ misses.contains(key) }) { return nil }

        var v = sentence?.vector(for: key)
        if v == nil, let word {
            let words = key.split { !$0.isLetter }.map(String.init)
            let vectors = words.compactMap { word.vector(for: $0) }
            if let first = vectors.first {
                var sum = [Double](repeating: 0, count: first.count)
                for vec in vectors { for i in sum.indices { sum[i] += vec[i] } }
                v = sum.map { $0 / Double(vectors.count) }
            }
        }
        lock.withLock {
            if let v { cache[key] = v } else { misses.insert(key) }
        }
        return v
    }
}

/// App-facing wrapper around the pure learning core. Holds the user's focus history as
/// plain samples (a scalar projection, never the timelines), kept sorted by start and
/// updated incrementally as sessions are added, removed or arrive by sync.
@Observable
final class LearningService {
    /// Bumped on every change; views that ask questions depend on it.
    private(set) var revision = 0
    /// False until the history has been loaded once (it loads off the main thread at launch).
    private(set) var isLoaded = false

    /// All focus sessions, oldest first. Insights use all of it.
    @ObservationIgnored private(set) var history: [SessionSample] = []
    /// Predictions and suggestions look at the most recent sessions only: older ones
    /// carry almost no weight after recency decay, and this keeps each query bounded.
    @ObservationIgnored let learningWindow: Int

    @ObservationIgnored let vectorizer: any TextVectorizing
    @ObservationIgnored private(set) var model: any DurationPredicting
    @ObservationIgnored private let kind: String

    @ObservationIgnored private var predictionCache: [PredictionKey: DurationPrediction?] = [:]
    @ObservationIgnored private var insightsCache: [String: InsightsAggregate] = [:]

    private struct PredictionKey: Hashable {
        var label: String, planned: Double?, hour: Int, weekday: Int, place: UUID?, category: String?, revision: Int
    }

    init(vectorizer: (any TextVectorizing)? = nil, learningWindow: Int = 3000) {
        let v = vectorizer ?? NLTextVectorizer()
        self.vectorizer = v
        self.learningWindow = learningWindow
        kind = (v as? NLTextVectorizer)?.kind ?? "Custom"
        model = KNNDurationModel(similarity: EmbeddingLabelSimilarity(vectorizer: v))
    }

    var similarityDescription: String { kind }

    /// Focus sessions learned from (all of them; the window only bounds per-query work).
    var sampleCount: Int {
        _ = revision
        return history.count
    }

    /// The recent slice used for predictions and suggestions.
    var samples: ArraySlice<SessionSample> {
        _ = revision
        return history.suffix(learningWindow)
    }

    // MARK: Updates

    func replaceAll(_ samples: [SessionSample]) {
        history = samples.sorted { $0.start < $1.start }
        isLoaded = true
        changed()
    }

    func insert(_ sample: SessionSample) {
        if let id = sample.id, history.contains(where: { $0.id == id }) { return }
        // Almost always the newest: append; otherwise binary-search the slot.
        if let last = history.last, sample.start < last.start {
            var lo = 0, hi = history.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if history[mid].start <= sample.start { lo = mid + 1 } else { hi = mid }
            }
            history.insert(sample, at: lo)
        } else {
            history.append(sample)
        }
        changed()
    }

    func remove(id: UUID) {
        guard let i = history.lastIndex(where: { $0.id == id }) else { return }
        history.remove(at: i)
        changed()
    }

    private func changed() {
        revision += 1
        predictionCache.removeAll(keepingCapacity: true)
        insightsCache.removeAll()
    }

    // MARK: Questions

    func prediction(label: String, plannedMinutes: Double?, at date: Date = .now, placeID: UUID? = nil, categoryKey: String? = nil) -> DurationPrediction? {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let window = samples
        guard !trimmed.isEmpty, window.count >= 3 else { return nil }
        let ctx = PredictionContext(label: trimmed, plannedMinutes: plannedMinutes, date: date, placeID: placeID, categoryKey: categoryKey)
        let key = PredictionKey(label: trimmed, planned: plannedMinutes, hour: ctx.hour, weekday: ctx.weekday, place: placeID, category: categoryKey, revision: revision)
        if let cached = predictionCache[key] { return cached }
        let p = model.predict(ctx, history: Array(window))
        let result = p.isWorthShowing(plannedMinutes: plannedMinutes) ? p : nil
        if predictionCache.count > 64 { predictionCache.removeAll(keepingCapacity: true) }
        predictionCache[key] = result
        return result
    }

    func suggestions(at date: Date = .now, placeID: UUID? = nil, categoryKey: String? = nil, limit: Int = 6) -> [LabelSuggestion] {
        let cal = Calendar.current
        return LabelSuggester.suggest(
            hour: cal.component(.hour, from: date),
            weekday: cal.component(.weekday, from: date),
            placeID: placeID,
            now: date,
            history: Array(samples),
            categoryKey: categoryKey,
            limit: limit
        )
    }

    /// Cached (per category filter) until the history changes or the day rolls over.
    /// `categoryKey` nil = all sessions; "" = uncategorised only.
    func aggregate(now: Date = .now, categoryKey: String? = nil) -> InsightsAggregate {
        _ = revision
        let cacheKey = categoryKey.map { "c:" + $0 } ?? "all"
        if let cached = insightsCache[cacheKey], Calendar.current.isDate(cached.day, inSameDayAs: now) { return cached }
        let source = categoryKey.map { key in history.filter { ($0.categoryKey ?? "") == key } } ?? history
        let fresh = InsightsAggregate.compute(from: source, now: now)
        insightsCache[cacheKey] = fresh
        return fresh
    }

    func insights(now: Date = .now) -> FocusInsights {
        aggregate(now: now).insights
    }
}
