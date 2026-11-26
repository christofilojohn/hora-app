import Foundation
import SwiftData
import Testing
@testable import Hora

// MARK: - Migration

@Suite("Store migration", .serialized)
struct MigrationTests {
    /// A real store written by Hora 1.0 (seeded sample history: 57 sessions, 2 places,
    /// 4 timer cards), checked in as a test fixture.
    private func copyFixture() throws -> URL {
        let bundle = Bundle(for: FixtureLocator.self)
        let src = try #require(bundle.url(forResource: "v1-default", withExtension: "store"))
        let dir = try TestSupport.tempDirectory()
        let dst = dir.appendingPathComponent("default.store")
        try FileManager.default.copyItem(at: src, to: dst)
        return dst
    }

    @Test func shippedV1StoreMigratesWithoutLoss() throws {
        let url = try copyFixture()
        let setup = HoraStore.open(syncRequested: false, url: url)
        #expect(setup.mode == .local)
        #expect(setup.storeError == nil)
        let ctx = setup.container.mainContext

        let records = try ctx.fetch(FetchDescriptor<FocusSessionRecord>())
        #expect(records.count == 57)
        #expect(try ctx.fetchCount(FetchDescriptor<Place>()) == 2)
        #expect(try ctx.fetchCount(FetchDescriptor<TimerPreset>()) == 4)

        // Totals written by 1.0 survive to the second.
        let focused = records.reduce(0) { $0 + $1.focusedSeconds }
        let paused = records.reduce(0) { $0 + $1.pausedSeconds }
        #expect(abs(focused - 105_756.294) < 0.01)
        #expect(abs(paused - 42_580.442) < 0.01)

        // Every record got its derived fields from its own timeline.
        let cal = Calendar.current
        for r in records {
            let state = try #require(r.state, "payload still decodes")
            #expect(r.id == state.id)
            #expect(r.labelKey == LabelNormalizer.normalize(r.label))
            #expect(!r.labelKey.isEmpty)
            #expect(r.wallSeconds >= r.focusedSeconds)
            #expect(abs(r.wallSeconds - max(r.focusedSeconds + r.pausedSeconds, r.finishedAt.timeIntervalSince(r.startedAt))) < 0.001)
            #expect(abs(r.focusedSeconds - state.focused(at: state.finishedAt!)) < 2, "payload agrees with the kept column")
            #expect(r.startHour == cal.component(.hour, from: r.startedAt))
            #expect(r.weekday == cal.component(.weekday, from: r.startedAt))
            #expect(r.pauseCount == state.pauses.count)
            #expect(r.pauseTally.total == state.pauses.count)
            #expect(r.pausesDistracted == state.pauseCount(for: .distracted))
            #expect(r.subtaskCount == state.subtasks.count)
            #expect(r.noteCount == state.notes.count)
            #expect(r.placeID != nil)
            #expect(!r.isBreak)
        }
        #expect(Set(records.map(\.instanceID)).count == records.count, "fresh tie-breakers per row")
        #expect(Set(records.map(\.id)).count == records.count)
    }

