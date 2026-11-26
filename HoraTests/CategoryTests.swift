import Foundation
import SwiftData
import Testing
@testable import Hora

@Suite("Categories and quick starts", .serialized)
struct CategoryTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func v1StoreGetsCategoriesFromColours() throws {
        let bundle = Bundle(for: CategoryFixtureLocator.self)
        let src = try #require(bundle.url(forResource: "v1-default", withExtension: "store"))
        let url = try TestSupport.tempDirectory().appendingPathComponent("default.store")
        try FileManager.default.copyItem(at: src, to: url)
        let setup = HoraStore.open(syncRequested: false, url: url)
        let ctx = setup.container.mainContext

        let categories = try ctx.fetch(FetchDescriptor<Hora.Category>(sortBy: [SortDescriptor(\.sortOrder)]))
        #expect(categories.map(\.name) == ["Work", "Study", "Personal", "Free time"])
        let records = try ctx.fetch(FetchDescriptor<FocusSessionRecord>())
        #expect(records.count == 57, "no session lost")
        for r in records {
            if let starter = Hora.Category.starters.first(where: { $0.hue == r.hueIndex }) {
                #expect(r.categoryID == starter.id)
                #expect(r.categoryName == starter.name)
            } else {
                #expect(r.categoryID == nil, "colours without a category stay uncategorised")
            }
        }
        #expect(records.contains { $0.categoryID != nil })
        #expect(records.contains { $0.categoryID == nil })
        for p in try ctx.fetch(FetchDescriptor<TimerPreset>()) {
            #expect(p.categoryID == Hora.Category.starterID(forHue: p.hueIndex))
        }
    }

    @Test func startersSeedOnceAndMergeAcrossDevices() throws {
        let a = TestSupport.model()
        let b = TestSupport.model()
        #expect(try a.context.fetchCount(FetchDescriptor<Hora.Category>()) == 4)
        for c in try b.context.fetch(FetchDescriptor<Hora.Category>()) {
            let copy = Hora.Category(id: c.id, name: c.name, hueIndex: c.hueIndex, symbol: c.symbol, sortOrder: c.sortOrder, createdAt: c.createdAt)
            a.context.insert(copy)
        }
        try a.context.save()
        #expect(try StoreMaintenance.dedupe(a.context).categories == 4)
        #expect(try a.context.fetchCount(FetchDescriptor<Hora.Category>()) == 4)
    }

    @Test func deletingACategoryKeepsItsSessions() throws {
        let clock = ManualTimeSource(t0)
        let model = TestSupport.model(clock: clock)
        let work = try #require(model.category(id: Hora.Category.starters[0].id))
        model.startSession(label: "Inbox", minutes: 15, hueIndex: 9, symbol: "envelope", categoryID: work.id)
        #expect(model.controller.state?.hueIndex == work.hueIndex, "the category sets the colour")
        clock.advance(900)
        model.finishActiveSession()
        model.quickStarts.add(QuickStartEntry(minutes: 10, hueIndex: work.hueIndex, categoryID: work.id))
        let preset = TimerPreset(label: "Mail", minutes: 10, hueIndex: 1, symbol: "envelope")
        preset.categoryID = work.id
        model.context.insert(preset)

        model.deleteCategory(work)
        let record = try #require(try model.context.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(record.categoryName == "Work", "history stays readable")
        #expect(record.categoryID == Hora.Category.starters[0].id)
        #expect(preset.categoryID == nil)
        #expect(model.quickStarts.entries.allSatisfy { $0.categoryID != work.id })
        #expect(model.learning.sampleCount == 1)
    }

    @Test func recategorisingSessionsAndTheRunningOne() throws {
        let clock = ManualTimeSource(t0)
        let model = TestSupport.model(clock: clock)
        let study = try #require(model.category(id: Hora.Category.starters[1].id))
        let free = try #require(model.category(id: Hora.Category.starters[3].id))
        model.startSession(label: "Read", minutes: 25, hueIndex: 0, symbol: "book")
        model.setCategoryForActiveSession(study)
        #expect(model.controller.state?.categoryID == study.id)
        #expect(model.controller.state?.hueIndex == study.hueIndex)
        clock.advance(600)
        model.finishActiveSession()
        let record = try #require(try model.context.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(record.categoryName == "Study")
        model.setCategory(free, for: record)
        #expect(record.categoryName == "Free time")
        #expect(record.state?.categoryID == free.id)
        #expect(model.learning.history.first?.categoryKey == free.id.uuidString)
    }

    @Test func quickStartListRules() {
        var list = QuickStartList.defaults
        #expect(list.entries.map(\.minutes) == [5, 15, 25, 50, nil])
        list.move(fromOffsets: IndexSet(integer: 4), toOffset: 0)
        #expect(list.entries.map(\.minutes) == [nil, 5, 15, 25, 50])
        list.move(fromOffsets: IndexSet(integer: 0), toOffset: 5)
        #expect(list.entries.map(\.minutes) == [5, 15, 25, 50, nil])
        for m in 1...10 { list.add(QuickStartEntry(minutes: m, hueIndex: 0)) }
        #expect(list.entries.count == QuickStartList.limit)
        #expect(!list.canAdd)
        list.remove(atOffsets: IndexSet([0, 1]))
        #expect(list.entries.first?.minutes == 25)
        list.reset()
        #expect(list == .defaults)
    }

    @Test func quickStartsPersistAsOneValue() {
        let defaults = TestSupport.freshDefaults()
        let a = TestSupport.model(defaults: defaults)
        a.quickStarts.add(QuickStartEntry(minutes: 90, hueIndex: 2, label: "Deep"))
        let b = TestSupport.model(defaults: defaults)
        #expect(b.quickStarts.entries.last?.label == "Deep")
        #expect(b.quickStarts.entries.count == 6)
    }

    @Test func perCategoryAggregationAndFilter() {
        let work = UUID().uuidString, free = UUID().uuidString
        let samples = (0..<9).map { i in
            SessionSample(label: "x\(i)", plannedMinutes: 10, focusedMinutes: Double(10 + i), wallMinutes: 30,
                          start: t0.addingTimeInterval(Double(i) * 3600), categoryKey: [work, free, nil][i % 3])
        }
        let a = InsightsAggregate.compute(from: samples, now: t0)
        #expect(a.minutesByCategory[work] == 39.0)
        #expect(a.minutesByCategory[free] == 42.0)
        #expect(a.minutesByCategory[""] == 45.0)
        let learning = LearningService(vectorizer: NoVectors())
        learning.replaceAll(samples)
        #expect(learning.aggregate(now: t0, categoryKey: work).insights.totalSessions == 3)
        #expect(learning.aggregate(now: t0, categoryKey: "").insights.totalFocusedMinutes == 45)
        #expect(learning.aggregate(now: t0).insights.totalSessions == 9)
    }

    @Test func categoryIsALearningFeature() {
        let work = "W", free = "F"
        var history: [SessionSample] = []
        for i in 0..<6 {
            history.append(SessionSample(label: "Write", plannedMinutes: 30, focusedMinutes: 60, wallMinutes: 60,
                                         start: t0.addingTimeInterval(Double(-i) * 86_400), categoryKey: work))
            history.append(SessionSample(label: "Write", plannedMinutes: 30, focusedMinutes: 20, wallMinutes: 20,
                                         start: t0.addingTimeInterval(Double(-i) * 86_400 - 3600), categoryKey: free))
        }
        let model = KNNDurationModel(similarity: TokenOverlapSimilarity())
        let asWork = model.predict(PredictionContext(label: "Write", plannedMinutes: 30, date: t0, categoryKey: work), history: history)
        let asFree = model.predict(PredictionContext(label: "Write", plannedMinutes: 30, date: t0, categoryKey: free), history: history)
        #expect(asWork.focusedMinutes > asFree.focusedMinutes)

        let suggestions = LabelSuggester.suggest(hour: 10, weekday: 2, placeID: nil, now: t0, history: [
            SessionSample(label: "Gym", plannedMinutes: 30, focusedMinutes: 30, wallMinutes: 30, start: t0, categoryKey: free),
            SessionSample(label: "Report", plannedMinutes: 30, focusedMinutes: 30, wallMinutes: 30, start: t0, categoryKey: work),
        ], categoryKey: work)
        #expect(suggestions.map(\.label) == ["Report"])
    }
}

private final class CategoryFixtureLocator {}
