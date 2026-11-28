import Foundation
import SwiftData
import Testing
@testable import Hora

// 1.2: the running timer syncs between devices (merge rules, takeover, "timer ended"
// notices, the synced settings and schema V5).

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func device(_ id: String, kind: String = "iPhone") -> DeviceTimerState {
    DeviceTimerState(device: id, deviceKind: kind)
}

private func session(_ label: String, at start: Date = t0, minutes: Double? = 25) -> SessionState {
    SessionState.start(label: label, plannedDuration: minutes.map { $0 * 60 }, at: start)
}

@Suite("Timer merge")
struct TimerMergeTests {
    @Test func aLocalStartIsVersionOneAndHeldHere() {
        var a = device("A")
        let x = session("Reading")
        a.recordLocal(x, now: t0)
        #expect(a.current?.version == ["A": 1])
        #expect(a.current?.holder == "A" && a.isHolding)
        let before = a
        a.recordLocal(x, now: t0.addingTimeInterval(5))
        #expect(a == before, "nothing changed, nothing recorded")
    }

    @Test func anotherDeviceAdoptsTheTimerWithoutHoldingIt() {
        var a = device("A")
        a.recordLocal(session("Reading"), now: t0)
        let r = TimerMerge.merge(local: device("B", kind: "iPad"), remotes: [a], now: t0)
        #expect(r.state.current == a.current)
        #expect(!r.state.isHolding)
        #expect(r.notices.isEmpty && r.toArchive.isEmpty)
    }

    @Test func anEditThatContainsTheOtherIsTakenWhole() {
        var a = device("A")
        var x = session("Reading")
        a.recordLocal(x, now: t0)
        var b = TimerMerge.merge(local: device("B"), remotes: [a], now: t0).state
        x.pause(at: t0.addingTimeInterval(60))
        b.recordLocal(x, now: t0.addingTimeInterval(60))
        #expect(TimerMerge.compare(b.current!.version, a.current!.version) == .ahead)
        let r = TimerMerge.merge(local: a, remotes: [b], now: t0.addingTimeInterval(61))
        #expect(r.state.current?.session.isPaused == true)
        #expect(r.state.current?.version == ["A": 1, "B": 1])
        #expect(r.state.current?.holder == "A", "pausing elsewhere doesn't move the Live Activity")
    }

    @Test func editsMadeApartKeepTheLaterTimelineAndEveryNote() {
        var a = device("A")
        let x = session("Reading")
        a.recordLocal(x, now: t0)
        var b = TimerMerge.merge(local: device("B"), remotes: [a], now: t0).state
        var onA = x, onB = x
        onA.addNote("from A", at: t0.addingTimeInterval(30))
        a.recordLocal(onA, now: t0.addingTimeInterval(30))
        onB.addNote("from B", at: t0.addingTimeInterval(40))
        onB.pause(at: t0.addingTimeInterval(50))
        b.recordLocal(onB, now: t0.addingTimeInterval(50))
        #expect(TimerMerge.compare(a.current!.version, b.current!.version) == .concurrent)

        let atA = TimerMerge.merge(local: a, remotes: [b], now: t0.addingTimeInterval(60)).state.current
        let atB = TimerMerge.merge(local: b, remotes: [a], now: t0.addingTimeInterval(60)).state.current
        #expect(atA?.session == atB?.session, "both devices reach the same timer")
        #expect(atA?.version == atB?.version)
        #expect(atA?.session.isPaused == true, "B edited later, so its pause stands")
        #expect(atA?.session.notes.map(\.text) == ["from A", "from B"])
    }

    @Test func finishedAnywhereStaysFinishedAndTheOtherDeviceIsTold() {
        var a = device("A", kind: "iPhone")
        var x = session("Reading")
        a.recordLocal(x, now: t0)
        var b = TimerMerge.merge(local: device("B", kind: "iPad"), remotes: [a], now: t0).state
        x.finish(at: t0.addingTimeInterval(600))
        b.recordLocal(x, now: t0.addingTimeInterval(600))
        b.recordLocal(nil, now: t0.addingTimeInterval(600))
        #expect(b.current == nil && b.ended.map(\.reason) == [.finished])

        let r = TimerMerge.merge(local: a, remotes: [b], now: t0.addingTimeInterval(700))
        #expect(r.state.current == nil)
        #expect(r.toArchive.isEmpty, "the device that finished it saved it")
        #expect(r.notices.map { $0.message(ownKind: "iPhone") } == ["“Reading” was finished on your iPad."])
        // B hears A's older "still running" row again: it stays ended.
        #expect(TimerMerge.merge(local: b, remotes: [a], now: t0.addingTimeInterval(700)).state.current == nil)
    }

