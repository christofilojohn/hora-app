import Foundation
import SwiftData
import Testing
@testable import Hora

// 1.1: schema V4, the alarm per timer, and replacing the running timer.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// Counts what the controller hands its observers and its file.
private final class CountingObserver: SessionObserver {
    var calls: [SessionState?] = []
    func sessionDidChange(_ state: SessionState?, now: Date) { calls.append(state) }
}

private final class CountingStore: ActiveSessionPersisting, @unchecked Sendable {
    let inner = InMemoryActiveSessionStore()
    var saves = 0
    func load() -> SessionState? { inner.load() }
    func save(_ state: SessionState?) {
        saves += 1
        inner.save(state)
    }
}

// MARK: - Schema V4

@Suite("Schema V4", .serialized)
struct SchemaV4Tests {
    @Test func v3StoreMigratesToV4KeepingEverything() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("v3.store")
        var state = TestSupport.finishedState(label: "Write emails", start: t0)
        state.isPrivate = true
        let cardID = UUID()
        do {
            let schema = Schema(versionedSchema: HoraSchemaV3.self)
            let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            let r = HoraSchemaV3.FocusSessionRecord(state: state)
            r.categoryName = "Work"
            r.hiddenFromRecents = true
            c.mainContext.insert(r)
            let card = HoraSchemaV3.TimerPreset(id: cardID, label: "Card", minutes: 20, hueIndex: 2, symbol: "book")
            card.isPrivate = true
            c.mainContext.insert(card)
            c.mainContext.insert(HoraSchemaV3.Category(name: "Work", hueIndex: 1, symbol: "briefcase.fill", sortOrder: 0))
            c.mainContext.insert(HoraSchemaV3.Place(latitude: 1, longitude: 2, name: "Home"))
            try c.mainContext.save()
        }
        let setup = HoraStore.open(syncRequested: false, url: url)
        #expect(setup.storeError == nil)
        let ctx = setup.container.mainContext
        let r = try #require(try ctx.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(r.id == state.id)
        #expect(r.labelKey == "writ email")
        #expect(r.isPrivate && r.hiddenFromRecents)
        #expect(r.categoryName == "Work")
        #expect(abs(r.focusedSeconds - 30 * 60) < 0.001)
        #expect(r.state?.alarm == nil, "a 1.0 timeline decodes, with no alarm choice")
        let preset = try #require(try ctx.fetch(FetchDescriptor<TimerPreset>()).first)
        #expect(preset.id == cardID && preset.label == "Card" && preset.isPrivate)
        #expect(preset.alarmMode == 0 && preset.alarmChoice == .default, "new column defaulted")
        #expect(try ctx.fetchCount(FetchDescriptor<Hora.Category>()) == 1)
        #expect(try ctx.fetchCount(FetchDescriptor<Place>()) == 1)
        // The new column is writable and survives a reopen.
        preset.alarmChoice = .off
        try ctx.save()
        let again = HoraStore.open(syncRequested: false, url: url)
        #expect(try again.container.mainContext.fetch(FetchDescriptor<TimerPreset>()).first?.alarmChoice == .off)
    }

    @Test func v3StoreWithSyncDuplicatesIsMergedOnTheWayToV4() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("v3dupes.store")
        let state = TestSupport.finishedState(label: "Read", start: t0)
        do {
            let schema = Schema(versionedSchema: HoraSchemaV3.self)
            let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            c.mainContext.insert(HoraSchemaV3.FocusSessionRecord(state: state))
            c.mainContext.insert(HoraSchemaV3.FocusSessionRecord(state: state))
            try c.mainContext.save()
        }
        let setup = HoraStore.open(syncRequested: false, url: url)
        #expect(try setup.container.mainContext.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 1)
    }

    @Test func activeSessionJSONFrom10DecodesAndNewJSONRoundTrips() throws {
        // Written by 1.0: no "alarm" key.
        var s = SessionState.start(label: "x", plannedDuration: 60, at: t0)
        let old = try JSONEncoder.hora.encode(s)
        #expect(!String(decoding: old, as: UTF8.self).contains("alarm"))
        #expect(try JSONDecoder.hora.decode(SessionState.self, from: old).alarm == nil)
        s.alarm = .off
        let new = try JSONEncoder.hora.encode(s)
        #expect(try JSONDecoder.hora.decode(SessionState.self, from: new).alarm == .off)
    }
}

// MARK: - Alarm per timer

