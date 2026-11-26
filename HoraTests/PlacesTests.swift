import Foundation
import SwiftData
import Testing
@testable import Hora

/// Places: matching, merging, and the add/rename/delete flow against a scripted location.
@Suite("Places")
struct PlacesTests {
    // Two spots ~1.1 km apart.
    let library = LocationFix(latitude: 52.5180, longitude: 13.3930, accuracy: 20)
    let home = LocationFix(latitude: 52.5280, longitude: 13.3930, accuracy: 20)
    /// ~60 m north of `library`.
    var nearLibrary: LocationFix { LocationFix(latitude: 52.51854, longitude: 13.3930, accuracy: 30) }

    private func model(_ provider: SimulatedLocationProvider) -> AppModel {
        let m = TestSupport.model(location: LocationService(provider: provider))
        m.autoSaveToCalendar = false
        return m
    }

    private func places(_ m: AppModel) throws -> [Place] {
        try m.context.fetch(FetchDescriptor<Place>())
    }

    // MARK: Pure matching

    @Test func namedPlaceWinsOverNearerUnnamedOne() {
        let named = PlacePoint(id: UUID(), latitude: 52.5180, longitude: 13.3930, visits: 1, isNamed: true)
        // ~45 m from the reading, unnamed; the named one is ~110 m away.
        let unnamed = PlacePoint(id: UUID(), latitude: 52.5194, longitude: 13.3930, visits: 9)
        let match = PlaceClusterer.match(latitude: 52.51898, longitude: 13.3930, in: [unnamed, named])
        #expect(match?.id == named.id)
    }

    @Test func nearestWinsAmongEquals() {
        let a = PlacePoint(id: UUID(), latitude: 52.5180, longitude: 13.3930, visits: 1, isNamed: true)
        let b = PlacePoint(id: UUID(), latitude: 52.5190, longitude: 13.3930, visits: 1, isNamed: true)
        #expect(PlaceClusterer.match(latitude: 52.5188, longitude: 13.3930, in: [a, b])?.id == b.id)
        #expect(PlaceClusterer.match(latitude: 52.5300, longitude: 13.3930, in: [a, b]) == nil, "outside every radius")
    }

    @Test func accuracyFilter() {
        #expect(PlaceClusterer.isUsable(accuracy: 65))
        #expect(PlaceClusterer.isUsable(accuracy: 200))
        #expect(!PlaceClusterer.isUsable(accuracy: 1500), "Precise Location off / cell-tower fix")
        #expect(!PlaceClusterer.isUsable(accuracy: -1), "invalid")
    }

    @Test func onlyUnnamedPlacesAtTheSameSpotMerge() {
        let target = PlacePoint(id: UUID(), latitude: 52.5180, longitude: 13.3930, visits: 1, isNamed: true)
        let sameSpot = PlacePoint(id: UUID(), latitude: 52.5185, longitude: 13.3930, visits: 4)
        let namedNeighbour = PlacePoint(id: UUID(), latitude: 52.5183, longitude: 13.3930, visits: 2, isNamed: true)
        let farAway = PlacePoint(id: UUID(), latitude: 52.5280, longitude: 13.3930, visits: 2)
        let merged = PlaceClusterer.mergeable(into: target, from: [target, sameSpot, namedNeighbour, farAway])
        #expect(merged.map(\.id) == [sameSpot.id])
    }

    // MARK: Location service

    @Test func readingStates() async {
        let notAsked = LocationService(provider: SimulatedLocationProvider(access: .notDetermined, fix: library))
        #expect(await notAsked.reading(askIfNeeded: false) == .failure(.notDetermined), "never prompts by itself")
        #expect(await notAsked.reading(askIfNeeded: true) == .success(library), "asks, then reads")
        #expect(notAsked.access == .allowed)

        let refuses = SimulatedLocationProvider(access: .notDetermined, fix: library, grantOnRequest: .denied)
        #expect(await LocationService(provider: refuses).reading(askIfNeeded: true) == .failure(.denied))
        #expect(refuses.fixRequests == 0)

        #expect(await LocationService(provider: SimulatedLocationProvider(access: .restricted)).reading(askIfNeeded: true) == .failure(.restricted))
        #expect(await LocationService(provider: SimulatedLocationProvider(access: .approximateOnly, fix: library)).reading(askIfNeeded: true) == .failure(.approximateOnly))
        #expect(await LocationService(provider: SimulatedLocationProvider(access: .allowed, fix: nil)).reading(askIfNeeded: true) == .failure(.unavailable))
        let coarse = LocationFix(latitude: 52.52, longitude: 13.4, accuracy: 3000)
        #expect(await LocationService(provider: SimulatedLocationProvider(access: .allowed, fix: coarse)).reading(askIfNeeded: true) == .failure(.imprecise))
    }

    // MARK: Add, rename, delete

    @Test func addPlaceBeforeAnySessionAsksAndTurnsLearningOn() async throws {
        let provider = SimulatedLocationProvider(access: .notDetermined, fix: library)
        let m = model(provider)
        #expect(!m.locationLearning)
        guard case .found(let fix, let placeID) = await m.locateHere(askIfNeeded: true) else {
            Issue.record("expected a reading"); return
        }
        #expect(provider.accessRequests == 1, "the permission prompt came from the Add action")
        #expect(placeID == nil)
        m.addPlace(named: "  Library ", at: fix)
        let all = try places(m)
        #expect(all.count == 1)
        #expect(all[0].name == "Library")
        #expect(m.locationLearning)
        // Now here: matched, no duplicate on a second add.
        guard case .found(let again, let here) = await m.locateHere(askIfNeeded: false) else { Issue.record("no reading"); return }
        #expect(here == all[0].id)
        m.addPlace(named: "Uni library", at: again)
        #expect(try places(m).count == 1)
        #expect(try places(m)[0].name == "Uni library")
    }

