import Foundation
import Testing
@testable import Hora

/// AlarmKit stand-in: holds alarms by id, like the system does.
final class FakeAlarmScheduler: AlarmScheduling {
    var access: AlarmAccess
    var accessAfterRequest: AlarmAccess = .authorized
    private(set) var alarms: [UUID: AlarmPlan] = [:]
    /// Alarms "left in the system" by an earlier run (fire dates only).
    var leftovers: [ScheduledAlarm] = []
    private(set) var scheduleCount = 0
    private(set) var cancelCount = 0
    var failSchedules = false

    init(access: AlarmAccess = .authorized) { self.access = access }

    func requestAccess() async -> AlarmAccess {
        if access == .notDetermined { access = accessAfterRequest }
        return access
    }

    func scheduled() -> [ScheduledAlarm] {
        leftovers + alarms.values.map { ScheduledAlarm(id: $0.id, fireDate: $0.fireDate) }
    }

    func schedule(_ plan: AlarmPlan) async throws {
        if failSchedules { throw CancellationError() }
        scheduleCount += 1
        alarms[plan.id] = plan
    }

    func cancel(_ id: UUID) {
        cancelCount += 1
        alarms[id] = nil
        leftovers.removeAll { $0.id == id }
    }

    var only: AlarmPlan? {
        #expect(alarms.count + leftovers.count <= 1, "never more than one alarm")
        return alarms.values.first
    }
}

@Suite("Alarm planner")
struct AlarmPlannerTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func plan(_ s: SessionState?, at t: Date, enabled: Bool = true, access: AlarmAccess = .authorized) -> AlarmPlan? {
        AlarmPlanner.plan(for: s, enabled: enabled, access: access, now: t)
    }

    @Test func aFiredAlarmIsKeptWhileTheSessionRunsOn() {
        var s = SessionState.start(label: "Write thesis", plannedDuration: 25 * 60, at: t0)
        let applied = plan(s, at: t0.addingTimeInterval(60))
        func target(_ t: TimeInterval) -> AlarmPlan? {
            AlarmPlanner.target(for: s, enabled: true, access: .authorized, now: t0.addingTimeInterval(t), applied: applied)
        }
        // The last second before zero, zero itself, and overtime: the alarm must not be cancelled.
        #expect(target(25 * 60 - 0.5) == applied)
        #expect(target(25 * 60) == applied)
        #expect(target(25 * 60 + 40) == applied)
        // Nothing to keep if no alarm was applied, or it belongs to another session.
        #expect(AlarmPlanner.target(for: s, enabled: true, access: .authorized, now: t0.addingTimeInterval(25 * 60 + 40), applied: nil) == nil)
        // Pausing in overtime clears it.
        s.pause(at: t0.addingTimeInterval(25 * 60 + 50))
        #expect(target(25 * 60 + 55) == nil)
    }

    @Test func startPlansOneAlarmAtThePlannedEnd() {
        let s = SessionState.start(label: "Write thesis", plannedDuration: 25 * 60, at: t0)
        let p = plan(s, at: t0.addingTimeInterval(60))
        #expect(p?.id == s.id)
        #expect(p?.fireDate == t0.addingTimeInterval(25 * 60))
        #expect(p?.title == "Write thesis")
    }

    @Test func pauseClearsItAndResumeMovesItByThePause() {
        var s = SessionState.start(label: "x", plannedDuration: 10 * 60, at: t0)
        s.pause(at: t0.addingTimeInterval(120))
        #expect(plan(s, at: t0.addingTimeInterval(200)) == nil)
        s.resume(at: t0.addingTimeInterval(420))
        #expect(plan(s, at: t0.addingTimeInterval(420))?.fireDate == t0.addingTimeInterval(900))
    }

    @Test func extendingMovesItAndOvertimeHasNone() {
        var s = SessionState.start(label: "x", plannedDuration: 5 * 60, at: t0)
        let over = t0.addingTimeInterval(6 * 60)
        #expect(plan(s, at: over) == nil, "already past zero: overtime just goes on")
        s.keepGoing(addingMinutes: 10, at: over)
        #expect(plan(s, at: over)?.fireDate == over.addingTimeInterval(10 * 60))
        s.keepGoing(addingMinutes: nil, at: over)
        #expect(plan(s, at: over) == nil, "open-ended now")
    }

    @Test func finishedAndOpenEndedHaveNone() {
        var s = SessionState.start(label: "x", plannedDuration: 25 * 60, at: t0)
        s.finish(at: t0.addingTimeInterval(60))
        #expect(plan(s, at: t0.addingTimeInterval(61)) == nil)
        let open = SessionState.start(label: "x", plannedDuration: nil, at: t0)
        #expect(plan(open, at: t0) == nil)
        #expect(plan(nil, at: t0) == nil)
    }

    @Test func offOrNotAllowedHasNone() {
        let s = SessionState.start(label: "x", plannedDuration: 25 * 60, at: t0)
        #expect(plan(s, at: t0, enabled: false) == nil)
        #expect(plan(s, at: t0, access: .denied) == nil)
        #expect(plan(s, at: t0, access: .notDetermined) == nil)
        #expect(plan(s, at: t0, access: .unsupported) == nil)
    }

    @Test func privateBreakAndQuickStartUsePublicCopy() {
        var s = SessionState.start(label: "Therapy notes", plannedDuration: 25 * 60, at: t0)
        s.isPrivate = true
        #expect(plan(s, at: t0)?.title == "Focus session")
        let b = SessionState.start(label: "Break", plannedDuration: 5 * 60, isBreak: true, at: t0)
        #expect(plan(b, at: t0)?.title == "Break's up")
        let q = SessionState.start(label: "", plannedDuration: 5 * 60, isQuickStart: true, at: t0)
        #expect(plan(q, at: t0)?.title == "Five minutes done")
        let unnamed = SessionState.start(label: "  ", plannedDuration: 5 * 60, at: t0)
        #expect(plan(unnamed, at: t0)?.title == "Focus")
    }

    @Test func endDriftUnderASecondIsTheSameAlarm() {
        let s = SessionState.start(label: "x", plannedDuration: 25 * 60, at: t0.addingTimeInterval(0.4))
        let a = plan(s, at: t0.addingTimeInterval(1))!
        var b = a
        b.fireDate += 0.6
        #expect(a.matches(b))
        b.fireDate += 1
        #expect(!a.matches(b))
    }
}