@Suite("Alarm per timer")
struct AlarmPerTimerTests {
    @Test func precedenceTimerThenFocusFilterThenSetting() {
        for filter in [nil, true, false] as [Bool?] {
            for setting in [true, false] {
                #expect(AlarmPolicy.rings(choice: .on, focusFilter: filter, setting: setting), "explicit On wins")
                #expect(!AlarmPolicy.rings(choice: .off, focusFilter: filter, setting: setting), "explicit Off wins")
                let expected = filter ?? setting
                #expect(AlarmPolicy.rings(choice: .default, focusFilter: filter, setting: setting) == expected)
                #expect(AlarmPolicy.rings(choice: nil, focusFilter: filter, setting: setting) == expected)
            }
        }
    }

    @Test func plannerFollowsTheSessionsOwnChoice() {
        var s = SessionState.start(label: "x", plannedDuration: 25 * 60, alarm: .on, at: t0)
        #expect(AlarmPlanner.plan(for: s, enabled: false, access: .authorized, now: t0) != nil, "On with the setting off")
        #expect(AlarmPlanner.plan(for: s, enabled: false, access: .denied, now: t0) == nil, "still needs permission")
        s.alarm = .off
        #expect(AlarmPlanner.plan(for: s, enabled: true, access: .authorized, now: t0) == nil, "Off with the setting on")
        s.alarm = nil
        #expect(AlarmPlanner.plan(for: s, enabled: true, access: .authorized, now: t0) != nil)
    }

    private func model(_ fake: FakeAlarmScheduler, setting: Bool, clock: ManualTimeSource = ManualTimeSource(t0)) -> AppModel {
        let d = TestSupport.freshDefaults()
        d.set(setting, forKey: AppModel.Keys.alarmOnTimeUp)
        return TestSupport.model(clock: clock, defaults: d, alarmScheduler: fake)
    }

    @Test func aTimerSetToOnRingsWithTheSettingOffAndOffSilencesWithItOn() async {
        let fake = FakeAlarmScheduler()
        let m = model(fake, setting: false)
        m.startSession(label: "Exam", minutes: 25, hueIndex: 0, symbol: "timer", alarm: .on)
        await m.alarms.settle()
        #expect(fake.only?.id == m.controller.state?.id)
        m.finishActiveSession(present: false)

        let m2 = model(FakeAlarmScheduler(), setting: true)
        m2.startSession(label: "Nap", minutes: 25, hueIndex: 0, symbol: "timer", alarm: .off)
        await m2.alarms.settle()
        let s = m2.controller.state!
        #expect(!m2.alarms.covers(s, now: m2.controller.timeSource.now()), "the plain notification fires instead")
    }

    @Test func theBellFlipsThisSessionAndReconciles() async {
        let fake = FakeAlarmScheduler()
        let m = model(fake, setting: true)
        m.startSession(label: "Write", minutes: 25, hueIndex: 0, symbol: "timer")
        await m.alarms.settle()
        #expect(fake.only != nil)
        #expect(m.alarmRings(for: m.controller.state!))
        m.toggleAlarmForActiveSession()
        await m.alarms.settle()
        #expect(m.controller.state?.alarm == .off)
        #expect(fake.only == nil, "cancelled")
        #expect(!m.alarmRings(for: m.controller.state!))
        m.toggleAlarmForActiveSession()
        await m.alarms.settle()
        #expect(m.controller.state?.alarm == .on)
        #expect(fake.only != nil, "scheduled again")
        #expect(m.alarmOnTimeUp, "the setting is untouched")
    }

    @Test func focusFilterOffLosesToAnExplicitOn() async {
        let fake = FakeAlarmScheduler()
        let m = model(fake, setting: true)
        m.focusOverrides = FocusOverrides(alarm: false)
        m.startSession(label: "Default", minutes: 25, hueIndex: 0, symbol: "timer")
        await m.alarms.settle()
        #expect(fake.only == nil, "Default follows the Focus filter")
        m.controller.setAlarm(.on)
        await m.alarms.settle()
        #expect(fake.only != nil)
    }