    @Test func sessionStartedInsideANamedPlaceIsFiledThere() async throws {
        let provider = SimulatedLocationProvider(access: .allowed, fix: library)
        let m = model(provider)
        let lib = m.addPlace(named: "Library", at: library)
        m.addPlace(named: "Home", at: home)

        provider.fix = nearLibrary
        _ = m.controller.start(label: "Thesis", plannedMinutes: 25, hueIndex: 1, symbol: "book")
        await m.tagPlaceForActiveSession()
        #expect(m.controller.state?.placeID == lib.id)
        m.finishActiveSession(present: false)

        let record = try #require(try m.context.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(record.placeID == lib.id)
        #expect(m.sessionCountsByPlace()[lib.id] == 1)
        #expect(m.placeName(record.placeID) == "Library")
        let rows = InsightsView.placeRows(try places(m), aggregate: m.learning.aggregate())
        #expect(rows.map(\.name) == ["Library"])
    }

    @Test func impreciseReadingNeverMakesAStrayPlace() async throws {
        let provider = SimulatedLocationProvider(access: .allowed, fix: LocationFix(latitude: 52.5, longitude: 13.4, accuracy: 2000))
        let m = model(provider)
        m.locationLearning = true
        _ = m.controller.start(label: "Read", plannedMinutes: 10, hueIndex: 0, symbol: "book")
        await m.tagPlaceForActiveSession()
        #expect(m.controller.state?.placeID == nil)
        #expect(try places(m).isEmpty)
    }

    @Test func namingFoldsAnUnnamedPlaceAtTheSameSpot() async throws {
        let provider = SimulatedLocationProvider(access: .allowed, fix: library)
        let m = model(provider)
        m.locationLearning = true
        // Two sessions learned an unnamed place before the user named anything.
        _ = m.controller.start(label: "Read", plannedMinutes: 10, hueIndex: 0, symbol: "book")
        await m.tagPlaceForActiveSession()
        m.finishActiveSession(present: false)
        let learned = try #require(try places(m).first)
        #expect(learned.name.isEmpty)

        // "Add this place" from a reading inside it: names that place, no duplicate.
        let named = m.addPlace(named: "Library", at: nearLibrary)
        #expect(named.id == learned.id)
        #expect(try places(m).count == 1)

        // An unnamed place ~60 m away (learned before) folds into a place named next to it.
        let stray = Place(latitude: 52.5185, longitude: 13.3930)
        stray.visitCount = 3
        m.context.insert(stray)
        var s = TestSupport.finishedState(label: "Write", start: .now.addingTimeInterval(-7200), place: stray.id)
        s.placeID = stray.id
        m.context.insert(FocusSessionRecord(state: s))
        try m.context.save()
        m.renamePlace(named, to: "City library")
        let all = try places(m)
        #expect(all.count == 1)
        #expect(all[0].name == "City library")
        let records = try m.context.fetch(FetchDescriptor<FocusSessionRecord>())
        #expect(records.allSatisfy { $0.placeID == named.id })
        #expect(records.allSatisfy { $0.state?.placeID == named.id }, "the payload follows the column")
    }

    @Test func deletingAPlaceKeepsItsSessions() async throws {
        let provider = SimulatedLocationProvider(access: .allowed, fix: library)
        let m = model(provider)
        let lib = m.addPlace(named: "Library", at: library)
        _ = m.controller.start(label: "Read", plannedMinutes: 10, hueIndex: 0, symbol: "book")
        await m.tagPlaceForActiveSession()
        m.finishActiveSession(present: false)
        _ = m.controller.start(label: "Read more", plannedMinutes: 10, hueIndex: 0, symbol: "book")
        await m.tagPlaceForActiveSession()
        #expect(m.controller.state?.placeID == lib.id)

        m.deletePlace(lib)
        #expect(try places(m).isEmpty)
        #expect(m.controller.state?.placeID == nil, "the running session lets go too")
        let records = try m.context.fetch(FetchDescriptor<FocusSessionRecord>())
        #expect(records.count == 1)
        #expect(records[0].placeID == nil)
    }

    @Test func unnamedPlacesShareOneInsightsBar() throws {
        let m = model(SimulatedLocationProvider())
        let a = Place(latitude: 1, longitude: 1), b = Place(latitude: 2, longitude: 2), c = Place(latitude: 3, longitude: 3, name: "Home")
        for p in [a, b, c] { m.context.insert(p) }
        for (i, p) in [a, b, c, c].enumerated() {
            m.context.insert(FocusSessionRecord(state: TestSupport.finishedState(label: "S\(i)", start: .now.addingTimeInterval(Double(-3600 * (i + 1))), place: p.id)))
        }
        try m.context.save()
        m.refreshLearning()
        let rows = InsightsView.placeRows([a, b, c], aggregate: m.learning.aggregate())
        #expect(rows.map(\.name) == ["Home", "Other places"])
    }
}
