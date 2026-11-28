import Foundation
import SwiftData
import Testing
@testable import Hora

// 1.1: the Apple Watch companion — wire format, the watch's face mapping, and the phone's
// side of the link (commands, dedup, throttle) with a fake WatchConnectivity transport.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@MainActor
private final class FakeWatchTransport: WatchTransport {
    var canSend = true
    var isReachable = true
    var isComplicationEnabled = false
    var onCommand: ((Data, ((Data) -> Void)?) -> Void)?
    var onStateChange: (() -> Void)?
    private(set) var contexts: [WatchContext] = []
    private(set) var messages: [WatchContext] = []
    private(set) var complications: [WatchContext] = []
    private(set) var activated = false

    func activate() { activated = true }
    func updateContext(_ data: Data) { contexts.append(WatchWire.decode(WatchContext.self, from: data)!) }
    func sendMessage(_ data: Data) { messages.append(WatchWire.decode(WatchContext.self, from: data)!) }
    func transferComplication(_ data: Data) { complications.append(WatchWire.decode(WatchContext.self, from: data)!) }

    /// As if the watch sent `command` as a message (with a reply) or as queued user info.
    @discardableResult
    func deliver(_ command: WatchCommand, asMessage: Bool = true) -> WatchReply? {
        let data = WatchWire.encode(command)!
        var reply: WatchReply?
        onCommand?(data, asMessage ? { reply = WatchWire.decode(WatchReply.self, from: $0) } : nil)
        return reply
    }
}

@MainActor
private func linked(canSend: Bool = true) -> (AppModel, ManualTimeSource, FakeWatchTransport, WatchLink) {
    let clock = ManualTimeSource(t0)
    let m = TestSupport.model(clock: clock)
    let transport = FakeWatchTransport()
    transport.canSend = canSend
    let link = WatchLink(model: m, transport: transport, minimumInterval: 0.5, handler: { m })
    m.watchLink = link
    m.controller.addObserver(link)
    return (m, clock, transport, link)
}

private func session(_ s: SessionState, at now: Date) -> WatchSession { WatchSession.make(from: s, now: now) }

// MARK: - Wire format

@Suite("Watch wire format")
struct WatchWireTests {
    @Test func contextRoundTripsThroughAWatchConnectivityDictionary() throws {
        var s = SessionState.start(label: "Write", plannedDuration: 1500, hueIndex: 3, symbol: "pencil", at: t0)
        s.split(at: t0.addingTimeInterval(60), nextName: "Intro")
        let context = WatchContext(revision: t0.addingTimeInterval(61), session: session(s, at: t0.addingTimeInterval(61)),
                                   starts: [WatchStart(kind: .card, ref: UUID(), title: "Deep work", minutes: 50, hueIndex: 3, symbol: "brain"),
                                            WatchStart(kind: .quick, ref: UUID(), title: "", minutes: nil, hueIndex: 8, symbol: "infinity"),
                                            .justFive],
                                   handled: [UUID()])
        let dict = WatchWire.dictionary(context)
        #expect(dict.keys.sorted() == [WatchWire.key])
        let back = try #require(WatchWire.decode(WatchContext.self, fromDictionary: dict))
        #expect(back == context)
        #expect(back.v == WatchWire.version)
    }

    @Test func commandAndReplyRoundTrip() throws {
        let start = WatchStart(kind: .card, ref: UUID(), title: "Reading", minutes: 25, hueIndex: 0, symbol: "book")
        let command = WatchCommand(action: .start, start: start, issuedAt: t0)
        let back = try #require(WatchWire.decode(WatchCommand.self, from: WatchWire.encode(command)!))
        #expect(back == command && back.startKind == .card && back.startRef == start.ref)
        let reply = WatchReply(outcome: .applied, message: "Paused.", context: WatchContext(revision: t0, session: nil, starts: []))
        #expect(WatchWire.decode(WatchReply.self, from: WatchWire.encode(reply)!) == reply)
    }