    @Test func migratedStoreReopensWithoutMigratingAgain() throws {
        let url = try copyFixture()
        var firstIDs: [UUID: UUID] = [:]
        do {
            let setup = HoraStore.open(syncRequested: false, url: url)
            for r in try setup.container.mainContext.fetch(FetchDescriptor<FocusSessionRecord>()) { firstIDs[r.id] = r.instanceID }
        }
        let again = HoraStore.open(syncRequested: false, url: url)
        let records = try again.container.mainContext.fetch(FetchDescriptor<FocusSessionRecord>())
        #expect(records.count == 57)
        for r in records { #expect(firstIDs[r.id] == r.instanceID, "instanceIDs are stable once assigned") }
    }

    @Test func v1ModelsWrittenInAStoreMigrateTheirPauseReasons() throws {
        let dir = try TestSupport.tempDirectory()
        let url = dir.appendingPathComponent("v1.store")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let state = TestSupport.finishedState(label: "Write emails", start: start)
        do {
            let schema = Schema(versionedSchema: HoraSchemaV1.self)
            let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            c.mainContext.insert(HoraSchemaV1.FocusSessionRecord(state: state))
            c.mainContext.insert(HoraSchemaV1.TimerPreset(label: "Old card", minutes: 10, hueIndex: 1, symbol: "book"))
            try c.mainContext.save()
        }
        let setup = HoraStore.open(syncRequested: false, url: url)
        let r = try #require(try setup.container.mainContext.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(r.id == state.id)
        #expect(r.labelKey == "writ email")
        #expect(r.pausesDistracted == 1)
        #expect(r.subtaskCount == 2)
        #expect(r.noteCount == 1)
        #expect(abs(r.focusedSeconds - 30 * 60) < 0.001)
        #expect(abs(r.wallSeconds - (30 * 60 + 120)) < 0.001)
        let preset = try #require(try setup.container.mainContext.fetch(FetchDescriptor<TimerPreset>()).first)
        #expect(preset.label == "Old card")
    }
}

private final class FixtureLocator {}

// MARK: - CloudKit compatibility and fallback

@Suite("iCloud readiness")
struct CloudReadinessTests {
    /// The rules NSPersistentCloudKitContainer enforces, checked on the schema itself.
    static func cloudKitProblems(_ schema: Schema) -> [String] {
        var problems: [String] = []
        for entity in schema.entities {
            for a in entity.attributes {
                if !a.isOptional && a.defaultValue == nil { problems.append("\(entity.name).\(a.name) needs a default or must be optional") }
                if a.isUnique { problems.append("\(entity.name).\(a.name) is unique") }
            }
            if !entity.uniquenessConstraints.isEmpty { problems.append("\(entity.name) has uniqueness constraints") }
            for r in entity.relationships {
                if !r.isOptional { problems.append("\(entity.name).\(r.name) relationship must be optional") }
                if r.inverseKeyPath == nil { problems.append("\(entity.name).\(r.name) needs an inverse") }
            }
        }
        return problems
    }

    @Test func currentSchemaFollowsCloudKitRules() {
        #expect(Self.cloudKitProblems(HoraSchema.current) == [])
    }

    @Test func checkerCatchesTheShippedV1Schema() {
        // Sanity check of the checker itself: 1.0 used unique ids, which CloudKit rejects.
        let problems = Self.cloudKitProblems(Schema(versionedSchema: HoraSchemaV1.self))
        #expect(problems.contains { $0.contains("FocusSessionRecord.id is unique") })
        #expect(problems.contains { $0.contains("Place.id is unique") })
    }

    @Test func syncFallsBackToLocalWhenCloudKitRefuses() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("s.store")
        struct NoCloud: Error, LocalizedError { var errorDescription: String? { "missing entitlement" } }
        let setup = HoraStore.open(syncRequested: true, cloudKitContainerID: "iCloud.eu.aquark.hora", url: url, isEntitled: { _ in true }, hasAccount: { true }, opener: { schema, config in
            if !TestSupport.isLocal(config) { throw NoCloud() }
            return try HoraStore.defaultOpener(schema, config)
        })
        #expect(setup.mode == .local)
        #expect(setup.problem == .couldNotStart("missing entitlement"))
        #expect(setup.storeError == nil)
        // And the local store works.
        setup.container.mainContext.insert(TimerPreset(label: "x", minutes: 5, hueIndex: 0, symbol: "timer"))
        try setup.container.mainContext.save()
    }

