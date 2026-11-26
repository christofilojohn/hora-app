import Foundation
import SwiftData
import Testing
@testable import Hora

@Suite("App model persistence")
struct AppModelTests {
    private func makeModel() throws -> (AppModel, ManualTimeSource) {
        let clock = ManualTimeSource()
        return (TestSupport.model(clock: clock), clock)
    }

    @Test func finishingArchivesOnceAndFeedsLearning() throws {
        let (model, clock) = try makeModel()
        model.autoSaveToCalendar = false
        model.startSession(label: "Write intro", minutes: 25, hueIndex: 1, symbol: "pencil")
        clock.advance(30 * 60)
        model.finishActiveSession()

        let records = try model.context.fetch(FetchDescriptor<FocusSessionRecord>())
        #expect(records.count == 1)
        #expect(records[0].focusedSeconds == 1800)
        #expect(records[0].overtimeSeconds == 300)
        #expect(model.learning.samples.count == 1)
        #expect(model.summary?.id == records[0].id)
        #expect(!model.controller.hasActiveSession)

        // Archiving the same state again must not duplicate it.
        if let s = records[0].state { model.archive(s) }
        #expect(try model.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 1)
    }

    @Test func exportProducesReadableJSON() throws {
        let (model, clock) = try makeModel()
        model.autoSaveToCalendar = false
        model.startSession(label: "Read", minutes: nil, hueIndex: 0, symbol: "book")
        clock.advance(600)
        model.controller.addNote("Buy milk")
        model.finishActiveSession()

        let url = try model.exportHistory()
        let export = try JSONDecoder.hora.decode(HistoryExport.self, from: Data(contentsOf: url))
        #expect(export.sessions.count == 1)
        #expect(export.sessions[0].state.label == "Read")
        #expect(export.sessions[0].state.notes.map(\.text) == ["Buy milk"])
    }

    @Test func deleteAllDataClearsSessionsAndPlaces() throws {
        let (model, clock) = try makeModel()
        model.autoSaveToCalendar = false
        model.context.insert(Place(latitude: 1, longitude: 2, name: "Home"))
        model.startSession(label: "A", minutes: 5, hueIndex: 0, symbol: "timer")
        clock.advance(60)
        model.finishActiveSession()
        model.startSession(label: "B", minutes: 5, hueIndex: 0, symbol: "timer")

        model.deleteAllData()
        #expect(try model.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 0)
        #expect(try model.context.fetchCount(FetchDescriptor<Place>()) == 0)
        #expect(model.controller.state == nil)
        #expect(model.learning.samples.isEmpty)
    }
}