    @Test func newerFieldsAndValuesAreTolerated() throws {
        // A context from a future phone: a higher version, fields this build doesn't know,
        // an unknown start kind, and one start this build can't read at all.
        let json = """
        {"v": 2, "revision": 1800000000, "somethingNew": {"a": 1},
         "starts": [
            {"kind": "card", "ref": "6B1A2C10-0001-4D2E-9A51-4B41524F5301", "title": "Deep work", "minutes": 50,
             "hueIndex": 3, "symbol": "brain", "colour": "teal"},
            {"kind": "routine", "ref": "6B1A2C10-0002-4D2E-9A51-4B41524F5301", "title": "Usual", "hueIndex": 1, "symbol": "x"},
            {"kind": "quick", "title": "broken"}
         ]}
        """
        let context = try #require(WatchWire.decode(WatchContext.self, from: Data(json.utf8)))
        #expect(context.v == 2 && context.session == nil && context.handled.isEmpty)
        #expect(context.starts.map(\.kind) == [.card, .unknown], "an unreadable entry drops only itself")
        #expect(context.starts[0].title == "Deep work")

        let command = """
        {"v": 3, "id": "6B1A2C10-0009-4D2E-9A51-4B41524F5301", "action": "snooze", "issuedAt": 1800000000, "minutes": 5}
        """
        let c = try #require(WatchWire.decode(WatchCommand.self, from: Data(command.utf8)))
        #expect(c.action == .unknown)
        #expect(WatchCommandPolicy.decide(c, active: nil, now: t0) == .ignore("Update Hora on your iPhone."))

        let olderContext = #"{"revision": 1800000000, "starts": []}"#
        #expect(WatchWire.decode(WatchContext.self, from: Data(olderContext.utf8))?.v == 1, "a missing version reads as 1")
    }

    @Test func startRowsReadWell() {
        #expect(WatchStart(kind: .quick, ref: UUID(), title: "", minutes: 25, hueIndex: 0, symbol: "timer").name == "25 min")
        #expect(WatchStart(kind: .quick, ref: UUID(), title: " ", minutes: nil, hueIndex: 0, symbol: "timer").detail == nil)
        let card = WatchStart(kind: .card, ref: UUID(), title: "Reading", minutes: 25, hueIndex: 0, symbol: "book")
        #expect(card.name == "Reading" && card.detail == "25 min")
        #expect(WatchStart.justFive.name == "Just 5 minutes" && WatchStart.justFive.detail == nil)
    }
}

// MARK: - Face mapping

@Suite("Watch face")
struct WatchFaceTests {
    @Test func runningCountdownShrinksAndTurnsIntoOvertime() {
        let s = SessionState.start(label: "Write", plannedDuration: 1000, hueIndex: 3, symbol: "pencil", at: t0)
        let ws = session(s, at: t0)
        let mid = WatchFace.make(ws, now: t0.addingTimeInterval(250))
        #expect(mid.phase == .running && mid.stateTitle == "Running")
        #expect(abs(mid.wedge - 0.75) < 0.001 && mid.overtimeRing == nil)
        #expect(mid.clock == .countdown(starts: t0, ends: t0.addingTimeInterval(1000)))
        #expect(mid.reachesZeroAt == t0.addingTimeInterval(1000))
        #expect(mid.clockText(at: t0.addingTimeInterval(250)) == "12:30")

        // The same snapshot, later: the watch crosses zero by itself.
        let over = WatchFace.make(ws, now: t0.addingTimeInterval(1185))
        #expect(over.phase == .overtime && over.stateTitle == "Overtime")
        #expect(over.clock == .overtime(since: t0.addingTimeInterval(1000)))
        #expect(over.wedge == 0 && abs((over.overtimeRing ?? 0) - 0.185) < 0.001 && over.reachesZeroAt == nil)
        #expect(over.clockText(at: t0.addingTimeInterval(1185)) == "+3:05")
    }