    @Test func choosingOnBeforeAlarmsWereAllowedGoesThroughTheCardAndLeavesTheSettingAlone() async {
        let fake = FakeAlarmScheduler(access: .notDetermined)
        let m = model(fake, setting: false)
        var applied = false
        m.requestAlarmChoice(.on) { applied = true }
        #expect(!applied, "nothing until the card's button")
        #expect(m.explainers.current?.id == .alarm)
        m.performExplainerAction(ExplainerCatalogue.explainer(.alarm))
        for _ in 0..<20 where !applied { await Task.yield() }
        #expect(applied)
        #expect(m.alarms.access == .authorized)
        #expect(!m.alarmOnTimeUp, "per timer: the global setting stays off")

        // Off/Default never ask; "Not now" drops the pending choice.
        var offApplied = false
        m.requestAlarmChoice(.off) { offApplied = true }
        #expect(offApplied)
        let fake2 = FakeAlarmScheduler(access: .notDetermined)
        let m2 = model(fake2, setting: false)
        var never = false
        m2.requestAlarmChoice(.on) { never = true }
        m2.dismissExplainer()
        m2.performExplainerAction(ExplainerCatalogue.explainer(.alarm))
        for _ in 0..<20 where !m2.alarmOnTimeUp { await Task.yield() }
        #expect(!never, "a dismissed choice isn't applied later")
        #expect(m2.alarmOnTimeUp, "the card from elsewhere turns the setting on as before")
    }

    @Test func deniedKeepsTheChoice() async {
        let fake = FakeAlarmScheduler(access: .notDetermined)
        fake.accessAfterRequest = .denied
        let m = model(fake, setting: false)
        var applied = false
        m.requestAlarmChoice(.on) { applied = true }
        m.performExplainerAction(ExplainerCatalogue.explainer(.alarm))
        for _ in 0..<20 where !applied { await Task.yield() }
        #expect(applied && m.alarms.access == .denied)
    }

    @Test func suggestionFollowsItsCardsAlarm() async throws {
        let fake = FakeAlarmScheduler()
        let m = model(fake, setting: false)
        let card = TimerPreset(label: "Chinese study", minutes: 30, hueIndex: 1, symbol: "book")
        card.alarmChoice = .on
        m.context.insert(card)
        try m.context.save()
        let p = RoutinePattern(key: "k", labelKey: LabelNormalizer.normalize("Chinese study"), label: "Chinese study", weekday: 1,
                               minuteOfDay: 600, usualMinutes: 30, occurrences: 3, lastSeen: t0, isPrivate: false)
        m.startSuggested(p)
        #expect(m.controller.state?.alarm == .on)
        await m.alarms.settle()
        #expect(fake.only != nil)
    }

    @Test func existingUsersGetTheAlarmCardOnceAfterUpdating() {
        func launch(_ d: UserDefaults) -> AppModel {
            AppModel(container: HoraStore.inMemory(), controller: SessionController(timeSource: ManualTimeSource(t0), store: InMemoryActiveSessionStore()),
                     defaults: d, learning: LearningService(vectorizer: NoVectors()), widgetSnapshotURL: nil,
                     location: LocationService(provider: SimulatedLocationProvider(access: .notDetermined)),
                     schedulesSuggestions: false, liveActivitiesEnabled: false,
                     alarmScheduler: FakeAlarmScheduler(access: .notDetermined), loadHistoryInBackground: false, launchArguments: [])
        }
        let d = TestSupport.freshDefaults()
        d.set(true, forKey: AppModel.Keys.seenIntro)
        let first = launch(d)
        #expect(first.explainers.current?.id == .alarm)
        first.dismissExplainer()
        #expect(launch(d).explainers.current == nil, "once")

        let on = TestSupport.freshDefaults()
        on.set(true, forKey: AppModel.Keys.seenIntro)
        on.set(true, forKey: AppModel.Keys.alarmOnTimeUp)
        #expect(launch(on).explainers.current == nil, "not when the alarm is already on")

        let fresh = TestSupport.freshDefaults()
        let new = launch(fresh)
        #expect(new.showIntro && new.explainers.current == nil, "new users get the intro page instead")
    }
}

// MARK: - Replacing the running timer

@Suite("Replace the running timer")
struct ReplaceDecisionTests {
    private func request(_ label: String, _ minutes: Double? = 25) -> StartRequest {
        StartRequest(label: label, minutes: minutes, hueIndex: 0, symbol: "timer")
    }

    @Test func nothingRunningJustStarts() {
        #expect(StartReplacement.decide(current: nil, request: request("A"), now: t0) == .start)
        var done = SessionState.start(label: "x", plannedDuration: 60, at: t0)
        done.finish(at: t0.addingTimeInterval(60))
        #expect(StartReplacement.decide(current: done, request: request("A"), now: t0.addingTimeInterval(61)) == .start)
    }

