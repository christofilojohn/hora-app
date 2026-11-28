import Foundation
import Testing
@testable import Hora

nonisolated final class ManualTimeSource: TimeSource, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { current = start }

    func now() -> Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
    func set(_ date: Date) { lock.withLock { current = date } }
}

@Suite("Session engine maths")
struct SessionStateTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func countdownWithPauseKeepsRemainingFrozen() {
        var s = SessionState.start(label: "Write", plannedDuration: 25 * 60, at: t0)
        #expect(s.isRunning)
        #expect(s.remaining(at: t0.addingTimeInterval(600)) == TimeInterval(15 * 60))

        s.pause(at: t0.addingTimeInterval(600))
        #expect(s.isPaused)
        // Ten minutes of pause don't touch the countdown…
        #expect(s.remaining(at: t0.addingTimeInterval(1200)) == TimeInterval(15 * 60))
        #expect(s.paused(at: t0.addingTimeInterval(1200)) == 600)
        // …but do lengthen the wall-clock span.
        #expect(s.wallElapsed(at: t0.addingTimeInterval(1200)) == 1200)

        s.resume(at: t0.addingTimeInterval(1200))
        #expect(s.focused(at: t0.addingTimeInterval(1500)) == 900)
        #expect(s.paused(at: t0.addingTimeInterval(1500)) == 600)
    }

    @Test func restartBeginsAgainFromNowAtTheOriginalLength() {
        var s = SessionState.start(label: "Write", plannedDuration: 25 * 60, at: t0)
        let id = s.id
        s.addNote("call back", at: t0.addingTimeInterval(60))
        s.pause(at: t0.addingTimeInterval(300))
        s.resume(at: t0.addingTimeInterval(400))
        s.split(at: t0.addingTimeInterval(500))
        s.keepGoing(addingMinutes: 60, at: t0.addingTimeInterval(600))

        let again = t0.addingTimeInterval(900)
        s.restart(at: again)
        #expect(s.id == id)
        #expect(s.isRunning)
        // The calendar event is written from `startedAt`, so it starts at the restart.
        #expect(s.startedAt == again)
        #expect(s.focused(at: again) == 0)
        #expect(s.paused(at: again) == 0)
        #expect(s.remaining(at: again) == TimeInterval(25 * 60))
        #expect(s.pauses.isEmpty)
        #expect(s.subtasks.count == 1)
        #expect(s.notes.map(\.text) == ["call back"])

        s.finish(at: again.addingTimeInterval(120))
        #expect(s.focused(at: again.addingTimeInterval(120)) == 120)
    }

    @Test func restartOfAnOpenEndedTimerStaysOpenEnded() {
        var s = SessionState.start(label: "", plannedDuration: nil, at: t0)
        s.restart(at: t0.addingTimeInterval(700))
        #expect(s.plannedDuration == nil)
        #expect(s.focused(at: t0.addingTimeInterval(760)) == 60)
    }

    @Test func sessionsSavedBeforeRestartExistedStillDecode() throws {
        let s = SessionState.start(label: "Old", plannedDuration: 600, at: t0)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder.hora.encode(s)) as? [String: Any])
        json["initialDuration"] = nil
        var old = try JSONDecoder.hora.decode(SessionState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.initialDuration == nil)
        old.restart(at: t0.addingTimeInterval(100))
        #expect(old.remaining(at: t0.addingTimeInterval(100)) == 600)
    }

    @Test func countdownEndDateMovesWithPauses() {
        var s = SessionState.start(label: "", plannedDuration: 10 * 60, at: t0)
        #expect(s.countdownEndDate(at: t0) == t0.addingTimeInterval(600))
        s.pause(at: t0.addingTimeInterval(120))
        #expect(s.countdownEndDate(at: t0.addingTimeInterval(130)) == nil)
        s.resume(at: t0.addingTimeInterval(420))
        #expect(s.countdownEndDate(at: t0.addingTimeInterval(420)) == t0.addingTimeInterval(900))
    }

    @Test func overtimeRunsPastZeroAndFreezesOnFinish() {
        var s = SessionState.start(label: "Email", plannedDuration: 5 * 60, at: t0)
        let at7 = t0.addingTimeInterval(7 * 60)
        #expect(s.isOvertime(at: at7))
        #expect(s.remaining(at: at7) == -120)
        #expect(s.overtime(at: at7) == 120)
        #expect(s.remainingFraction(at: at7) == 0)
        #expect(s.countdownEndDate(at: at7) == nil)

        s.finish(at: at7)
        #expect(s.isFinished)
        #expect(!s.isRunning && !s.isPaused)
        // Nothing moves after finishing.
        let later = t0.addingTimeInterval(3600)
        #expect(s.focused(at: later) == 420)
        #expect(s.overtime(at: later) == 120)
        #expect(s.wallElapsed(at: later) == 420)
    }

    @Test func overtimeIsMeasuredInFocusedTimeNotWallTime() {
        var s = SessionState.start(label: "", plannedDuration: 600, at: t0)
        s.pause(at: t0.addingTimeInterval(300))
        s.resume(at: t0.addingTimeInterval(900))
        // 15 min wall, 10 min focused: exactly at zero, not in overtime yet by 5 min.
        let t = t0.addingTimeInterval(900 + 300)
        #expect(s.focused(at: t) == 600)
        #expect(s.overtime(at: t) == 0)
        #expect(s.overtime(at: t.addingTimeInterval(90)) == 90)
    }

    @Test func splitsMeasureFocusedTimePerSubtask() {
        var s = SessionState.start(label: "Thesis", plannedDuration: nil, at: t0)
        s.split(at: t0.addingTimeInterval(300), nextName: "Draft")          // part 1: 5 min
        s.pause(at: t0.addingTimeInterval(500))                              // draft: 200 s so far
        s.resume(at: t0.addingTimeInterval(1100))                            // 10 min pause
        s.split(at: t0.addingTimeInterval(1200), nextName: "Edit")          // draft: 300 s
        s.finish(at: t0.addingTimeInterval(1500))                            // edit: 300 s

        #expect(s.subtasks.map(\.name) == ["", "Draft", "Edit"])
        let end = s.finishedAt!
        #expect(s.subtasks.map { s.focused(of: $0, at: end) } == [300, 300, 300])
        #expect(s.subtasks.reduce(0) { $0 + s.focused(of: $1, at: end) } == s.focused(at: end))
        #expect(s.paused(at: end) == 600)
        #expect(s.hasMeaningfulSubtasks)
    }

    @Test func splitWhilePausedStartsNextSubtaskWithoutTime() {
        var s = SessionState.start(label: "", plannedDuration: nil, at: t0)
        s.pause(at: t0.addingTimeInterval(60))
        s.split(at: t0.addingTimeInterval(120))
        let live = s.subtasks[1]
        #expect(s.focused(of: live, at: t0.addingTimeInterval(500)) == 0)
        s.resume(at: t0.addingTimeInterval(500))
        #expect(s.focused(of: s.subtasks[1], at: t0.addingTimeInterval(530)) == 30)
    }

    @Test func finishWhilePausedClosesThePause() {
        var s = SessionState.start(label: "", plannedDuration: 600, at: t0)
        s.pause(at: t0.addingTimeInterval(100))
        s.setPauseReason(.interrupted)
        s.finish(at: t0.addingTimeInterval(400))
        #expect(s.pauses.count == 1)
        #expect(s.pauses[0].end == t0.addingTimeInterval(400))
        #expect(s.pauses[0].reason == .interrupted)
        #expect(s.paused(at: .distantFuture) == 300)
        #expect(s.focused(at: .distantFuture) == 100)
    }

    @Test func clockGoingBackwardsNeverProducesNegativeTime() {
        var s = SessionState.start(label: "", plannedDuration: 600, at: t0)
        s.pause(at: t0.addingTimeInterval(200))
        s.resume(at: t0.addingTimeInterval(100)) // device clock jumped back
        #expect(s.focused(at: t0.addingTimeInterval(50)) == 200)
        #expect(s.paused(at: t0.addingTimeInterval(50)) == 0)
        #expect(s.focused(at: t0.addingTimeInterval(260)) == 260)
    }

    @Test func doublePauseAndResumeAreIgnored() {
        var s = SessionState.start(label: "", plannedDuration: nil, at: t0)
        s.resume(at: t0.addingTimeInterval(5))
        s.pause(at: t0.addingTimeInterval(10))
        s.pause(at: t0.addingTimeInterval(20))
        #expect(s.runs.count == 1)
        #expect(s.pauses.count == 1)
        #expect(s.remaining(at: t0) == nil)
    }

    @Test func keepGoingExtendsOrOpensTheSession() {
        var s = SessionState.start(label: "", plannedDuration: 300, isQuickStart: true, at: t0)
        let t = t0.addingTimeInterval(330)
        #expect(s.isOvertime(at: t))
        s.keepGoing(addingMinutes: 10, at: t)
        #expect(s.remaining(at: t) == 600)
        s.keepGoing(addingMinutes: nil, at: t)
        #expect(s.plannedDuration == nil)
        #expect(!s.isOvertime(at: t.addingTimeInterval(10_000)))
    }

    @Test func stateRoundTripsThroughJSON() throws {
        var s = SessionState.start(label: "Read", plannedDuration: 900, hueIndex: 4, symbol: "book", at: t0)
        s.split(at: t0.addingTimeInterval(100), nextName: "Ch. 2")
        s.pause(at: t0.addingTimeInterval(200))
        s.setPauseReason(.takingBreak)
        s.addNote("Buy milk", at: t0.addingTimeInterval(210))
        let data = try JSONEncoder.hora.encode(s)
        let back = try JSONDecoder.hora.decode(SessionState.self, from: data)
        #expect(back == s)
    }
}

