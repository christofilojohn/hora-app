import Foundation
import Testing
@testable import Hora

private let base = Date(timeIntervalSince1970: 1_800_000_000)
private var utc: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}

private func sample(_ label: String, planned: Double?, focused: Double, wall: Double? = nil,
                    daysAgo: Double = 1, hour: Int = 10, place: UUID? = nil) -> SessionSample {
    let day = utc.startOfDay(for: base.addingTimeInterval(-daysAgo * 86_400))
    let start = utc.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
    return SessionSample(label: label, plannedMinutes: planned, focusedMinutes: focused,
                         wallMinutes: wall ?? focused * 1.2, start: start, calendar: utc, placeID: place)
}

private func context(_ label: String, planned: Double?, hour: Int = 10, place: UUID? = nil) -> PredictionContext {
    let start = utc.date(bySettingHour: hour, minute: 0, second: 0, of: utc.startOfDay(for: base))!
    return PredictionContext(label: label, plannedMinutes: planned, date: start, calendar: utc, placeID: place)
}

/// A vectorizer that knows nothing — forces the token-overlap fallback.
nonisolated struct NoVectors: TextVectorizing {
    func vector(for text: String) -> [Double]? { nil }
}

/// A toy embedding: texts about mail land together, texts about writing land together.
nonisolated struct ToyVectors: TextVectorizing {
    func vector(for text: String) -> [Double]? {
        let t = text.lowercased()
        let mail = ["email", "inbox", "mail", "correspondence"].contains { t.contains($0) } ? 1.0 : 0.0
        let write = ["write", "draft", "essay", "thesis"].contains { t.contains($0) } ? 1.0 : 0.0
        return [mail, write, 0.15]
    }
}

@Suite("Label similarity")
struct SimilarityTests {
    @Test func tokenOverlapMatchesVariants() {
        let sim = TokenOverlapSimilarity()
        #expect(sim.similarity("Answer emails", "answer emails") == 1)
        #expect(sim.similarity("Answer emails", "Reply to email") > 0.3)
        #expect(sim.similarity("Writing the thesis", "write thesis") == 1)
        #expect(sim.similarity("Answer emails", "Tidy the flat") == 0)
        #expect(sim.similarity("Café", "cafe") == 1)
    }

    @Test func embeddingSimilarityFallsBackToTokensWhenVectorsUnavailable() {
        let embedding = EmbeddingLabelSimilarity(vectorizer: NoVectors())
        let tokens = TokenOverlapSimilarity()
        for (a, b) in [("Answer emails", "reply to email"), ("Inbox", "Answer emails"), ("Read paper", "read papers"), ("Gym", "Tax return")] {
            #expect(embedding.similarity(a, b) == tokens.similarity(a, b))
        }
    }

    @Test func embeddingSimilarityFindsMatchesWithNoSharedWords() {
        let embedding = EmbeddingLabelSimilarity(vectorizer: ToyVectors())
        #expect(TokenOverlapSimilarity().similarity("Inbox zero", "Answer emails") == 0)
        #expect(embedding.similarity("Inbox zero", "Answer emails") > 0.8)
        #expect(embedding.similarity("Inbox zero", "Draft essay") < 0.1)
    }

    @Test func realNaturalLanguageVectorizerDoesNotCrashAndIsSymmetric() {
        let sim = EmbeddingLabelSimilarity(vectorizer: NLTextVectorizer())
        let ab = sim.similarity("Answer emails", "Reply to messages")
        let ba = sim.similarity("Reply to messages", "Answer emails")
        #expect(abs(ab - ba) < 1e-9)
        #expect((0...1).contains(ab))
        #expect(sim.similarity("Write report", "Write report") == 1)
    }
}

@Suite("Duration prediction")
struct PredictionTests {
    let model = KNNDurationModel(similarity: TokenOverlapSimilarity())

    @Test func withNoHistoryPredictsThePlan() {
        let p = model.predict(context("Write report", planned: 25), history: [])
        #expect(abs(p.focusedMinutes - 25) < 1e-9)
        #expect(p.confidence == 0)
        #expect(p.similarSessions == 0)
        #expect(!p.isWorthShowing(plannedMinutes: 25))
    }