    @Test func pausedAndOvertimeSnapshots() {
        var s = SessionState.start(label: "Write", plannedDuration: 600, at: t0)
        s.pause(at: t0.addingTimeInterval(150))
        let paused = WatchFace.make(session(s, at: t0.addingTimeInterval(400)), now: t0.addingTimeInterval(900))
        #expect(paused.phase == .paused && paused.isPaused && paused.stateTitle == "Paused")
        #expect(paused.clock == .frozen(seconds: 450, overtime: false) && abs(paused.wedge - 0.75) < 0.001)
        #expect(paused.reachesZeroAt == nil)

        var o = SessionState.start(label: "Write", plannedDuration: 600, at: t0)
        let phoneSawOvertime = session(o, at: t0.addingTimeInterval(785))
        let face = WatchFace.make(phoneSawOvertime, now: t0.addingTimeInterval(785))
        #expect(face.phase == .overtime && face.clockText(at: t0.addingTimeInterval(785)) == "+3:05")
        o.pause(at: t0.addingTimeInterval(785))
        let pausedOver = WatchFace.make(session(o, at: t0.addingTimeInterval(800)), now: t0.addingTimeInterval(2000))
        #expect(pausedOver.phase == .paused && pausedOver.clockText(at: t0.addingTimeInterval(2000)) == "+3:05")
        #expect(pausedOver.overtimeRing != nil)
    }

    @Test func countUpPrivateAndBreakSessions() {
        var s = SessionState.start(label: "Thesis", plannedDuration: nil, hueIndex: 2, symbol: "book", isPrivate: true, at: t0)
        s.split(at: t0.addingTimeInterval(10))
        let face = WatchFace.make(session(s, at: t0), now: t0.addingTimeInterval(1800))
        #expect(face.label == "Focus session" && face.symbol == "lock.fill" && face.isPrivate)
        #expect(face.subtask == "Part 2")
        #expect(face.clock == .countUp(from: t0) && !face.isCountdown && abs(face.wedge - 0.5) < 0.001)
        #expect(face.clockText(at: t0.addingTimeInterval(1800)) == "30:00")

        let b = SessionState.start(label: "Break", plannedDuration: 300, isBreak: true, at: t0)
        let breakFace = WatchFace.make(session(b, at: t0), now: t0.addingTimeInterval(10))
        #expect(breakFace.isBreak && breakFace.stateTitle == "Break")
        #expect(WatchReplaceCopy.title(running: session(b, at: t0)) == "End break and start?")
        #expect(WatchReplaceCopy.title(running: session(s, at: t0)) == "Finish Focus session and start?")
        #expect(WatchReplaceCopy.button(running: session(s, at: t0)) == "Finish and start")
    }

    @Test func outboxWaitsUntilThePhoneHandledTheCommand() {
        var box = WatchOutbox()
        let a = WatchCommand(action: .pause, sessionID: UUID(), issuedAt: t0)
        let b = WatchCommand(action: .split, sessionID: UUID(), issuedAt: t0)
        box.enqueue(a)
        box.enqueue(b)
        #expect(box.isWaiting)
        box.reconcile(with: WatchContext(revision: t0, session: nil, starts: [], handled: [a.id]), now: t0.addingTimeInterval(5))
        #expect(box.pending == [b])
        box.expire(now: t0.addingTimeInterval(WatchOutbox.giveUpAfter + 1))
        #expect(!box.isWaiting)
    }

    @Test func anOlderContextNeverReplacesANewerOne() {
        let newer = WatchContext(revision: t0.addingTimeInterval(10), session: nil, starts: [])
        let older = WatchContext(revision: t0, session: nil, starts: [.justFive])
        #expect(WatchContextMerge.accept(older, over: nil))
        #expect(!WatchContextMerge.accept(older, over: newer))
        #expect(WatchContextMerge.accept(newer, over: older))
    }
}

// MARK: - Phone side