@Suite("Alarm service")
struct AlarmServiceTests {
    private func model(_ fake: FakeAlarmScheduler, clock: ManualTimeSource = ManualTimeSource(),
                       store: InMemoryActiveSessionStore = InMemoryActiveSessionStore(), on: Bool = true) -> AppModel {
        let defaults = TestSupport.freshDefaults()
        defaults.set(on, forKey: AppModel.Keys.alarmOnTimeUp)
        return TestSupport.model(clock: clock, defaults: defaults, alarmScheduler: fake, store: store)
    }

    @Test func followsTheSessionThroughPauseResumeExtendAndFinish() async {
        let fake = FakeAlarmScheduler()
        let clock = ManualTimeSource()
        let m = model(fake, clock: clock)
        m.startSession(label: "Write", minutes: 25, hueIndex: 4, symbol: "timer")
        await m.alarms.settle()
        let id = m.controller.state!.id
        #expect(fake.only?.id == id)
        #expect(fake.only?.fireDate == clock.now().addingTimeInterval(25 * 60))
        #expect(fake.only?.hueIndex == 4)

        clock.advance(60)
        m.controller.pause()
        await m.alarms.settle()
        #expect(fake.only == nil)

        clock.advance(300)
        m.controller.resume()
        await m.alarms.settle()
        #expect(fake.only?.fireDate == clock.now().addingTimeInterval(24 * 60))

        // Unrelated changes don't touch the alarm.
        let scheduled = fake.scheduleCount
        m.controller.addNote("thought")
        m.controller.split()
        await m.alarms.settle()
        #expect(fake.scheduleCount == scheduled)

        // Renaming changes the alert's title.
        m.controller.setLabel("Write chapter 2")
        await m.alarms.settle()
        #expect(fake.only?.title == "Write chapter 2")

        m.controller.keepGoing(addingMinutes: 40)
        await m.alarms.settle()
        #expect(fake.only?.fireDate == clock.now().addingTimeInterval(40 * 60))

        m.finishActiveSession(present: false)
        await m.alarms.settle()
        #expect(fake.only == nil)
    }

    @Test func openEndedSessionsGetNoneAndPrivateOnesStayNeutral() async {
        let fake = FakeAlarmScheduler()
        let m = model(fake)
        m.startSession(label: "Read", minutes: nil, hueIndex: 0, symbol: "book")
        await m.alarms.settle()
        #expect(fake.only == nil)
        m.finishActiveSession(present: false)
        m.startSession(label: "Therapy notes", minutes: 25, hueIndex: 0, symbol: "book", isPrivate: true)
        await m.alarms.settle()
        #expect(fake.only?.title == "Focus session")
    }

    @Test func turningTheSettingOffOrDeletingEverythingCancels() async {
        let fake = FakeAlarmScheduler()
        let m = model(fake)
        m.startSession(label: "x", minutes: 25, hueIndex: 0, symbol: "timer")
        await m.alarms.settle()
        #expect(fake.only != nil)
        m.alarmOnTimeUp = false
        await m.alarms.settle()
        #expect(fake.only == nil)
        #expect(!m.alarms.covers(m.controller.state!, now: m.controller.timeSource.now()))
        m.alarmOnTimeUp = true
        await m.alarms.settle()
        #expect(fake.only != nil)
        m.deleteAllData()
        await m.alarms.settle()
        #expect(fake.only == nil)
    }