    @Test func aFewSecondsOldIsReplacedSilently() {
        var s = SessionState.start(label: "Oops", plannedDuration: 25 * 60, at: t0)
        #expect(StartReplacement.decide(current: s, request: request("A"), now: t0.addingTimeInterval(3)) == .replaceSilently)
        s.addNote("keep me", at: t0.addingTimeInterval(1))
        #expect(StartReplacement.decide(current: s, request: request("A"), now: t0.addingTimeInterval(3)) != .replaceSilently, "something written into it: ask")
    }

    @Test func discardOnlyWhileShort() {
        let s = SessionState.start(label: "Write thesis", plannedDuration: 25 * 60, at: t0)
        guard case .ask(let short) = StartReplacement.decide(current: s, request: request("Reading"), now: t0.addingTimeInterval(40)) else { Issue.record(); return }
        #expect(short.title == "Write thesis · 0:40")
        #expect(short.finishTitle == "Finish and start")
        #expect(short.discardTitle == "Discard and start")
        guard case .ask(let long) = StartReplacement.decide(current: s, request: request("Reading"), now: t0.addingTimeInterval(24 * 60 + 10)) else { Issue.record(); return }
        #expect(long.title == "Write thesis · 24:10")
        #expect(long.discardTitle == nil)
    }

    @Test func sameTimerSaysRestartBreakSaysEndBreak() {
        let s = SessionState.start(label: "Reading", plannedDuration: 25 * 60, at: t0)
        guard case .ask(let p) = StartReplacement.decide(current: s, request: request("reading"), now: t0.addingTimeInterval(30)) else { Issue.record(); return }
        #expect(p.finishTitle == "Finish and restart" && p.discardTitle == "Discard and restart")
        guard case .ask(let other) = StartReplacement.decide(current: s, request: request("Reading", 50), now: t0.addingTimeInterval(30)) else { Issue.record(); return }
        #expect(other.finishTitle == "Finish and start", "another length is another timer")
        let b = SessionState.start(label: "Break", plannedDuration: 300, isBreak: true, at: t0)
        guard case .ask(let pb) = StartReplacement.decide(current: b, request: request("Reading"), now: t0.addingTimeInterval(120)) else { Issue.record(); return }
        #expect(pb.title == "Break · 2:00" && pb.finishTitle == "End break and start")
    }

    @Test func pausedOvertimeOpenEndedAndPrivateAllAsk() {
        var paused = SessionState.start(label: "P", plannedDuration: 25 * 60, at: t0)
        paused.pause(at: t0.addingTimeInterval(120))
        guard case .ask(let pp) = StartReplacement.decide(current: paused, request: request("A"), now: t0.addingTimeInterval(3600)) else { Issue.record(); return }
        #expect(pp.title == "P · 2:00", "focused time, not the hour spent paused")
        let over = SessionState.start(label: "O", plannedDuration: 60, at: t0)
        guard case .ask(let po) = StartReplacement.decide(current: over, request: request("A"), now: t0.addingTimeInterval(130)) else { Issue.record(); return }
        #expect(po.title == "O · 2:10")
        let open = SessionState.start(label: "", plannedDuration: nil, at: t0)
        guard case .ask(let pe) = StartReplacement.decide(current: open, request: request("A"), now: t0.addingTimeInterval(90)) else { Issue.record(); return }
        #expect(pe.title == "Focus · 1:30")
        var priv = SessionState.start(label: "Therapy", plannedDuration: 600, at: t0)
        priv.isPrivate = true
        guard case .ask(let pr) = StartReplacement.decide(current: priv, request: request("A"), now: t0.addingTimeInterval(90)) else { Issue.record(); return }
        #expect(pr.title.hasPrefix("Therapy"), "in the app the real name is fine")
    }

    @Test func unattendedFinishesUnlessAccidental() {
        let s = SessionState.start(label: "x", plannedDuration: 600, at: t0)
        #expect(StartReplacement.unattendedMode(current: nil, now: t0) == nil)
        #expect(StartReplacement.unattendedMode(current: s, now: t0.addingTimeInterval(2)) == .discard)
        #expect(StartReplacement.unattendedMode(current: s, now: t0.addingTimeInterval(60)) == .finish)
        var p = s
        p.isPrivate = true
        #expect(StartReplacement.replacedResult(finished: p, mode: .finish, started: request("Reading")) == "Finished “Focus session”, started “Reading”.")
        #expect(StartReplacement.replacedResult(finished: s, mode: .discard, started: request("Reading")) == nil)
        #expect(StartReplacement.replacedResult(finished: s, mode: .finish, started: .justFive) == "Finished “x”, started Just 5 minutes.")
    }
}