@Suite("Session controller")
struct SessionControllerTests {
    @Test func restoresRunningSessionAfterRelaunch() {
        let clock = ManualTimeSource()
        let store = InMemoryActiveSessionStore()
        let start = clock.now()

        let first = SessionController(timeSource: clock, store: store)
        first.start(label: "Deep work", plannedMinutes: 50, hueIndex: 3, symbol: "brain")
        clock.advance(10 * 60)
        first.pause()
        clock.advance(5 * 60)
        first.resume()
        clock.advance(60)
        first.split(nextName: "Part B")

        // App is killed. Two hours later it's relaunched with the same store.
        clock.advance(2 * 3600)
        let relaunched = SessionController(timeSource: clock, store: store)
        let s = try! #require(relaunched.state)
        let now = clock.now()
        #expect(s.isRunning)
        #expect(s.label == "Deep work")
        #expect(s.startedAt == start)
        #expect(s.focused(at: now) == 11 * 60 + 2 * 3600)
        #expect(s.paused(at: now) == 5 * 60)
        #expect(s.subtasks.count == 2)
        #expect(s.isOvertime(at: now))
        #expect(relaunched.hasActiveSession)
    }

    @Test func restoresPausedSessionFromFileStore() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hora-test-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = ManualTimeSource()

        let a = SessionController(timeSource: clock, store: FileActiveSessionStore(url: url))
        a.start(label: "Read", plannedMinutes: 25, hueIndex: 0, symbol: "book")
        clock.advance(300)
        a.pause()
        a.setPauseReason(.distracted)
        a.flushPersistence() // the app flushes when it goes to the background