    @Test func twoTimersStartedApartKeepTheLaterAndFileTheEarlier() throws {
        var a = device("A", kind: "iPhone"), b = device("B", kind: "iPad")
        let x = session("Reading", at: t0)
        let y = session("Email", at: t0.addingTimeInterval(300))
        a.recordLocal(x, now: t0)
        b.recordLocal(y, now: t0.addingTimeInterval(300))

        let atA = TimerMerge.merge(local: a, remotes: [b], now: t0.addingTimeInterval(900))
        #expect(atA.state.current?.session.id == y.id)
        let filed = try #require(atA.toArchive.first)
        #expect(filed.id == x.id && filed.finishedAt == t0.addingTimeInterval(300))
        #expect(filed.focused(at: t0.addingTimeInterval(900)) == 300, "nothing after the later start is counted")
        #expect(atA.notices.map { $0.message(ownKind: "iPhone") } == ["“Reading” ended because “Email” was started on your iPad."])
        #expect(atA.state.ended.first?.reason == .replaced)

        let atB = TimerMerge.merge(local: b, remotes: [a], now: t0.addingTimeInterval(900))
        #expect(atB.state.current?.session.id == y.id)
        #expect(atB.toArchive.isEmpty && atB.notices.isEmpty, "only the device that ran the earlier timer files it")
    }

    @Test func replacingATimerTellsTheOtherDeviceWhy() {
        var a = device("A", kind: "iPhone")
        let x = session("Reading")
        a.recordLocal(x, now: t0)
        var b = TimerMerge.merge(local: device("B", kind: "iPhone"), remotes: [a], now: t0).state
        var y = session("Private thing", at: t0.addingTimeInterval(120))
        y.isPrivate = true
        b.recordLocal(y, now: t0.addingTimeInterval(120))
        let r = TimerMerge.merge(local: a, remotes: [b], now: t0.addingTimeInterval(130))
        #expect(r.state.current?.session.id == y.id)
        let notice = r.notices.first
        #expect(notice?.message(ownKind: "iPhone") == "“Reading” ended because “Private thing” was started on your other iPhone.")
        #expect(notice?.message(ownKind: "iPhone", public: true) == "“Reading” ended because “Focus session” was started on your other iPhone.")
    }

    @Test func takingOverMovesTheHoldAndTheHighestClaimWins() {
        var a = device("A")
        var x = session("Reading")
        a.recordLocal(x, now: t0)
        var b = TimerMerge.merge(local: device("B"), remotes: [a], now: t0).state
        let took = b.claimHold()
        let tookAgain = b.claimHold()
        #expect(took && !tookAgain, "the second claim changes nothing")
        #expect(b.current?.version == a.current?.version, "a takeover is not an edit")
        var atA = TimerMerge.merge(local: a, remotes: [b], now: t0).state
        #expect(!atA.isHolding && atA.current?.holder == "B")
        // Resuming on A brings it back.
        x.pause(at: t0.addingTimeInterval(10))
        atA.recordLocal(x, now: t0.addingTimeInterval(10))
        #expect(!atA.isHolding)
        x.resume(at: t0.addingTimeInterval(20))
        atA.recordLocal(x, now: t0.addingTimeInterval(20))
        #expect(atA.isHolding && atA.current?.holderClaim == 3)
    }

    @Test func endingEarlyCutsTheTimelineButKeepsNotes() {
        var s = session("Reading")
        s.pause(at: t0.addingTimeInterval(100))
        s.resume(at: t0.addingTimeInterval(160))
        s.split(at: t0.addingTimeInterval(200), nextName: "Part two")
        s.addNote("later thought", at: t0.addingTimeInterval(400))
        s.pause(at: t0.addingTimeInterval(500))
        let cut = s.endedEarly(at: t0.addingTimeInterval(180))
        #expect(cut.isFinished && cut.finishedAt == t0.addingTimeInterval(180))
        #expect(cut.focused(at: .distantFuture) == 120)
        #expect(cut.paused(at: .distantFuture) == 60)
        #expect(cut.subtasks.count == 1 && cut.subtasks[0].focusedAtEnd == 120)
        #expect(cut.notes.count == 1)
        // Cut inside the first pause.
        let inPause = s.endedEarly(at: t0.addingTimeInterval(130))
        #expect(inPause.focused(at: .distantFuture) == 100 && inPause.paused(at: .distantFuture) == 30)
    }