@Suite("Watch link (phone)", .serialized)
@MainActor
struct WatchLinkTests {
    @Test func policyDropsStaleAndMisdirectedCommands() {
        var s = SessionState.start(label: "A", plannedDuration: 600, at: t0)
        let pause = WatchCommand(action: .pause, sessionID: s.id, issuedAt: t0)
        #expect(WatchCommandPolicy.decide(pause, active: s, now: t0.addingTimeInterval(5)) == .apply)
        #expect(WatchCommandPolicy.decide(pause, active: s, now: t0.addingTimeInterval(WatchCommandPolicy.maxSessionCommandAge + 1)) == .ignore("Too late."))
        let other = SessionState.start(label: "B", plannedDuration: 600, at: t0)
        #expect(WatchCommandPolicy.decide(pause, active: other, now: t0) == .ignore("That timer has ended."))
        #expect(WatchCommandPolicy.decide(pause, active: nil, now: t0) == .ignore("That timer has ended."))
        s.pause(at: t0.addingTimeInterval(1))
        #expect(WatchCommandPolicy.decide(pause, active: s, now: t0.addingTimeInterval(2)) == .ignore("Already paused."))
        let resume = WatchCommand(action: .resume, sessionID: s.id, issuedAt: t0)
        #expect(WatchCommandPolicy.decide(resume, active: s, now: t0.addingTimeInterval(2)) == .apply)
        let start = WatchCommand(action: .start, start: .justFive, issuedAt: t0)
        #expect(WatchCommandPolicy.decide(start, active: nil, now: t0.addingTimeInterval(60)) == .apply)
        #expect(WatchCommandPolicy.decide(start, active: nil, now: t0.addingTimeInterval(WatchCommandPolicy.maxStartAge + 1)) == .ignore("Too late to start."))
    }

    @Test func gateDeduplicatesAndThrottles() {
        var gate = WatchPushGate(minimumInterval: 1)
        let a = WatchContext(revision: t0, session: nil, starts: [.justFive])
        #expect(gate.step(for: a, now: t0) == .sendNow)
        gate.didSend(a, at: t0)
        var sameLater = a
        sameLater.revision = t0.addingTimeInterval(30)
        #expect(gate.step(for: sameLater, now: t0.addingTimeInterval(30)) == .skip, "only the build time differs")
        let b = WatchContext(revision: t0.addingTimeInterval(0.2), session: nil, starts: [])
        #expect(gate.step(for: b, now: t0.addingTimeInterval(0.2)) == .sendAt(t0.addingTimeInterval(1)))
        #expect(gate.step(for: b, now: t0.addingTimeInterval(0.2), force: true) == .sendNow)
        #expect(gate.step(for: b, now: t0.addingTimeInterval(1.5)) == .sendNow)
    }

    @Test func pushesOnlyWhatChanged() {
        let (m, clock, transport, link) = linked()
        link.pushNow()
        #expect(transport.contexts.count == 1 && transport.contexts[0].session == nil)
        #expect(transport.contexts[0].starts.last == .justFive)
        #expect(transport.contexts[0].starts.contains { $0.kind == .card && $0.title == "Deep work" })
        clock.advance(5)
        link.pushNow()
        #expect(transport.contexts.count == 1, "identical content isn't sent again")

        m.start(StartRequest(label: "Write", minutes: 25, hueIndex: 3, symbol: "pencil"), present: false)
        clock.advance(5)
        link.pushNow()
        #expect(transport.contexts.count == 2 && transport.contexts[1].session?.state.label == "Write")
        #expect(transport.messages.count == 2, "reachable: also sent as a message")
        clock.advance(0.1)
        m.controller.pause()
        link.pushNow()
        #expect(transport.contexts.count == 2, "within the interval: scheduled, not sent")
        link.pushNow(force: true)
        #expect(transport.contexts.count == 3 && transport.contexts[2].session?.state.isRunning == false)
    }

    @Test func coalescesABurstIntoOnePush() async {
        let (m, clock, transport, link) = linked()
        link.pushNow()
        clock.advance(10)
        m.start(StartRequest(label: "Write", minutes: 25, hueIndex: 3, symbol: "pencil"), present: false)
        m.controller.split()
        m.controller.setLabel("Write more")
        for _ in 0..<5 { await Task.yield() }
        #expect(transport.contexts.count == 2)
        #expect(transport.contexts.last?.session?.state.label == "Write more")
    }

    @Test func listsFollowCardsAndQuickStarts() async {
        let (m, clock, transport, link) = linked()
        link.pushNow()
        clock.advance(10)
        var q = m.quickStarts
        q.add(QuickStartEntry(minutes: 40, hueIndex: 2, label: "Essay"))
        m.quickStarts = q
        for _ in 0..<5 { await Task.yield() }
        #expect(transport.contexts.count == 2)
        #expect(transport.contexts.last?.starts.contains { $0.kind == .quick && $0.title == "Essay" && $0.minutes == 40 } == true)

        // A private card reaches the watch with public copy only.
        let card = TimerPreset(label: "Therapy notes", minutes: 30, hueIndex: 4, symbol: "doc.text")
        card.isPrivate = true
        m.context.insert(card)
        try? m.context.save()
        let start = m.watchStarts().first { $0.ref == card.id }
        #expect(start?.title == "Focus session" && start?.symbol == "lock.fill" && start?.isPrivate == true)
    }