@Suite("Replace the running timer: app model")
struct ReplaceModelTests {
    private func setup(alarmOn: Bool = false, fake: FakeAlarmScheduler = FakeAlarmScheduler()) -> (AppModel, ManualTimeSource, CountingStore, CountingObserver) {
        let clock = ManualTimeSource(t0)
        let store = CountingStore()
        let d = TestSupport.freshDefaults()
        d.set(alarmOn, forKey: AppModel.Keys.alarmOnTimeUp)
        let controller = SessionController(timeSource: clock, store: store)
        let m = AppModel(container: HoraStore.inMemory(), controller: controller, defaults: d,
                         learning: LearningService(vectorizer: NoVectors()), widgetSnapshotURL: nil,
                         location: LocationService(provider: SimulatedLocationProvider(access: .notDetermined)),
                         schedulesSuggestions: false, liveActivitiesEnabled: false, alarmScheduler: fake,
                         loadHistoryInBackground: false, launchArguments: ["-skipIntro"])
        let observer = CountingObserver()
        controller.addObserver(observer)
        return (m, clock, store, observer)
    }

    @Test func finishAndStartIsOneTransition() throws {
        let (m, clock, store, observer) = setup()
        m.startSession(label: "Write thesis", minutes: 50, hueIndex: 3, symbol: "timer")
        let old = try #require(m.controller.state)
        clock.advance(20 * 60)
        let revision = m.learning.revision
        let saves = store.saves
        observer.calls.removeAll()

        let next = StartRequest(label: "Reading", minutes: 25, hueIndex: 0, symbol: "book")
        guard case .ask = m.startDecision(for: next) else { Issue.record("should ask"); return }
        #expect(m.start(next, replacing: .finish))

        #expect(store.saves - saves == 1, "the active-session file is written once")
        #expect(observer.calls.count == 1, "observers see one change")
        #expect(observer.calls.first??.label == "Reading")
        #expect(m.controller.state?.label == "Reading" && m.controller.state?.isRunning == true)
        let record = try #require(m.record(id: old.id))
        #expect(abs(record.focusedSeconds - 20 * 60) < 0.5, "saved exactly as Finish would")
        #expect(m.learning.revision == revision + 1, "one incremental learning update, no rebuild")
        #expect(m.summary == nil, "no detour through the summary")
        #expect(m.showFocus, "the new timer's Focus opens")
    }

    @Test func discardLogsNothing() throws {
        let (m, clock, _, _) = setup()
        m.startSession(label: "Oops", minutes: 25, hueIndex: 0, symbol: "timer")
        let old = try #require(m.controller.state)
        clock.advance(30)
        m.start(StartRequest(label: "Real", minutes: 25, hueIndex: 0, symbol: "timer"), replacing: .discard)
        #expect(m.record(id: old.id) == nil)
        #expect(try m.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 0)
        #expect(m.controller.state?.label == "Real")
    }

    @Test func withoutAnAnswerNothingIsReplaced() {
        let (m, clock, _, _) = setup()
        m.startSession(label: "A", minutes: 25, hueIndex: 0, symbol: "timer")
        clock.advance(120)
        m.showFocus = false
        let prompt = m.requestStart(StartRequest(label: "B", minutes: 5, hueIndex: 0, symbol: "timer"))
        #expect(prompt != nil)
        #expect(m.controller.state?.label == "A")
        m.startSession(label: "C", minutes: 5, hueIndex: 0, symbol: "timer")
        #expect(m.controller.state?.label == "A", "the plain start never replaces")
    }

    @Test func accidentalStartIsReplacedSilently() throws {
        let (m, clock, _, _) = setup()
        m.startSession(label: "Mis-tap", minutes: 25, hueIndex: 0, symbol: "timer")
        clock.advance(2)
        #expect(m.requestStart(StartRequest(label: "Meant", minutes: 25, hueIndex: 0, symbol: "timer")) == nil)
        #expect(m.controller.state?.label == "Meant")
        #expect(try m.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 0)
    }