    @Test func predictionImprovesWithMoreData() {
        // The user's reports really take 1.6× the plan, 25 → 40 min focused.
        let truth = 40.0
        func history(_ n: Int) -> [SessionSample] {
            (0..<n).map { i in sample("Write report", planned: 25, focused: truth * (i % 2 == 0 ? 0.95 : 1.05), daysAgo: Double(i + 1)) }
        }
        let errors = [1, 3, 10].map { n in abs(model.predict(context("Write the report", planned: 25), history: history(n)).focusedMinutes - truth) }
        let confidences = [1, 3, 10].map { n in model.predict(context("Write the report", planned: 25), history: history(n)).confidence }

        #expect(errors[0] > errors[1])
        #expect(errors[1] > errors[2])
        #expect(errors[2] < 3)
        #expect(confidences[0] < confidences[1] && confidences[1] < confidences[2])

        let p = model.predict(context("Write the report", planned: 25), history: history(10))
        #expect(p.isWorthShowing(plannedMinutes: 25))
        #expect(p.wallMinutes >= p.focusedMinutes)
    }

    @Test func sparseDataFallsBackToGlobalTendency() {
        // No similar labels, but the user generally runs 1.5× over.
        let history = [
            sample("Tidy flat", planned: 10, focused: 15),
            sample("Gym", planned: 40, focused: 60),
            sample("Tax return", planned: 20, focused: 30),
            sample("Call mum", planned: 10, focused: 15),
        ]
        let p = model.predict(context("Learn guitar", planned: 20), history: history)
        #expect(p.similarSessions == 0)
        #expect(p.confidence == 0)
        // Shrunk toward the global 1.5× ratio (with a pull toward "plan is right").
        #expect(p.focusedMinutes > 20 * 1.3 && p.focusedMinutes < 20 * 1.5)
        // Not enough evidence to show the user a specific claim.
        #expect(!p.isWorthShowing(plannedMinutes: 20))
    }

    @Test func similarLabelsDominateDissimilarOnes() {
        var history: [SessionSample] = []
        for i in 0..<8 {
            history.append(sample("Answer emails", planned: 15, focused: 30, daysAgo: Double(i + 1)))
            history.append(sample("Write report", planned: 25, focused: 25, daysAgo: Double(i + 1)))
        }
        let mail = model.predict(context("Answer my emails", planned: 15), history: history)
        let report = model.predict(context("Report writing", planned: 25), history: history)
        #expect(mail.focusedMinutes > 25)          // ~2× plan
        #expect(abs(report.focusedMinutes - 25) < 3) // ~1× plan
    }

    @Test func embeddingModelUsesSemanticNeighbours() {
        let semantic = KNNDurationModel(similarity: EmbeddingLabelSimilarity(vectorizer: ToyVectors()))
        let history = (0..<6).map { i in sample("Answer emails", planned: 15, focused: 30, daysAgo: Double(i + 1)) }
        let withEmbedding = semantic.predict(context("Inbox zero", planned: 15), history: history)
        let withTokens = model.predict(context("Inbox zero", planned: 15), history: history)
        #expect(withEmbedding.similarSessions == 6)
        #expect(withTokens.similarSessions == 0)
        #expect(withEmbedding.focusedMinutes > withTokens.focusedMinutes)
    }

    @Test func openEndedPredictionsUseAbsoluteMinutes() {
        let history = (0..<6).map { i in sample("Plan the week", planned: nil, focused: 20, daysAgo: Double(i + 1)) }
        let p = model.predict(context("Plan week", planned: nil), history: history)
        #expect(abs(p.focusedMinutes - 20) < 3)
        #expect(p.similarSessions == 6)
    }