    @Test func syncWithoutAConfiguredContainerStaysLocal() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("s.store")
        var configs: [Bool] = []
        let setup = HoraStore.open(syncRequested: true, cloudKitContainerID: nil, url: url, opener: { schema, config in
            configs.append(TestSupport.isLocal(config))
            return try HoraStore.defaultOpener(schema, config)
        })
        #expect(setup.mode == .local)
        #expect(setup.problem == .notConfigured)
        #expect(configs == [true], "CloudKit is never attempted without a container")
    }

    @Test func unsignedBuildNeverTouchesCloudKit() throws {
        // The test host is an unsigned simulator build: it really lacks the entitlement.
        #expect(!Entitlements.allowsCloudKit(containerID: "iCloud.eu.aquark.hora"))
        #expect(Entitlements.allowsCloudKit(containerID: "c", entitlements: [
            "com.apple.developer.icloud-services": ["CloudKit"], "com.apple.developer.icloud-container-identifiers": ["c"],
        ]))
        let url = try TestSupport.tempDirectory().appendingPathComponent("s.store")
        var configs: [Bool] = []
        let setup = HoraStore.open(syncRequested: true, cloudKitContainerID: "iCloud.eu.aquark.hora", url: url, opener: { schema, config in
            configs.append(TestSupport.isLocal(config))
            return try HoraStore.defaultOpener(schema, config)
        })
        #expect(setup.mode == .local)
        #expect(setup.problem == .notEntitled)
        #expect(configs == [true])
    }

    @Test func noICloudAccountStaysLocal() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("s.store")
        var configs: [Bool] = []
        let setup = HoraStore.open(syncRequested: true, cloudKitContainerID: "iCloud.eu.aquark.hora", url: url,
                                     isEntitled: { _ in true }, hasAccount: { false }, opener: { schema, config in
            configs.append(TestSupport.isLocal(config))
            return try HoraStore.defaultOpener(schema, config)
        })
        #expect(setup.problem == .noAccount)
        #expect(configs == [true])
    }

    @Test func crashLoopGuardRefusesASecondRiskyAttempt() {
        let d = TestSupport.freshDefaults()
        #expect(HoraStore.beginCloudAttempt(d), "first attempt goes ahead")
        // …the app dies during CloudKit setup; next launch:
        #expect(!HoraStore.beginCloudAttempt(d), "never twice in a row without a healthy run")
        HoraStore.cloudAttemptSucceeded(d)
        #expect(HoraStore.beginCloudAttempt(d))
        let crashed = StoreInfo(mode: .local, problem: .stoppedAfterCrash, syncRequestedAtLaunch: false)
        guard case .unavailable(let why) = SyncStatus.make(requested: false, store: crashed, account: .unknown, lastSync: nil, lastError: nil) else {
            Issue.record("expected unavailable"); return
        }
        #expect(why.contains("quit while starting iCloud"))
    }

    @Test func syncOffNeverTouchesCloudKit() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("s.store")
        var configs: [Bool] = []
        let setup = HoraStore.open(syncRequested: false, cloudKitContainerID: "iCloud.eu.aquark.hora", url: url, opener: { schema, config in
            configs.append(TestSupport.isLocal(config))
            return try HoraStore.defaultOpener(schema, config)
        })
        #expect(setup.mode == .local)
        #expect(setup.problem == nil)
        #expect(configs == [true], "explicitly .none, never the entitlement-driven .automatic")
    }

    @Test func unopenableStoreFallsBackToMemoryInsteadOfCrashing() {
        struct Broken: Error {}
        let setup = HoraStore.open(syncRequested: true, cloudKitContainerID: "iCloud.x", url: URL(fileURLWithPath: "/dev/null/x.store"), isEntitled: { _ in true }, hasAccount: { true }, opener: { _, _ in
            throw Broken()
        })
        #expect(setup.mode == .inMemory)
        #expect(setup.storeError != nil)
        #expect(setup.problem != nil)
    }

    @Test func statusTextCoversEveryState() {
        let local = StoreInfo(mode: .local, syncRequestedAtLaunch: false)
        let cloud = StoreInfo(mode: .cloudKit(containerID: "c"), syncRequestedAtLaunch: true)
        #expect(SyncStatus.make(requested: false, store: local, account: .unknown, lastSync: nil, lastError: nil) == .off)
        #expect(SyncStatus.make(requested: true, store: local, account: .unknown, lastSync: nil, lastError: nil) == .turnsOnAfterRestart)
        #expect(SyncStatus.make(requested: false, store: cloud, account: .available, lastSync: nil, lastError: nil) == .turnsOffAfterRestart)
        let notConfigured = StoreInfo(mode: .local, problem: .notConfigured, syncRequestedAtLaunch: true)
        guard case .unavailable(let why) = SyncStatus.make(requested: true, store: notConfigured, account: .unknown, lastSync: nil, lastError: nil) else {
            Issue.record("expected unavailable"); return
        }
        #expect(why.contains("isn't set up for iCloud"))
        guard case .unavailable(let account) = SyncStatus.make(requested: true, store: cloud, account: .noAccount, lastSync: nil, lastError: nil) else {
            Issue.record("expected unavailable"); return
        }
        #expect(account.contains("not signed in"))
        guard case .on = SyncStatus.make(requested: true, store: cloud, account: .available, lastSync: .now, lastError: nil) else {
            Issue.record("expected on"); return
        }
    }
}