    @Test func aTimerAlreadyInTheLogDoesNotComeBackAndOldEndsAreForgotten() {
        var a = device("A")
        let x = session("Reading")
        a.recordLocal(x, now: t0)
        let r = TimerMerge.merge(local: device("B"), remotes: [a], isArchived: { $0 == x.id }, now: t0)
        #expect(r.state.current == nil)

        var old = device("A")
        old.markEnded(UUID(), at: t0, reason: .finished)
        old.markEnded(UUID(), at: t0.addingTimeInterval(40 * 86_400), reason: .finished)
        #expect(TimerMerge.prune(old.ended, now: t0.addingTimeInterval(41 * 86_400)).count == 1)
    }

    @Test func settingsTakeTheLatestChangePerField() {
        let list = QuickStartList(entries: [QuickStartEntry(minutes: 10, hueIndex: 1)])
        let a = SyncedSettings(quickStarts: Stamped(value: list, at: t0.addingTimeInterval(10), by: "A"),
                               dailyTarget: Stamped(value: 120, at: t0, by: "A"))
        let b = SyncedSettings(quickStarts: nil, dailyTarget: Stamped(value: 240, at: t0.addingTimeInterval(5), by: "B"))
        let merged = SyncedSettings.merge([a, b])
        #expect(merged == SyncedSettings.merge([b, a]))
        #expect(merged.quickStarts?.value == list, "a device that never changed it doesn't overwrite it")
        #expect(merged.dailyTarget?.value == 240)
    }
}

// MARK: - Two devices

/// Two app models on their own stores; `deliver` stands in for iCloud by copying every
/// device row from one store to the other.
@MainActor
private struct TwoDevices {
    let clock = ManualTimeSource(t0)
    let phone: AppModel
    let pad: AppModel

    init() {
        phone = TestSupport.model(clock: clock, syncIdentity: SyncIdentity(id: "phone", kind: "iPhone"))
        pad = TestSupport.model(clock: clock, syncIdentity: SyncIdentity(id: "pad", kind: "iPad"))
    }

    func deliver(from: AppModel, to: AppModel) throws {
        let sender = from.timerSync.identity.id
        // iCloud keeps one record per row: the newer copy replaces the older one.
        for stale in try to.context.fetch(FetchDescriptor<DeviceRow>()) where stale.deviceID == sender { to.context.delete(stale) }
        for row in try from.context.fetch(FetchDescriptor<DeviceRow>()) where row.deviceID == sender {
            to.context.insert(DeviceRow(kind: row.kind, deviceID: row.deviceID, payload: row.payload, updatedAt: row.updatedAt))
        }
        try to.context.save()
        to.syncTimer()
    }
}

@Suite("Timer sync between devices")
@MainActor
struct TimerSyncDeviceTests {
    @Test func aTimerStartedOnOneDeviceRunsOnTheOtherAndCanBeTakenOver() throws {
        let d = TwoDevices()
        d.phone.startSession(label: "Reading", minutes: 25, hueIndex: 1, symbol: "book")
        try d.deliver(from: d.phone, to: d.pad)
        #expect(d.pad.controller.state?.id == d.phone.controller.state?.id)
        #expect(d.phone.timerSync.isHolding && !d.pad.timerSync.isHolding)
        #expect(d.pad.timerSync.heldElsewhere == "your iPhone")

        d.clock.advance(60)
        d.pad.controller.pause()
        try d.deliver(from: d.pad, to: d.phone)
        #expect(d.phone.controller.state?.isPaused == true)
        #expect(d.phone.timerSync.isHolding)

        d.pad.continueTimerHere()
        #expect(d.pad.timerSync.isHolding && d.pad.timerSync.heldElsewhere == nil)
        try d.deliver(from: d.pad, to: d.phone)
        #expect(!d.phone.timerSync.isHolding)
        #expect(d.phone.controller.state == d.pad.controller.state)
    }

    @Test func finishingOnOneDeviceEndsItOnTheOtherWithANotice() throws {
        let d = TwoDevices()
        d.phone.startSession(label: "Reading", minutes: 25, hueIndex: 1, symbol: "book")
        try d.deliver(from: d.phone, to: d.pad)
        d.clock.advance(600)
        d.pad.finishActiveSession(present: false)
        try d.deliver(from: d.pad, to: d.phone)
        #expect(!d.phone.controller.hasActiveSession)
        let notice = try #require(d.phone.endNotice)
        #expect(d.phone.endNoticeMessage(notice) == "“Reading” was finished on your iPad.")
        #expect(d.pad.endNotice == nil)
        #expect(try d.pad.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 1)
        #expect(try d.phone.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 0, "the log entry arrives with the history sync")
    }

