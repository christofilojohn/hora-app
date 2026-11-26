import Foundation
import SwiftData
import Testing
@testable import Hora

/// Times the hot paths over 5,000 synthetic sessions in an on-disk store and prints them
/// (look for "PERF" in the test log). Generous upper bounds catch regressions without
/// making the suite flaky on a slow machine.
@Suite("Performance (5,000 sessions)", .serialized)
struct PerformanceTests {
    static let labels = ["Write thesis chapter", "Answer emails", "Spanish practice", "Code review", "Read paper",
                         "Tidy the flat", "Plan the week", "Gym", "Tax return", "Call mum", "Draft blog post", "Review PR"]

    /// Same generator (and seed) as the measurement taken before the refactor.
    static func makeStates(_ n: Int) -> [SessionState] {
        var rng = SeededGenerator(seed: 7)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var out: [SessionState] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let start = base.addingTimeInterval(-Double(n - i) * 3 * 3600)
            let label = labels[Int.random(in: 0..<labels.count, using: &rng)] + (i % 7 == 0 ? " \(i % 50)" : "")
            var s = SessionState.start(label: label, plannedDuration: [nil, 900, 1500, 3000].randomElement(using: &rng)!, at: start)
            var t = start
            for _ in 0..<Int.random(in: 0...3, using: &rng) {
                t += Double.random(in: 300...900, using: &rng)
                s.pause(at: t); s.setPauseReason(PauseReason.allCases.randomElement(using: &rng))
                t += Double.random(in: 60...300, using: &rng)
                s.resume(at: t)
                s.split(at: t + 10, nextName: "part")
            }
            t += Double.random(in: 300...1200, using: &rng)
            s.addNote("note \(i)", at: t)
            s.finish(at: t)
            out.append(s)
        }
        return out
    }

    static func ms(_ body: () -> Void) -> Double {
        let d = ContinuousClock().measure(body)
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @Test func hotPathsStayFast() async throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("perf.store")
        let setup = HoraStore.open(syncRequested: false, url: url)
        let ctx = setup.container.mainContext
        for s in Self.makeStates(5000) { ctx.insert(FocusSessionRecord(state: s)) }
        try ctx.save()
        let model = AppModel(container: setup.container, controller: SessionController(store: InMemoryActiveSessionStore()),
                             defaults: TestSupport.freshDefaults(), widgetSnapshotURL: nil, liveActivitiesEnabled: false,
                             loadHistoryInBackground: false, launchArguments: ["-skipIntro"])

        var samples: [SessionSample] = []
        let fetchAndMap = Self.ms { samples = ((try? ctx.fetch(FocusSessionRecord.sampleProjection)) ?? []).map(\.sample) }
        let aggregate = Self.ms { _ = InsightsAggregate.compute(from: samples, now: .now) }
        print(String(format: "PERF-PARTS fetchAndMap=%.1fms aggregate=%.1fms", fetchAndMap, aggregate))
        let refresh = Self.ms { model.refreshLearning() }
        // Launch / sync path: fetch on a background context; main-actor time is what's left.
        let clock = ContinuousClock()
        let bgStart = clock.now
        await model.refreshLearningInBackground()
        let backgroundTotal = (clock.now - bgStart)
        let backgroundMs = Double(backgroundTotal.components.seconds) * 1000 + Double(backgroundTotal.components.attoseconds) / 1e15
        let applyOnMain = Self.ms { model.learning.replaceAll(model.learning.history); _ = model.learning.aggregate() }
        print(String(format: "PERF-BG rebuildTotal=%.1fms mainActorApply=%.1fms", backgroundMs, applyOnMain))
        let insightsWarm = Self.ms { _ = model.learning.aggregate() }
        let recents = Self.ms {
            let records = (try? ctx.fetch(FocusSessionRecord.recentDescriptor)) ?? []
            var seen = Set<String>(); var n = 0
            for r in records where seen.insert(r.labelKey).inserted { n += 1; if n == 5 { break } }
        }
        let predictCold = Self.ms { _ = model.learning.prediction(label: "Write the thesis intro", plannedMinutes: 25) }
        let predictWarm = Self.ms { _ = model.learning.prediction(label: "Write the thesis intro", plannedMinutes: 25) }
        let predictNewLabel = Self.ms { _ = model.learning.prediction(label: "Write the thesis intr", plannedMinutes: 25) }
        let next = SessionState.start(label: "Answer emails", plannedDuration: 900, at: .now)
        var finished = next; finished.finish(at: Date.now.addingTimeInterval(1000))
        let archiveOne = Self.ms { model.archive(finished) }

        print(String(format: "PERF-NEW refreshOnMain=%.1fms insightsCached=%.3fms recents=%.1fms predictCold=%.1fms predictWarm=%.3fms predictNewLabel=%.1fms archiveOne=%.1fms",
                     refresh, insightsWarm, recents, predictCold, predictWarm, predictNewLabel, archiveOne))
        #expect(model.learning.sampleCount == 5001)
        #expect(refresh < 2000)
        #expect(aggregate < 1000)
        #expect(predictNewLabel < 1000)
    }
}