// MARK: - Dedupe

@Suite("Duplicate merging")
struct DedupeTests {
    @Test func plannerPicksTheSameWinnerWhateverTheOrder() {
        let id = UUID()
        let t = Date(timeIntervalSince1970: 0)
        let a = DuplicatePlanner.Row(id: id, createdAt: t, instanceID: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!)
        let b = DuplicatePlanner.Row(id: id, createdAt: t, instanceID: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
        let c = DuplicatePlanner.Row(id: id, createdAt: t.addingTimeInterval(-1), instanceID: UUID(uuidString: "00000000-0000-0000-0000-00000000000F")!)
        let other = DuplicatePlanner.Row(id: UUID(), createdAt: t, instanceID: UUID())
        let one = DuplicatePlanner.plan([a, b, c, other])
        let two = DuplicatePlanner.plan([other, c, b, a])
        #expect(one == two, "two devices deduping independently agree")
        #expect(one.count == 1)
        #expect(one[0].winner == c.instanceID, "earliest createdAt wins")
        #expect(Set(one[0].losers) == [a.instanceID, b.instanceID])
        #expect(DuplicatePlanner.plan([a, b]).first?.winner == b.instanceID, "then the smallest instanceID")
    }

    @Test func builtInCardsSeededOnTwoDevicesCollapseAfterSync() throws {
        // Device A and device B each seed the built-in cards on first launch.
        let a = TestSupport.model()
        let b = TestSupport.model()
        let bPresets = try b.context.fetch(FetchDescriptor<TimerPreset>())
        #expect(bPresets.count == 4)
        // "Sync" B's rows into A: same logical ids, different rows.
        for p in bPresets {
            let copy = TimerPreset(id: p.id, label: p.label, minutes: p.minutes, hueIndex: p.hueIndex, symbol: p.symbol, createdAt: p.createdAt)
            copy.instanceID = p.instanceID
            copy.lastUsedAt = p.label == "Reading" ? Date(timeIntervalSince1970: 1_900_000_000) : nil
            a.context.insert(copy)
        }
        try a.context.save()
        #expect(try a.context.fetchCount(FetchDescriptor<TimerPreset>()) == 8)

        let result = try StoreMaintenance.dedupe(a.context)
        #expect(result.presets == 4)
        let merged = try a.context.fetch(FetchDescriptor<TimerPreset>(sortBy: [SortDescriptor(\.createdAt)]))
        #expect(merged.map(\.label) == ["Deep work", "Inbox zero", "Reading", "Open-ended"])
        #expect(merged.first { $0.label == "Reading" }?.lastUsedAt == Date(timeIntervalSince1970: 1_900_000_000), "most recent use is kept")
        #expect(try StoreMaintenance.dedupe(a.context).total == 0, "idempotent")
    }

    @Test func duplicateSessionsAndPlacesMergeKeepingCalendarFlag() throws {
        let model = TestSupport.model()
        let ctx = model.context
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let state = TestSupport.finishedState(label: "Read", start: start)
        let first = FocusSessionRecord(state: state)
        let second = FocusSessionRecord(state: state)
        second.savedToCalendar = true
        second.calendarEventIdentifier = "evt-1"
        ctx.insert(first); ctx.insert(second)
        let placeID = UUID()
        let p1 = Place(id: placeID, latitude: 1, longitude: 2, name: "")
        let p2 = Place(id: placeID, latitude: 1, longitude: 2, name: "Home")
        p2.visitCount = 5
        ctx.insert(p1); ctx.insert(p2)
        ctx.insert(FocusSessionRecord(state: TestSupport.finishedState(label: "Other", start: start.addingTimeInterval(9000))))
        try ctx.save()

        let result = try StoreMaintenance.dedupe(ctx)
        #expect(result == StoreMaintenance.DedupeResult(presets: 0, sessions: 1, places: 1))
        let sessions = try ctx.fetch(FetchDescriptor<FocusSessionRecord>(predicate: #Predicate { $0.label == "Read" }))
        #expect(sessions.count == 1)
        #expect(sessions[0].savedToCalendar)
        #expect(sessions[0].calendarEventIdentifier == "evt-1")
        let places = try ctx.fetch(FetchDescriptor<Place>())
        #expect(places.count == 1)
        #expect(places[0].name == "Home")
        #expect(places[0].visitCount == 5)
        #expect(try ctx.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 2)
    }

    @Test func importedChangesAreMergedAndLearnedFrom() async throws {
        let model = TestSupport.model()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let state = TestSupport.finishedState(label: "Read", start: start)
        model.archive(state)
        #expect(model.learning.sampleCount == 1)
        // A copy of the same session arrives from another device, plus a new one.
        model.context.insert(FocusSessionRecord(state: state))
        model.context.insert(FocusSessionRecord(state: TestSupport.finishedState(label: "Write", start: start.addingTimeInterval(7200))))
        try model.context.save()
        await model.handleImportedChanges()
        #expect(try model.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 2)
        #expect(model.learning.sampleCount == 2)
    }
}

// MARK: - Derived fields, queries, learning

@Suite("Records and learning")
struct RecordAndLearningTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func recordStoresEverythingListsAndInsightsNeed() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let s = TestSupport.finishedState(label: "Writing the Emails", start: t0)
        let r = FocusSessionRecord(state: s, calendar: cal)
        #expect(r.labelKey == "writ email")
        #expect(r.focusedSeconds == 30 * 60)
        #expect(r.pausedSeconds == 120)
        #expect(r.wallSeconds == 30 * 60 + 120)
        #expect(r.overtimeSeconds == 5 * 60)
        #expect(r.startHour == cal.component(.hour, from: t0))
        #expect(r.weekday == cal.component(.weekday, from: t0))
        #expect(r.pauseTally == PauseTally(distracted: 1))
        let sample = r.sample
        #expect(sample.id == s.id)
        #expect(sample.labelKey == "writ email")
        #expect(sample.wallMinutes == (30 * 60 + 120) / 60)
        #expect(sample.pauses.distracted == 1)
    }

    @Test func archiveAndDeleteUpdateLearningIncrementally() throws {
        let clock = ManualTimeSource(t0)
        let model = TestSupport.model(clock: clock)
        let rev0 = model.learning.revision
        model.startSession(label: "Read", minutes: 25, hueIndex: 0, symbol: "book")
        clock.advance(1500)
        model.finishActiveSession()
        #expect(model.learning.revision == rev0 + 1, "one insert, no rebuild")
        #expect(model.learning.sampleCount == 1)

        // Out-of-order insert (e.g. synced from another device) keeps history sorted.
        model.archive(TestSupport.finishedState(label: "Earlier", start: t0.addingTimeInterval(-86_400)))
        model.archive(TestSupport.finishedState(label: "Later", start: t0.addingTimeInterval(86_400)))
        #expect(model.learning.history.map(\.label) == ["Earlier", "Read", "Later"])

        // The incremental history equals a full rebuild from the store.
        let incremental = model.learning.history
        model.refreshLearning()
        #expect(model.learning.history == incremental)

        let firstID = try #require(incremental.first?.id)
        let record = try #require(model.record(id: firstID))
        model.delete(record)
        #expect(model.learning.history.map(\.label) == ["Read", "Later"])
    }

    @Test func breaksAreLoggedButNeverCountAsFocus() throws {
        let clock = ManualTimeSource(t0)
        let model = TestSupport.model(clock: clock)
        model.startSession(label: "Write", minutes: 25, hueIndex: 0, symbol: "pencil")
        clock.advance(1500)
        model.finishActiveSession()
        let focusSummary = model.summary
        model.startBreak()
        #expect(model.controller.state?.isBreakSession == true)
        #expect(model.controller.state?.displayLabel == "Break")
        clock.advance(300)
        model.finishActiveSession()

        let all = try model.context.fetch(FetchDescriptor<FocusSessionRecord>())
        #expect(all.count == 2)
        #expect(all.filter(\.isBreak).count == 1)
        #expect(model.learning.sampleCount == 1, "the break isn't learned from")
        #expect(model.learning.aggregate(now: clock.now()).insights.totalFocusedMinutes == 25)
        #expect(model.summary == nil || model.summary == focusSummary, "no summary for a break")
        #expect(try model.context.fetch(FocusSessionRecord.recentDescriptor).allSatisfy { !$0.isBreak })
        #expect(try model.context.fetch(FocusSessionRecord.sampleProjection).count == 1)
    }

    @Test func recentsQueryIsBoundedAndNewestFirst() throws {
        let model = TestSupport.model()
        for i in 0..<60 {
            model.context.insert(FocusSessionRecord(state: TestSupport.finishedState(label: "Task \(i % 7)", start: t0.addingTimeInterval(Double(i) * 3600))))
        }
        try model.context.save()
        let recent = try model.context.fetch(FocusSessionRecord.recentDescriptor)
        #expect(recent.count == 40)
        #expect(recent.first?.label == "Task \(59 % 7)")
        #expect(zip(recent, recent.dropFirst()).allSatisfy { $0.finishedAt >= $1.finishedAt })
    }

    @Test func similarityIsComputedOncePerDistinctLabel() {
        final class Counting: LabelSimilarity, @unchecked Sendable {
            var calls = 0
            func similarity(_ a: String, _ b: String) -> Double { calls += 1; return TokenOverlapSimilarity().similarity(a, b) }
        }
        let sim = Counting()
        let model = KNNDurationModel(similarity: sim)
        let history = (0..<500).map { i in
            SessionSample(label: ["Email", "Write", "Read"][i % 3], plannedMinutes: 25, focusedMinutes: 30, wallMinutes: 35, start: t0.addingTimeInterval(Double(i) * 3600))
        }
        _ = model.predict(PredictionContext(label: "Email", plannedMinutes: 25, date: t0), history: history)
        #expect(sim.calls == 3)
    }

    @Test func predictionsAreCachedUntilHistoryChanges() {
        final class CountingVectors: TextVectorizing, @unchecked Sendable {
            var calls = 0
            func vector(for text: String) -> [Double]? { calls += 1; return nil }
        }
        let vectors = CountingVectors()
        let learning = LearningService(vectorizer: vectors)
        learning.replaceAll((0..<30).map { i in
            SessionSample(label: "Email \(i % 3)", plannedMinutes: 15, focusedMinutes: 25, wallMinutes: 30, start: t0.addingTimeInterval(Double(i) * 3600))
        })
        let first = learning.prediction(label: "Email 1", plannedMinutes: 15, at: t0)
        let calls = vectors.calls
        let again = learning.prediction(label: "Email 1", plannedMinutes: 15, at: t0)
        #expect(first == again)
        #expect(vectors.calls == calls, "second identical question is answered from the cache")
        learning.insert(SessionSample(label: "Email 1", plannedMinutes: 15, focusedMinutes: 40, wallMinutes: 45, start: t0.addingTimeInterval(200_000)))
        _ = learning.prediction(label: "Email 1", plannedMinutes: 15, at: t0)
        #expect(vectors.calls > calls, "recomputed after the history changed")
    }

    @Test func learningWindowBoundsPerQueryWork() {
        let learning = LearningService(vectorizer: NoVectors(), learningWindow: 100)
        learning.replaceAll((0..<250).map { i in
            SessionSample(label: "X", plannedMinutes: 10, focusedMinutes: 10, wallMinutes: 10, start: t0.addingTimeInterval(Double(i) * 60))
        })
        #expect(learning.sampleCount == 250)
        #expect(learning.samples.count == 100)
        #expect(learning.samples.first?.start == t0.addingTimeInterval(150 * 60))
        #expect(learning.aggregate(now: t0).insights.totalSessions == 250, "insights use all of it")
    }

    @Test func aggregateMatchesPerSessionSums() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let place = UUID()
        let now = t0
        let samples = (0..<20).map { i -> SessionSample in
            var s = FocusSessionRecord(state: TestSupport.finishedState(label: "L\(i % 4)", start: now.addingTimeInterval(-Double(i) * 6 * 3600), place: i.isMultiple(of: 2) ? place : nil), calendar: cal).sample
            s.start = s.start // sorted below
            return s
        }.sorted { $0.start < $1.start }
        let a = InsightsAggregate.compute(from: samples, now: now, calendar: cal)
        #expect(abs(a.minutesByHour.reduce(0, +) - a.insights.totalFocusedMinutes) < 1e-9)
        #expect(abs(a.minutesByWeekday.reduce(0, +) - a.insights.totalFocusedMinutes) < 1e-9)
        #expect(a.pauses.distracted == 20)
        #expect(a.byPlace[place]?.sessions == 10)
        let week = samples.filter { $0.start >= now.addingTimeInterval(-7 * 86_400) }.reduce(0) { $0 + $1.focusedMinutes * 60 }
        #expect(abs(a.lastSevenDaysSeconds - week) < 1e-6)
        #expect(a.insights.currentStreakDays == FocusInsights.streaks(samples.map(\.start), now: now, calendar: cal).current)
    }
}