    @Test func noWatchMeansNoWork() {
        let (m, _, transport, link) = linked(canSend: false)
        m.start(StartRequest(label: "Write", minutes: 25, hueIndex: 3, symbol: "pencil"), present: false)
        link.pushNow(force: true)
        #expect(transport.contexts.isEmpty && transport.messages.isEmpty && link.pushCount == 0)
    }

    @Test func pauseFromTheWatchPausesThePhoneAndRepliesWithTheNewState() throws {
        let (m, clock, transport, _) = linked()
        m.start(StartRequest(label: "Write", minutes: 25, hueIndex: 3, symbol: "pencil"), present: false)
        let id = try #require(m.controller.state?.id)
        clock.advance(120)
        let reply = try #require(transport.deliver(WatchCommand(action: .pause, sessionID: id, issuedAt: clock.now())))
        #expect(reply.outcome == .applied && reply.message == "Paused.")
        #expect(m.controller.state?.isPaused == true)
        #expect(reply.context?.session?.state.isRunning == false)
        #expect(reply.context?.handled.contains { _ in true } == true)
        #expect(transport.contexts.last?.session?.state.isRunning == false, "the application context follows too")

        // The same command again (message failed, queued copy arrived): nothing happens.
        clock.advance(10)
        let again = WatchCommand(action: .resume, sessionID: id, issuedAt: clock.now())
        transport.deliver(again, asMessage: false)
        #expect(m.controller.state?.isRunning == true, "a queued resume works without a reply")
        let dup = try #require(transport.deliver(again))
        #expect(dup.outcome == .ignored && m.controller.state?.isRunning == true)
    }

    @Test func splitAndFinishGoThroughTheCommandPath() throws {
        let (m, clock, transport, _) = linked()
        m.start(StartRequest(label: "Write", minutes: 25, hueIndex: 3, symbol: "pencil"), present: false)
        let id = try #require(m.controller.state?.id)
        clock.advance(300)
        #expect(transport.deliver(WatchCommand(action: .split, sessionID: id, issuedAt: clock.now()))?.outcome == .applied)
        #expect(m.controller.state?.subtasks.count == 2)
        clock.advance(300)
        let done = try #require(transport.deliver(WatchCommand(action: .finish, sessionID: id, issuedAt: clock.now())))
        #expect(done.outcome == .applied && done.context?.session == nil)
        #expect(m.controller.hasActiveSession == false)
        #expect(m.record(id: id)?.focusedSeconds == 600, "logged exactly as Finish would")
        // A stale finish for that session (queued long ago) does nothing now.
        let late = transport.deliver(WatchCommand(action: .finish, sessionID: id, issuedAt: clock.now()))
        #expect(late?.outcome == .ignored)
    }

    @Test func customLengthFromTheWatchStartsAndReplaces() throws {
        let (m, clock, transport, _) = linked()
        // The command carries the minutes, and survives the wire.
        let command = WatchCommand(action: .start, start: .custom(minutes: 37), issuedAt: clock.now())
        let back = try #require(WatchWire.decode(WatchCommand.self, from: WatchWire.encode(command)!))
        #expect(back.startKind == .custom && back.startMinutes == 37)

        #expect(transport.deliver(command)?.outcome == .applied)
        let first = try #require(m.controller.state)
        #expect(first.plannedDuration == TimeInterval(2220) && !first.isQuickStart && first.label.isEmpty)

        // While one runs, a custom start finishes it and starts the new one.
        clock.advance(300)
        let second = transport.deliver(WatchCommand(action: .start, start: .custom(minutes: 90), issuedAt: clock.now()))
        #expect(second?.outcome == .applied)
        let planned: TimeInterval? = m.controller.state?.plannedDuration
        #expect(planned == TimeInterval(5400))
        #expect(m.record(id: first.id)?.focusedSeconds == 300)

        // Lengths are kept in range on the watch; a command without minutes is refused.
        #expect(WatchStart.custom(minutes: 0).minutes == 1 && WatchStart.custom(minutes: 5000).minutes == 600)
        var broken = WatchCommand(action: .start, start: .custom(minutes: 10), issuedAt: clock.now())
        broken.startMinutes = nil
        #expect(transport.deliver(broken)?.outcome == .ignored)
        broken = WatchCommand(action: .start, start: .custom(minutes: 10), issuedAt: clock.now())
        broken.startMinutes = 100_000
        #expect(transport.deliver(broken)?.outcome == .ignored)
        #expect(planned == m.controller.state?.plannedDuration)
    }