    @Test func overtimeAlarmIsCancelledAndTheNewOneScheduledInOnePass() async {
        let fake = FakeAlarmScheduler()
        let (m, clock, _, _) = setup(alarmOn: true, fake: fake)
        m.startSession(label: "Old", minutes: 1, hueIndex: 0, symbol: "timer")
        await m.alarms.settle()
        let oldID = m.controller.state!.id
        #expect(fake.only?.id == oldID)
        clock.advance(90) // ringing: overtime, the alarm is kept
        m.controller.broadcast()
        await m.alarms.settle()
        #expect(fake.only?.id == oldID)
        let scheduled = fake.scheduleCount, cancelled = fake.cancelCount
        m.start(StartRequest(label: "New", minutes: 25, hueIndex: 0, symbol: "timer"), replacing: .finish)
        await m.alarms.settle()
        #expect(fake.only?.id == m.controller.state?.id)
        #expect(fake.cancelCount - cancelled == 1 && fake.scheduleCount - scheduled == 1, "one cancel, one schedule")
    }

    @Test func pausedBreakAndPrivateSessionsAreSavedAsFinishWould() throws {
        let (m, clock, _, _) = setup()
        m.startSession(label: "Secret", minutes: 25, hueIndex: 0, symbol: "timer", isPrivate: true)
        clock.advance(300)
        m.controller.pause()
        clock.advance(600)
        let secret = m.controller.state!.id
        m.start(StartRequest(label: "Next", minutes: 10, hueIndex: 0, symbol: "timer"), replacing: .finish)
        let r = try #require(m.record(id: secret))
        #expect(r.isPrivate && abs(r.focusedSeconds - 300) < 0.5 && abs(r.pausedSeconds - 600) < 0.5)

        clock.advance(60)
        m.finishActiveSession(present: false)
        m.startBreak()
        let breakID = m.controller.state!.id
        clock.advance(120)
        let samples = m.learning.sampleCount
        m.start(StartRequest(label: "Back to it", minutes: 25, hueIndex: 0, symbol: "timer"), replacing: .finish)
        #expect(m.record(id: breakID)?.isBreak == true)
        #expect(m.learning.sampleCount == samples, "a break is logged, never learned from")
    }

    @Test func intentsReplaceAndSaySo() throws {
        let (m, clock, _, _) = setup()
        let handler: any SessionCommandHandling = m
        _ = try handler.commandStart(label: "Write thesis", minutes: 50, quickStart: false)
        clock.advance(600)
        let reply = try handler.commandStart(label: "Reading", minutes: 25, quickStart: false)
        #expect(reply == "Finished “Write thesis”, started “Reading”.")
        #expect(m.controller.state?.label == "Reading")
        #expect(try m.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 1)
        #expect(m.summary == nil)
        clock.advance(600)
        let five = try handler.commandStart(label: "", minutes: 5, quickStart: true)
        #expect(five == "Finished “Reading”, started Just 5 minutes.")
        clock.advance(2)
        let quick = try handler.commandStartQuick(QuickStartList.defaults.entries[1])
        #expect(quick == "Started 15 min.", "a mis-tap seconds ago is just replaced")
        #expect(try m.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 2)
    }

    @Test func aReplaceInterruptedBeforeTheFileWasWrittenIsCleanedUpAtLaunch() throws {
        // The old session was archived, but the app died before the new one reached the
        // file: the file still holds the old (running) session.
        let container = HoraStore.inMemory()
        let running = SessionState.start(label: "Old", plannedDuration: 600, at: t0)
        var done = running
        done.finish(at: t0.addingTimeInterval(300))
        container.mainContext.insert(FocusSessionRecord(state: done))
        try container.mainContext.save()
        let m = TestSupport.model(clock: ManualTimeSource(t0.addingTimeInterval(400)), container: container,
                                  store: InMemoryActiveSessionStore(running))
        #expect(!m.controller.hasActiveSession)
        #expect(try m.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 1)
    }
}

struct LockControlTests {
    @Test func olderActivityStatesDecodeAndAskForUnlock() throws {
        let state = FocusActivityState(label: "Read", subtask: nil, phase: .running, clock: .countUp,
                                       anchor: Date(timeIntervalSinceReferenceDate: 0), frozenSeconds: 0,
                                       plannedSeconds: nil, isBreak: false, isQuickStart: false)
        #expect(state.lockControl == nil)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        json["lockControl"] = nil
        let old = try JSONDecoder().decode(FocusActivityState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old == state)
        var on = state
        on.lockControl = true
        #expect(try JSONDecoder().decode(FocusActivityState.self, from: JSONEncoder().encode(on)).lockControl == true)
    }
}