// MARK: - Active-session file

@Suite("Active-session file")
struct ActiveSessionFileTests {
    @Test func writesOnlyWhenTheStateChanges() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("a.json")
        let store = FileActiveSessionStore(url: url)
        let clock = ManualTimeSource()
        let c = SessionController(timeSource: clock, store: store)
        c.start(label: "A", plannedMinutes: 10, hueIndex: 0, symbol: "timer")
        for _ in 0..<50 { clock.advance(1); c.tick() } // ticking never writes
        c.setPauseReason(nil)                           // a no-op change never writes
        c.broadcast()
        store.flush()
        #expect(store.writeCount == 1)
        c.pause()
        store.flush()
        #expect(store.writeCount == 2)
        #expect(FileActiveSessionStore(url: url).load()?.isPaused == true)
    }

    @Test func loadSeesAWriteThatIsStillInFlight() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("a.json")
        let store = FileActiveSessionStore(url: url)
        let s = SessionState.start(label: "B", plannedDuration: 60, at: Date(timeIntervalSince1970: 0))
        store.save(s)
        #expect(store.load() == s)
        store.save(nil)
        #expect(store.load() == nil)
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func legacyFileMovesIntoTheSharedContainer() throws {
        let dir = try TestSupport.tempDirectory()
        let legacy = dir.appendingPathComponent("old.json")
        let target = dir.appendingPathComponent("group/active.json")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let s = SessionState.start(label: "Legacy", plannedDuration: nil, at: Date(timeIntervalSince1970: 0))
        try JSONEncoder.hora.encode(s).write(to: legacy)

        FileActiveSessionStore.migrateLegacyFile(from: legacy, to: target)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(FileActiveSessionStore(url: target).load() == s)

        // An older leftover never overwrites a newer shared file.
        try JSONEncoder.hora.encode(SessionState.start(label: "Stale", plannedDuration: nil, at: .distantPast)).write(to: legacy)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: legacy.path)
        FileActiveSessionStore.migrateLegacyFile(from: legacy, to: target)
        #expect(FileActiveSessionStore(url: target).load()?.label == "Legacy")
    }

    @Test func breakFlagDecodesFromOlderJSON() throws {
        // JSON written by 1.0 has no isBreak key.
        let s = SessionState.start(label: "Old", plannedDuration: 60, at: Date(timeIntervalSince1970: 0))
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder.hora.encode(s)) as? [String: Any])
        json.removeValue(forKey: "isBreak")
        let decoded = try JSONDecoder.hora.decode(SessionState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(!decoded.isBreakSession)
        #expect(decoded.label == "Old")
    }
}