    @Test func relaunchAdoptsItsOwnAlarmAndClearsLeftovers() async {
        let clock = ManualTimeSource()
        let s = SessionState.start(label: "Write", plannedDuration: 25 * 60, at: clock.now().addingTimeInterval(-60))
        let fake = FakeAlarmScheduler()
        let stale = UUID()
        fake.leftovers = [ScheduledAlarm(id: stale, fireDate: clock.now()),
                          ScheduledAlarm(id: s.id, fireDate: s.countdownEndDate(at: clock.now()))]
        let m = model(fake, clock: clock, store: InMemoryActiveSessionStore(s))
        await m.alarms.settle()
        #expect(!fake.leftovers.contains { $0.id == stale }, "an alarm from an earlier session is cancelled")
        #expect(fake.leftovers.map(\.id) == [s.id], "its own alarm is kept as it is")
        #expect(fake.scheduleCount == 0)
        _ = m
    }

    @Test func relaunchFixesAnAlarmWithTheWrongTime() async {
        let clock = ManualTimeSource()
        let s = SessionState.start(label: "Write", plannedDuration: 25 * 60, at: clock.now().addingTimeInterval(-60))
        let fake = FakeAlarmScheduler()
        fake.leftovers = [ScheduledAlarm(id: s.id, fireDate: clock.now().addingTimeInterval(5))]
        let m = model(fake, clock: clock, store: InMemoryActiveSessionStore(s))
        await m.alarms.settle()
        #expect(fake.leftovers.isEmpty)
        #expect(fake.only?.fireDate == s.countdownEndDate(at: clock.now()))
        _ = m
    }

    @Test func relaunchWithASessionPausedElsewhereCancels() async {
        let clock = ManualTimeSource()
        var s = SessionState.start(label: "Write", plannedDuration: 25 * 60, at: clock.now().addingTimeInterval(-600))
        s.pause(at: clock.now().addingTimeInterval(-300)) // paused while the app was away
        let fake = FakeAlarmScheduler()
        fake.leftovers = [ScheduledAlarm(id: s.id, fireDate: clock.now().addingTimeInterval(900))]
        let m = model(fake, clock: clock, store: InMemoryActiveSessionStore(s))
        await m.alarms.settle()
        #expect(fake.scheduled().isEmpty, "paused: no alarm")
        _ = m
    }

    @Test func aFailedAlarmLetsTheNotificationStepIn() async {
        let fake = FakeAlarmScheduler()
        fake.failSchedules = true
        let m = model(fake)
        var changes = 0
        m.alarms.onCoverageChanged = { changes += 1 }
        m.startSession(label: "x", minutes: 25, hueIndex: 0, symbol: "timer")
        await m.alarms.settle()
        let s = m.controller.state!
        #expect(fake.only == nil)
        #expect(changes == 1)
        #expect(!m.alarms.covers(s, now: m.controller.timeSource.now()), "the plain notification is used instead")
    }

    @Test func coversOnlyWhenOnAndAllowed() async {
        let fake = FakeAlarmScheduler(access: .denied)
        let m = model(fake)
        m.startSession(label: "x", minutes: 25, hueIndex: 0, symbol: "timer")
        await m.alarms.settle()
        let s = m.controller.state!
        let now = m.controller.timeSource.now()
        #expect(!m.alarms.covers(s, now: now))
        #expect(fake.only == nil)
        fake.access = .authorized
        m.sceneDidBecomeActive()
        await m.alarms.settle()
        #expect(m.alarms.covers(s, now: now))
        #expect(fake.only?.id == s.id)
    }

    @Test func theCardTurnsItOnAfterAsking() async {
        let fake = FakeAlarmScheduler(access: .notDetermined)
        let m = model(fake, on: false)
        m.requestAlarmOnTimeUp(true)
        #expect(m.explainers.current?.id == .alarm)
        m.performExplainerAction(ExplainerCatalogue.explainer(.alarm))
        for _ in 0..<20 where !m.alarmOnTimeUp { await Task.yield() }
        #expect(m.alarmOnTimeUp)
        #expect(m.alarms.access == .authorized)
    }

    @Test func unsupportedLeavesItOff() async {
        let fake = FakeAlarmScheduler(access: .unsupported)
        let m = model(fake, on: false)
        #expect(!m.alarms.isSupported)
        m.performExplainerAction(ExplainerCatalogue.explainer(.alarm))
        for _ in 0..<20 where m.banner == nil { await Task.yield() }
        #expect(!m.alarmOnTimeUp)
    }
}