    @Test func placeContextNudgesTheEstimate() {
        let library = UUID(), home = UUID()
        var history: [SessionSample] = []
        for i in 0..<6 {
            history.append(sample("Study", planned: 30, focused: 30, daysAgo: Double(i + 1), place: library))
            history.append(sample("Study", planned: 30, focused: 50, daysAgo: Double(i + 1), place: home))
        }
        let atLibrary = model.predict(context("Study", planned: 30, place: library), history: history)
        let atHome = model.predict(context("Study", planned: 30, place: home), history: history)
        #expect(atLibrary.focusedMinutes < atHome.focusedMinutes)
    }
}

@Suite("Suggestions and insights")
struct InsightTests {
    @Test func suggestsLabelsForTheTimeOfDay() {
        var history: [SessionSample] = []
        for d in 1...10 {
            history.append(sample("Write thesis", planned: 25, focused: 30, daysAgo: Double(d), hour: 9))
            history.append(sample("Spanish practice", planned: 15, focused: 15, daysAgo: Double(d), hour: 20))
        }
        let morning = LabelSuggester.suggest(hour: 9, weekday: 3, placeID: nil, now: base, history: history)
        let evening = LabelSuggester.suggest(hour: 20, weekday: 3, placeID: nil, now: base, history: history)
        #expect(morning.first?.label == "Write thesis")
        #expect(evening.first?.label == "Spanish practice")
        #expect(morning.first?.typicalPlannedMinutes == 25)
        #expect(LabelSuggester.suggest(hour: 9, weekday: 3, placeID: nil, now: base, history: []).isEmpty)
    }

    @Test func suggestionsMergeLabelVariants() {
        let history = [
            sample("Answer emails", planned: 15, focused: 15, daysAgo: 2),
            sample("answer email", planned: 15, focused: 15, daysAgo: 1),
        ]
        let s = LabelSuggester.suggest(hour: 10, weekday: 3, placeID: nil, now: base, history: history)
        #expect(s.count == 1)
        #expect(s.first?.label == "answer email") // most recent spelling wins
    }

    @Test func insightsFindBestWindowAndSweetSpot() {
        var history: [SessionSample] = []
        for d in 1...6 {
            history.append(sample("Deep", planned: 25, focused: 45, daysAgo: Double(d), hour: 9))     // long + completed
            history.append(sample("Admin", planned: 50, focused: 20, daysAgo: Double(d), hour: 15))   // abandoned
        }
        let i = FocusInsights.compute(from: history, now: base, calendar: utc)
        #expect(i.bestWindows.first?.startHour == 8)
        #expect(i.sweetSpotPlannedMinutes == 25)
        #expect(i.typicalCompletedMinutes == 45)
        #expect(i.totalSessions == 12)
        #expect(i.currentStreakDays == 6)
    }

    @Test func streaksAllowTodayToBeEmpty() {
        let days = [1.0, 2, 3, 5, 6].map { base.addingTimeInterval(-$0 * 86_400) }
        let (current, longest) = FocusInsights.streaks(days, now: base, calendar: utc)
        #expect(current == 3)
        #expect(longest == 3)
        #expect(FocusInsights.streaks([], now: base, calendar: utc) == (0, 0))
    }
}

@Suite("Place clustering")
struct PlaceTests {
    @Test func nearbyFixJoinsExistingPlaceFarFixMakesNew() {
        let home = PlacePoint(id: UUID(), latitude: 52.5200, longitude: 13.4050, visits: 3)
        // ~100 m north.
        if case .existing(let updated) = PlaceClusterer.assign(latitude: 52.5209, longitude: 13.4050, to: [home]) {
            #expect(updated.id == home.id)
            #expect(updated.visits == 4)
            #expect(updated.latitude > home.latitude && updated.latitude < 52.5209)
        } else {
            Issue.record("Expected to join the existing place")
        }
        // ~1 km away.
        #expect(PlaceClusterer.assign(latitude: 52.5290, longitude: 13.4050, to: [home]) == .new)
        #expect(PlaceClusterer.assign(latitude: 0, longitude: 0, to: []) == .new)
    }

    @Test func haversineIsSane() {
        let d = PlaceClusterer.distanceMeters(52.5200, 13.4050, 52.5200 + 1.0 / 111.0, 13.4050)
        #expect(abs(d - 1000) < 15)
    }
}
