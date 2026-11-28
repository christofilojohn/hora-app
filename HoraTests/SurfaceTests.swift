import Foundation
import SwiftData
import Testing
@testable import Hora

// Live Activity / widget content and the App Intent command path.

@Suite("Live Activity content")
struct ActivityContentTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func runningCountdownAnchorsAtZero() {
        var s = SessionState.start(label: "Read", plannedDuration: 600, at: t0)
        s.pause(at: t0.addingTimeInterval(60))
        s.resume(at: t0.addingTimeInterval(180))
        let now = t0.addingTimeInterval(300)
        let c = FocusActivityState.make(from: s, now: now)
        #expect(c.phase == .running)
        #expect(c.clock == .countdown)
        // 180 s focused so far → zero is 420 s from now; the 120 s pause moved it later.
        #expect(c.anchor == now.addingTimeInterval(420))
        #expect(c.overtimeBeginsAt == c.anchor)
        #expect(c.progressStart == c.anchor.addingTimeInterval(-600))
    }

    @Test func pausedSessionIsFrozenAndStable() {
        var s = SessionState.start(label: "Read", plannedDuration: 600, at: t0)
        s.pause(at: t0.addingTimeInterval(100))
        let a = FocusActivityState.make(from: s, now: t0.addingTimeInterval(200))
        let b = FocusActivityState.make(from: s, now: t0.addingTimeInterval(5000))
        #expect(a.phase == .paused)
        #expect(a.frozenSeconds == 500)
        #expect(a.frozenFraction == 500.0 / 600.0)
        #expect(a.frozenCompletion == 1 - 500.0 / 600.0)
        #expect(a.overtimeBeginsAt == nil)
        #expect(a == b, "no update needed while nothing changes")
    }

    @Test func runningStateIsStableAcrossBroadcasts() {
        let s = SessionState.start(label: "Read", plannedDuration: 600, at: t0)
        let a = FocusActivityState.make(from: s, now: t0.addingTimeInterval(10.3))
        let b = FocusActivityState.make(from: s, now: t0.addingTimeInterval(250.7))
        #expect(a == b)
    }

    @Test func overtimeAndCountUpCountFromTheirStart() {
        let s = SessionState.start(label: "Write", plannedDuration: 600, at: t0)
        let over = FocusActivityState.make(from: s, now: t0.addingTimeInterval(700))
        #expect(over.clock == .overtime)
        #expect(over.anchor == t0.addingTimeInterval(600), "counts up from when overtime began")
        #expect(over.overtimeBeginsAt == nil)

        var open = SessionState.start(label: "", plannedDuration: nil, at: t0)
        open.split(at: t0.addingTimeInterval(30), nextName: "Draft")
        let up = FocusActivityState.make(from: open, now: t0.addingTimeInterval(90))
        #expect(up.clock == .countUp)
        #expect(up.anchor == t0)
        #expect(up.label == "Focus")
        #expect(up.subtask == "Draft")
    }

    @Test func breakSessionsSayBreak() {
        let s = SessionState.start(label: "", plannedDuration: 300, isBreak: true, at: t0)
        let c = FocusActivityState.make(from: s, now: t0)
        #expect(c.isBreak)
        #expect(c.label == "Break")
    }
}