        clock.advance(4 * 3600)
        let b = SessionController(timeSource: clock, store: FileActiveSessionStore(url: url))
        let s = try #require(b.state)
        #expect(s.isPaused)
        #expect(s.focused(at: clock.now()) == 300)
        #expect(s.remaining(at: clock.now()) == TimeInterval(20 * 60))
        #expect(s.pauses.last?.reason == .distracted)
    }

    @Test func onlyOneActiveSessionAtATime() {
        let clock = ManualTimeSource()
        let c = SessionController(timeSource: clock, store: InMemoryActiveSessionStore())
        #expect(c.start(label: "A", plannedMinutes: 5, hueIndex: 0, symbol: "timer") != nil)
        #expect(c.start(label: "B", plannedMinutes: 5, hueIndex: 0, symbol: "timer") == nil)
        #expect(c.state?.label == "A")
    }

    @Test func finishedSessionStaysPersistedUntilCleared() {
        let clock = ManualTimeSource()
        let store = InMemoryActiveSessionStore()
        let c = SessionController(timeSource: clock, store: store)
        c.start(label: "A", plannedMinutes: nil, hueIndex: 0, symbol: "timer")
        clock.advance(90)
        let done = c.finish()
        #expect(done?.isFinished == true)
        #expect(store.load()?.isFinished == true)
        #expect(!c.hasActiveSession)
        c.clearFinished()
        #expect(store.load() == nil)
        #expect(c.state == nil)
    }

    @Test func reachedZeroFiresOnceAndChimesFollowFocusedTime() {
        let clock = ManualTimeSource()
        let c = SessionController(timeSource: clock, store: InMemoryActiveSessionStore())
        var events: [SessionEvent] = []
        c.onEvent = { events.append($0) }
        c.chimeIntervalMinutes = 5
        c.start(label: "", plannedMinutes: 12, hueIndex: 0, symbol: "timer")

        for _ in 0..<(15 * 2) { clock.advance(30); c.tick() }
        #expect(events == [.intervalChime(minutes: 5), .intervalChime(minutes: 10), .reachedZero, .intervalChime(minutes: 15)])

        // Paused time doesn't chime.
        c.pause()
        for _ in 0..<20 { clock.advance(30); c.tick() }
        #expect(events.count == 4)
    }

    @Test func restoredSessionDoesNotReplayPastEvents() {
        let clock = ManualTimeSource()
        let store = InMemoryActiveSessionStore()
        let a = SessionController(timeSource: clock, store: store)
        a.start(label: "", plannedMinutes: 5, hueIndex: 0, symbol: "timer")
        clock.advance(600)

        let b = SessionController(timeSource: clock, store: store)
        var events: [SessionEvent] = []
        b.onEvent = { events.append($0) }
        b.tick()
        #expect(events.isEmpty)
    }

    @Test func quickStartReportsItsOwnEvent() {
        let clock = ManualTimeSource()
        let c = SessionController(timeSource: clock, store: InMemoryActiveSessionStore())
        var events: [SessionEvent] = []
        c.onEvent = { events.append($0) }
        c.start(label: "", plannedMinutes: 5, hueIndex: 0, symbol: "leaf", isQuickStart: true)
        clock.advance(301)
        c.tick()
        #expect(events == [.quickStartElapsed])
        c.keepGoing(addingMinutes: 10)
        #expect(c.state?.isQuickStart == false)
        #expect(c.state?.remaining(at: clock.now()) == 600)
    }

    @Test func observersAreToldAboutEveryChange() {
        final class Spy: SessionObserver {
            var ends: [Date?] = []
            func sessionDidChange(_ state: SessionState?, now: Date) { ends.append(state?.countdownEndDate(at: now)) }
        }
        let clock = ManualTimeSource()
        let c = SessionController(timeSource: clock, store: InMemoryActiveSessionStore())
        let spy = Spy()
        c.addObserver(spy)
        let t0 = clock.now()
        c.start(label: "", plannedMinutes: 10, hueIndex: 0, symbol: "timer")
        clock.advance(60); c.pause()
        clock.advance(120); c.resume()
        #expect(spy.ends == [nil, t0.addingTimeInterval(600), nil, t0.addingTimeInterval(720)])
    }
}

@Suite("Session report")
struct SessionReportTests {
    @Test func notesListSubtasksReasonsAndParkingLot() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var s = SessionState.start(label: "Thesis", plannedDuration: 1500, at: t0)
        s.renameSubtask(s.subtasks[0].id, to: "Outline")
        s.split(at: t0.addingTimeInterval(600), nextName: "Draft")
        s.pause(at: t0.addingTimeInterval(900))
        s.setPauseReason(.takingBreak)
        s.resume(at: t0.addingTimeInterval(1500))
        s.addNote("Email Sam", at: t0.addingTimeInterval(1600))
        s.finish(at: t0.addingTimeInterval(2400))

        let notes = SessionReport.notes(for: s)
        #expect(notes.contains("Focused: 30 min"))
        #expect(notes.contains("Paused: 10 min (1 pause)"))
        #expect(notes.contains("Overtime: 5 min"))
        #expect(notes.contains("• Outline — 10 min"))
        #expect(notes.contains("• Draft — 20 min"))
        #expect(notes.contains("break ×1"))
        #expect(notes.contains("• Email Sam"))
    }
}