    @Test func startingWhileRunningFinishesAndStarts() throws {
        let (m, clock, transport, _) = linked()
        m.start(StartRequest(label: "Write thesis", minutes: 50, hueIndex: 3, symbol: "pencil"), present: false)
        let oldID = try #require(m.controller.state?.id)
        clock.advance(600)
        let reading = try #require(m.watchStarts().first { $0.kind == .card && $0.title == "Reading" })
        let reply = try #require(transport.deliver(WatchCommand(action: .start, start: reading, issuedAt: clock.now())))
        #expect(reply.outcome == .applied)
        #expect(reply.message == "Finished “Write thesis”, started “Reading”.")
        #expect(m.controller.state?.label == "Reading" && m.controller.state?.plannedDuration == 25 * 60)
        #expect(m.record(id: oldID)?.focusedSeconds == 600, "the running session was saved as Finish would")
        #expect(m.summary == nil)
        #expect(reply.context?.session?.state.label == "Reading")

        clock.advance(60)
        let quick = try #require(m.watchStarts().first { $0.kind == .quick && $0.minutes == 15 })
        #expect(transport.deliver(WatchCommand(action: .start, start: quick, issuedAt: clock.now()))?.outcome == .applied)
        let planned: TimeInterval? = m.controller.state?.plannedDuration
        #expect(planned == 900)
        clock.advance(60)
        #expect(transport.deliver(WatchCommand(action: .start, start: .justFive, issuedAt: clock.now()))?.outcome == .applied)
        #expect(m.controller.state?.isQuickStart == true)
        #expect(try m.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 3)
    }

    @Test func aDeletedCardOrAnOldStartIsNotStarted() throws {
        let (m, clock, transport, _) = linked()
        let gone = WatchStart(kind: .card, ref: UUID(), title: "Gone", minutes: 10, hueIndex: 0, symbol: "timer")
        let reply = try #require(transport.deliver(WatchCommand(action: .start, start: gone, issuedAt: clock.now())))
        #expect(reply.outcome == .failed && reply.message == "That timer isn't in Hora any more.")
        let old = WatchCommand(action: .start, start: .justFive, issuedAt: clock.now().addingTimeInterval(-600))
        #expect(transport.deliver(old, asMessage: false) == nil)
        #expect(m.controller.hasActiveSession == false)
    }

    @Test func aReinstalledWatchAppGetsTheStateAgain() async {
        let (_, clock, transport, link) = linked()
        link.pushNow()
        clock.advance(10)
        transport.onStateChange?()
        for _ in 0..<5 { await Task.yield() }
        #expect(transport.contexts.count == 2)
    }

    @Test func complicationBudgetIsUsedOnlyWhenTheSessionChanges() {
        let (m, clock, transport, link) = linked()
        transport.isComplicationEnabled = true
        link.pushNow()
        #expect(transport.complications.count == 1)
        clock.advance(10)
        var q = m.quickStarts
        q.add(QuickStartEntry(minutes: 40, hueIndex: 2))
        m.quickStarts = q
        link.pushNow()
        #expect(transport.contexts.count == 2 && transport.complications.count == 1)
        clock.advance(10)
        m.start(StartRequest(label: "Write", minutes: 25, hueIndex: 3, symbol: "pencil"), present: false)
        link.pushNow()
        #expect(transport.complications.count == 2)
    }
}