@Suite("Widget snapshot")
struct WidgetSnapshotTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    @Test func todayResetsOnANewDayAndStreaksDontLinger() {
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let snap = WidgetSnapshot(day: day, todayFocusSeconds: 1800, streakDays: 4, dailyTargetMinutes: 60, active: nil)
        #expect(snap.focusSeconds(on: day.addingTimeInterval(3600), calendar: cal) == 1800)
        #expect(snap.focusSeconds(on: day.addingTimeInterval(86_400 + 60), calendar: cal) == 0)
        #expect(snap.streak(on: day.addingTimeInterval(86_400 + 60), calendar: cal) == 4, "focused that day, so still alive tomorrow")
        #expect(snap.streak(on: day.addingTimeInterval(2 * 86_400 + 60), calendar: cal) == 0)
        var idle = snap
        idle.todayFocusSeconds = 0
        #expect(idle.streak(on: day.addingTimeInterval(86_400 + 60), calendar: cal) == 0)
    }

    @Test func storeWritesOnlyChanges() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("w.json")
        let snap = WidgetSnapshot(day: Date(timeIntervalSince1970: 0), todayFocusSeconds: 60, streakDays: 1, dailyTargetMinutes: 0, active: nil)
        #expect(WidgetSnapshotStore.save(snap, to: url))
        #expect(!WidgetSnapshotStore.save(snap, to: url))
        #expect(WidgetSnapshotStore.load(from: url) == snap)
    }

    @Test func appPublishesTodayAndTheActiveSession() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("w.json")
        let clock = ManualTimeSource(.now)
        let controller = SessionController(timeSource: clock, store: InMemoryActiveSessionStore())
        let model = AppModel(container: HoraStore.inMemory(), controller: controller, defaults: TestSupport.freshDefaults(),
                             learning: LearningService(vectorizer: NoVectors()), widgetSnapshotURL: url,
                             liveActivitiesEnabled: false, loadHistoryInBackground: false, launchArguments: ["-skipIntro"])
        model.dailyTargetMinutes = 60
        model.startSession(label: "Read", minutes: 25, hueIndex: 2, symbol: "book")
        var snap = try #require(WidgetSnapshotStore.load(from: url))
        #expect(snap.active?.state.label == "Read")
        #expect(snap.dailyTargetMinutes == 60)
        clock.advance(600)
        model.finishActiveSession()
        snap = try #require(WidgetSnapshotStore.load(from: url))
        #expect(snap.active == nil)
        #expect(snap.todayFocusSeconds == 600)
    }
}

@Suite("App Intent commands")
struct IntentCommandTests {
    @Test func commandsDriveTheSameControllerAndArchive() throws {
        let clock = ManualTimeSource()
        let model = TestSupport.model(clock: clock)
        let handler: any SessionCommandHandling = model

        _ = try handler.commandStart(label: "Inbox", minutes: 15, quickStart: false)
        #expect(model.controller.state?.label == "Inbox")
        #expect(!model.showFocus, "intents don't pop UI over whatever the user is doing")

        clock.advance(60)
        _ = try handler.commandTogglePause()
        #expect(model.controller.state?.isPaused == true)
        clock.advance(60)
        _ = try handler.commandTogglePause()
        #expect(model.controller.state?.isRunning == true)
        _ = try handler.commandSplit()
        #expect(model.controller.state?.subtasks.count == 2)
        _ = try handler.commandParkThought("Call Sam")
        #expect(model.controller.state?.notes.map(\.text) == ["Call Sam"])
        clock.advance(600)
        let message = try handler.commandFinish()
        #expect(message.contains("11 min"))
        #expect(!model.controller.hasActiveSession)
        let record = try #require(try model.context.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(record.noteCount == 1)
        #expect(model.summary?.id == record.id, "summary waits for the next time the app is opened")
        #expect(throws: SessionCommandError.self) { try handler.commandTogglePause() }
    }

    @Test func fallbackWorksOnTheSharedFileAlone() async throws {
        // Without the app model (an intent running outside the app), commands still work
        // on the active-session file; the app archives the result when it next opens.
        let url = try TestSupport.tempDirectory().appendingPathComponent("a.json")
        let fallback = FileSessionCommands(store: FileActiveSessionStore(url: url))
        _ = try fallback.commandStart(label: "", minutes: 5, quickStart: true)
        _ = try fallback.commandTogglePause()
        _ = try fallback.commandParkThought("Later")
        await fallback.commandSettle()
        let reopened = try #require(FileActiveSessionStore(url: url).load())
        #expect(reopened.isQuickStart)
        #expect(reopened.isPaused)
        #expect(reopened.notes.map(\.text) == ["Later"])
        _ = try fallback.commandFinish()
        await fallback.commandSettle()
        #expect(FileActiveSessionStore(url: url).load()?.isFinished == true)

        // The app, launching on that file, archives it.
        let model = AppModel(container: HoraStore.inMemory(), controller: SessionController(store: FileActiveSessionStore(url: url)),
                             defaults: TestSupport.freshDefaults(), learning: LearningService(vectorizer: NoVectors()),
                             widgetSnapshotURL: nil, liveActivitiesEnabled: false, loadHistoryInBackground: false, launchArguments: ["-skipIntro"])
        #expect(try model.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 1)
        #expect(model.controller.state == nil)
    }
}