    @Test func timersStartedApartResolveTheSameWayOnBothDevices() throws {
        let d = TwoDevices()
        d.phone.startSession(label: "Reading", minutes: 25, hueIndex: 1, symbol: "book")
        d.clock.advance(300)
        d.pad.startSession(label: "Email", minutes: 10, hueIndex: 2, symbol: "envelope")
        d.clock.advance(60)
        try d.deliver(from: d.pad, to: d.phone)
        try d.deliver(from: d.phone, to: d.pad)

        #expect(d.phone.controller.state?.label == "Email" && d.pad.controller.state?.label == "Email")
        #expect(d.phone.controller.state == d.pad.controller.state)
        let filed = try #require(try d.phone.context.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(filed.label == "Reading" && filed.finishedAt == t0.addingTimeInterval(300))
        #expect(abs(filed.focusedSeconds - 300) < 0.001)
        let notice = try #require(d.phone.endNotice)
        #expect(d.phone.endNoticeMessage(notice) == "“Reading” ended because “Email” was started on your iPad.")
        #expect(d.pad.endNotice == nil)
        #expect(!d.phone.timerSync.isHolding && d.pad.timerSync.isHolding)
        d.phone.dismissEndNotice()
        #expect(d.phone.endNotice == nil)
    }

    @Test func quickStartsAndTheDailyTargetFollow() throws {
        let d = TwoDevices()
        try d.deliver(from: d.pad, to: d.phone)
        let untouched = d.phone.quickStarts
        d.pad.dailyTargetMinutes = 180
        var list = d.pad.quickStarts
        list = QuickStartList(entries: Array(list.entries.dropLast()))
        d.pad.quickStarts = list
        try d.deliver(from: d.pad, to: d.phone)
        #expect(d.phone.dailyTargetMinutes == 180)
        #expect(d.phone.quickStarts == list && list != untouched)
        // Applying a synced value is not a new change: the other device isn't overwritten.
        d.clock.advance(10)
        try d.deliver(from: d.phone, to: d.pad)
        #expect(d.pad.dailyTargetMinutes == 180 && d.pad.quickStarts == list)
    }

    @Test func withSyncOffNothingIsWrittenAndThisDeviceHolds() throws {
        let model = TestSupport.model()
        model.startSession(label: "Reading", minutes: 25, hueIndex: 1, symbol: "book")
        #expect(!model.timerSync.isOn && model.timerSync.isHolding && model.timerSync.heldElsewhere == nil)
        #expect(try model.context.fetchCount(FetchDescriptor<DeviceRow>()) == 0)
    }

    @Test func theViewSurvivesARelaunch() throws {
        let clock = ManualTimeSource(t0)
        let container = HoraStore.inMemory()
        let store = InMemoryActiveSessionStore()
        let identity = SyncIdentity(id: "phone", kind: "iPhone")
        let first = TestSupport.model(clock: clock, container: container, store: store, syncIdentity: identity)
        first.startSession(label: "Reading", minutes: 25, hueIndex: 1, symbol: "book")
        first.controller.pause()
        let saved = first.timerSync.view
        #expect(saved.current?.version == ["phone": 2])
        let second = TestSupport.model(clock: clock, container: container, store: store, syncIdentity: identity)
        #expect(second.timerSync.view == saved, "same timer, no extra edit counted")
        #expect(try container.mainContext.fetchCount(FetchDescriptor<DeviceRow>()) == 1)
    }
}

// MARK: - Schema V5

@Suite("Schema V5", .serialized)
struct SchemaV5Tests {
    @Test func v4StoreMigratesToV5KeepingEverything() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("v4.store")
        let state = TestSupport.finishedState(label: "Write emails", start: t0)
        do {
            let schema = Schema(versionedSchema: HoraSchemaV4.self)
            let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            c.mainContext.insert(HoraSchemaV4.FocusSessionRecord(state: state))
            let card = HoraSchemaV4.TimerPreset(label: "Card", minutes: 20, hueIndex: 2, symbol: "book")
            card.alarmMode = 2
            c.mainContext.insert(card)
            try c.mainContext.save()
        }
        let setup = HoraStore.open(syncRequested: false, url: url)
        #expect(setup.storeError == nil)
        let ctx = setup.container.mainContext
        #expect(try ctx.fetch(FetchDescriptor<FocusSessionRecord>()).first?.id == state.id)
        #expect(try ctx.fetch(FetchDescriptor<TimerPreset>()).first?.alarmChoice == .off)
        #expect(try ctx.fetchCount(FetchDescriptor<DeviceRow>()) == 0)
        ctx.insert(DeviceRow(kind: "timer", deviceID: "phone", payload: Data([1]), updatedAt: t0))
        try ctx.save()
        let again = HoraStore.open(syncRequested: false, url: url)
        #expect(again.storeError == nil)
        #expect(try again.container.mainContext.fetch(FetchDescriptor<DeviceRow>()).first?.deviceID == "phone")
    }
}