@Suite("Watch alarm plan")
struct WatchAlarmPlanTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func session(rings: Bool, minutes: Double? = 25, at start: Date? = nil) -> (SessionState, WatchSession) {
        let s = SessionState.start(label: "Read", plannedDuration: minutes.map { $0 * 60 }, hueIndex: 1, symbol: "book", at: start ?? t0)
        return (s, WatchSession.make(from: s, now: start ?? t0, rings: rings))
    }

    @Test func ringsOnlyWhenTheTimerDoes() {
        #expect(WatchAlarmPlan.target(for: session(rings: false).1) == nil)
        #expect(WatchAlarmPlan.target(for: nil) == nil)
        #expect(WatchAlarmPlan.target(for: session(rings: true, minutes: nil).1) == nil)
        let target = WatchAlarmPlan.target(for: session(rings: true).1)
        #expect(target?.fireDate == t0.addingTimeInterval(TimeInterval(1500)))
    }

    @Test func ringsFlagSurvivesTheWireAndOldContextsDecode() throws {
        let w = session(rings: true).1
        let data = try #require(WatchWire.encode(w))
        #expect(WatchWire.decode(WatchSession.self, from: data)?.rings == true)
        // A session from an iPhone build without the field: no alarm.
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(w)) as? [String: Any])
        json["rings"] = nil
        let old = try JSONDecoder().decode(WatchSession.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.rings == nil)
        #expect(WatchAlarmPlan.target(for: old) == nil)
    }

    @Test func pausedSessionHasNoAlarmAndOvertimeKeepsTheSameInstant() {
        let (running, first) = session(rings: true)
        let before = WatchAlarmPlan.target(for: first)
        var s = running
        s.pause(at: t0.addingTimeInterval(60))
        #expect(WatchAlarmPlan.target(for: WatchSession.make(from: s, now: t0.addingTimeInterval(61), rings: true)) == nil)
        let w = WatchSession.make(from: running, now: t0.addingTimeInterval(TimeInterval(1600)), rings: true)
        #expect(w.state.clock == .overtime)
        #expect(before?.matches(WatchAlarmPlan.target(for: w)) == true)
    }

    @Test func schedulesOnlyOnScreenAndOnlyForTheFuture() {
        let wanted = WatchAlarmTarget(sessionID: UUID(), fireDate: t0.addingTimeInterval(600))
        #expect(WatchAlarmPlan.step(scheduled: nil, ringing: false, wanted: wanted, isActive: true, now: t0) == .schedule(wanted))
        #expect(WatchAlarmPlan.step(scheduled: nil, ringing: false, wanted: wanted, isActive: false, now: t0) == .keep)
        #expect(WatchAlarmPlan.step(scheduled: nil, ringing: false, wanted: wanted, isActive: true, now: t0.addingTimeInterval(600)) == .keep)
        #expect(WatchAlarmPlan.step(scheduled: wanted, ringing: false, wanted: wanted, isActive: true, now: t0) == .keep)
    }

    @Test func staleAlarmIsCancelledOrMoved() {
        let id = UUID()
        let old = WatchAlarmTarget(sessionID: id, fireDate: t0.addingTimeInterval(600))
        let moved = WatchAlarmTarget(sessionID: id, fireDate: t0.addingTimeInterval(900))
        // Paused or finished: gone, wherever Hora is.
        #expect(WatchAlarmPlan.step(scheduled: old, ringing: false, wanted: nil, isActive: false, now: t0) == .cancel)
        // Resumed later: moved on screen, only cancelled off it (it would ring early).
        #expect(WatchAlarmPlan.step(scheduled: old, ringing: false, wanted: moved, isActive: true, now: t0) == .schedule(moved))
        #expect(WatchAlarmPlan.step(scheduled: old, ringing: false, wanted: moved, isActive: false, now: t0) == .cancel)
    }

    @Test func ringingStopsWhenHoraOpensOrTheSessionEnds() {
        let target = WatchAlarmTarget(sessionID: UUID(), fireDate: t0)
        let later = t0.addingTimeInterval(30)
        #expect(WatchAlarmPlan.step(scheduled: target, ringing: true, wanted: target, isActive: false, now: later) == .keep)
        #expect(WatchAlarmPlan.step(scheduled: target, ringing: true, wanted: target, isActive: true, now: later) == .cancel)
        #expect(WatchAlarmPlan.step(scheduled: target, ringing: true, wanted: nil, isActive: false, now: later) == .cancel)
    }
}
