import Foundation
import SwiftData
import WatchConnectivity

// The iPhone side of the Apple Watch companion. The phone stays the single source of truth:
// it pushes a small snapshot (running session + what can be started) and carries out the
// watch's commands through the same `SessionCommandHandling` path Siri, Shortcuts, widgets
// and the Live Activity use, so logging, alarms, the Live Activity and the calendar behave
// identically. Nothing here runs on an iPad or without a paired watch with Hora installed.

/// What the link needs from WatchConnectivity (`PhoneWatchTransport`), or a fake in tests.
@MainActor
protocol WatchTransport: AnyObject {
    /// Activated, paired, and Hora installed on the watch.
    var canSend: Bool { get }
    var isReachable: Bool { get }
    /// Hora's complication is on the active watch face.
    var isComplicationEnabled: Bool { get }
    /// Latest-wins state (`updateApplicationContext`).
    func updateContext(_ data: Data)
    /// Immediate, only while reachable (`sendMessageData`).
    func sendMessage(_ data: Data)
    /// High-priority delivery for a complication (`transferCurrentComplicationUserInfo`).
    func transferComplication(_ data: Data)
    /// A command arrived; reply (if the watch waits for one) with the encoded `WatchReply`.
    var onCommand: ((Data, ((Data) -> Void)?) -> Void)? { get set }
    /// Pairing, installation or reachability changed.
    var onStateChange: (() -> Void)? { get set }
    func activate()
}

/// Whether a watch command should still be carried out when it arrives. Pure.
nonisolated enum WatchCommandPolicy {
    /// A queued pause/resume/split/finish older than this is dropped (matches the watch).
    static let maxSessionCommandAge: TimeInterval = WatchOutbox.giveUpAfter
    /// Starting a timer minutes after the tap would surprise; such a start is dropped.
    static let maxStartAge: TimeInterval = 2 * 60

    enum Decision: Equatable, Sendable {
        case apply
        case ignore(String)
    }

    static func decide(_ c: WatchCommand, active: SessionState?, now: Date) -> Decision {
        let age = now.timeIntervalSince(c.issuedAt)
        let active = active.flatMap { $0.isFinished ? nil : $0 }
        switch c.action {
        case .unknown:
            return .ignore("Update Hora on your iPhone.")
        case .start:
            guard age <= maxStartAge else { return .ignore("Too late to start.") }
            guard let kind = c.startKind, kind != .unknown, c.startRef != nil else { return .ignore("Update Hora on your iPhone.") }
            if kind == .custom, c.startMinutes.map(WatchStart.customRange.contains) != true { return .ignore("Update Hora on your iPhone.") }
            return .apply
        case .pause, .resume, .split, .finish:
            guard age <= maxSessionCommandAge else { return .ignore("Too late.") }
            guard let active, active.id == c.sessionID else { return .ignore("That timer has ended.") }
            if c.action == .pause && !active.isRunning { return .ignore("Already paused.") }
            if c.action == .resume && active.isRunning { return .ignore("Already running.") }
            return .apply
        }
    }
}

/// Dedup and throttle for pushes. Pure: identical content is never sent twice, and sends
/// are at least `minimumInterval` apart (a later one is scheduled, carrying the latest).
nonisolated struct WatchPushGate: Sendable {
    enum Step: Equatable, Sendable {
        case skip
        case sendNow
        case sendAt(Date)
    }

    var minimumInterval: TimeInterval = 0.5
    private(set) var lastSent: WatchContext?
    private(set) var lastSentAt: Date?

    init(minimumInterval: TimeInterval = 0.5) {
        self.minimumInterval = minimumInterval
    }

    func step(for context: WatchContext, now: Date, force: Bool = false) -> Step {
        if context.sameContent(as: lastSent) { return .skip }
        if force { return .sendNow }
        guard let lastSentAt, now.timeIntervalSince(lastSentAt) < minimumInterval else { return .sendNow }
        return .sendAt(lastSentAt.addingTimeInterval(minimumInterval))
    }

    mutating func didSend(_ context: WatchContext, at now: Date) {
        lastSent = context
        lastSentAt = now
    }

    mutating func reset() {
        lastSent = nil
        lastSentAt = nil
    }
}

/// Keeps the watch in step with the phone and runs its commands. A `SessionObserver`.
@MainActor
final class WatchLink: SessionObserver {
    /// Whether this build embeds the Apple Watch app (the `HoraWatch` dependency in
    /// project.yml). Off: nothing in the iPhone app mentions the watch. Flip both together.
    nonisolated static let shipsWatchApp = true

    private weak var model: AppModel?
    private let transport: any WatchTransport
    private let handler: () -> any SessionCommandHandling
    private var gate: WatchPushGate
    private var pushTask: Task<Void, Never>?
    private var scheduledTask: Task<Void, Never>?
    /// Ids of the latest commands handled (newest last), echoed in the context.
    private(set) var handled: [UUID] = []
    private var lastComplicationSession: WatchSession??
    /// Number of contexts handed to the transport. For tests.
    private(set) var pushCount = 0

    static let handledLimit = 8

    init(model: AppModel, transport: any WatchTransport, minimumInterval: TimeInterval = 0.5,
         handler: @escaping () -> any SessionCommandHandling = { SessionCommands.resolve() }) {
        self.model = model
        self.transport = transport
        self.handler = handler
        gate = WatchPushGate(minimumInterval: minimumInterval)
        transport.onCommand = { [weak self] data, reply in
            guard let self else { return }
            let answer = self.handle(data)
            if let reply, let encoded = WatchWire.encode(answer) { reply(encoded) }
        }
        transport.onStateChange = { [weak self] in
            guard let self else { return }
            // A (re)installed watch app has nothing yet: send the current state again.
            self.gate.reset()
            self.schedulePush()
        }
    }

    private var now: Date { model?.controller.timeSource.now() ?? .now }

    // MARK: Phone → watch

    func sessionDidChange(_ state: SessionState?, now: Date) {
        schedulePush()
    }

    /// Cards, categories or quick starts may have changed.
    func listsMayHaveChanged() {
        schedulePush()
    }

    /// The context as of now.
    func makeContext() -> WatchContext {
        let state = model?.controller.state.flatMap { $0.isFinished ? nil : $0 }
        let at = now
        return WatchContext(revision: at, session: state.map { WatchSession.make(from: $0, now: at, rings: AlarmPlanner.isOn(for: $0, enabled: model?.alarms.enabled ?? false)) },
                            starts: model?.watchStarts() ?? [], handled: handled)
    }

    /// Coalesces everything that changes in one turn of the run loop into one push.
    private func schedulePush() {
        guard transport.canSend, pushTask == nil else { return }
        pushTask = Task { [weak self] in
            await Task.yield()
            guard let self else { return }
            self.pushTask = nil
            self.pushNow()
        }
    }

    /// Sends the current context unless it is identical to the last one; at most one send
    /// per `minimumInterval` (the trailing one carries the latest state). `force` skips
    /// the interval (replies to a command), never the dedup.
    func pushNow(force: Bool = false) {
        guard transport.canSend else { return }
        let context = makeContext()
        switch gate.step(for: context, now: now, force: force) {
        case .skip:
            return
        case .sendNow:
            send(context)
        case .sendAt(let date):
            guard scheduledTask == nil else { return }
            let delay = max(0, date.timeIntervalSince(now))
            scheduledTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self else { return }
                self.scheduledTask = nil
                self.pushNow()
            }
        }
    }

    private func send(_ context: WatchContext) {
        guard let data = WatchWire.encode(context) else { return }
        gate.didSend(context, at: now)
        pushCount += 1
        transport.updateContext(data)
        if transport.isReachable { transport.sendMessage(data) }
        // The session changed and Hora's complication is on the face: use the
        // complication budget so the face doesn't lag (cards edited don't need it).
        if transport.isComplicationEnabled, lastComplicationSession != .some(context.session) {
            lastComplicationSession = .some(context.session)
            transport.transferComplication(data)
        }
    }

    // MARK: Watch → phone

    /// Carries out one command (from a message or a queued user info) and answers with the
    /// new state.
    func handle(_ data: Data) -> WatchReply {
        guard let command = WatchWire.decode(WatchCommand.self, from: data) else {
            return WatchReply(outcome: .failed, message: "Update Hora on your iPhone.", context: makeContext())
        }
        if handled.contains(command.id) {
            // Sent as a message and then again as a queued fallback: already done.
            return WatchReply(outcome: .ignored, message: nil, context: makeContext())
        }
        handled.append(command.id)
        if handled.count > Self.handledLimit { handled.removeFirst(handled.count - Self.handledLimit) }

        let reply: WatchReply
        switch WatchCommandPolicy.decide(command, active: model?.controller.state, now: now) {
        case .ignore(let why):
            reply = WatchReply(outcome: .ignored, message: why, context: nil)
        case .apply:
            let target = handler()
            do {
                let message = try perform(command, with: target)
                reply = WatchReply(outcome: .applied, message: message, context: nil)
            } catch let error as SessionCommandError {
                reply = WatchReply(outcome: .failed, message: String(localized: error.localizedStringResource), context: nil)
            } catch {
                reply = WatchReply(outcome: .failed, message: nil, context: nil)
            }
            // Launched in the background for this: get it onto disk, the Live Activity
            // and the alarm before iOS suspends Hora again.
            Task { await target.commandSettle() }
        }
        pushNow(force: true)
        var answer = reply
        answer.context = makeContext()
        return answer
    }

    private func perform(_ command: WatchCommand, with target: any SessionCommandHandling) throws -> String {
        switch command.action {
        case .pause, .resume:
            return try target.commandTogglePause()
        case .split:
            return try target.commandSplit()
        case .finish:
            return try target.commandFinish()
        case .start:
            guard let ref = command.startRef else { throw SessionCommandError.unknownTimer }
            switch command.startKind {
            case .justFive:
                return try target.commandStart(label: "", minutes: 5, quickStart: true)
            case .quick:
                guard let entry = model?.quickStarts.entries.first(where: { $0.id == ref }) else { throw SessionCommandError.unknownTimer }
                return try target.commandStartQuick(entry)
            case .card:
                return try target.commandStartCard(ref)
            case .custom:
                guard let minutes = command.startMinutes else { throw SessionCommandError.unknownTimer }
                return try target.commandStart(label: "", minutes: Double(minutes), quickStart: false)
            case .unknown, nil:
                throw SessionCommandError.unknownTimer
            }
        case .unknown:
            throw SessionCommandError.unknownTimer
        }
    }
}

// MARK: - AppModel

extension AppModel {
    /// What the watch can start, in the order the Timers screen shows them: cards, then
    /// quick starts, then Just 5. Public copy for private cards.
    func watchStarts() -> [WatchStart] {
        let cards = (try? context.fetch(FetchDescriptor<TimerPreset>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        var hues: [UUID: Int] = [:]
        for c in categories where !c.isArchived { hues[c.id] = c.hueIndex }
        var out: [WatchStart] = cards.map { p in
            let label = p.label == "Open-ended" ? "" : p.label
            return WatchStart(kind: .card, ref: p.id, title: p.isPrivate ? SessionState.privateTitle : (label.isEmpty ? p.label : label),
                              minutes: p.minutes > 0 ? p.minutes : nil, hueIndex: p.categoryID.flatMap { hues[$0] } ?? p.hueIndex,
                              symbol: p.isPrivate ? "lock.fill" : p.symbol, isPrivate: p.isPrivate ? true : nil)
        }
        out += quickStarts.entries.map { q in
            WatchStart(kind: .quick, ref: q.id, title: q.label, minutes: q.minutes,
                       hueIndex: q.categoryID.flatMap { hues[$0] } ?? q.hueIndex, symbol: q.symbol)
        }
        out.append(.justFive)
        return out
    }

    /// Connects the watch link (only where WatchConnectivity is supported: not on iPad).
    func attachWatchLink(transport: any WatchTransport) {
        let link = WatchLink(model: self, transport: transport)
        watchLink = link
        controller.addObserver(link)
        // Cards and categories are saved through SwiftData (here or by sync).
        watchSaveObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak link] _ in
            MainActor.assumeIsolated { link?.listsMayHaveChanged() }
        }
        transport.activate()
    }
}

// MARK: - WatchConnectivity

/// `WCSession` behind `WatchTransport`. The delegate is called on a background queue; it
/// only extracts the `Data` payload and hops to the main actor.
@MainActor
final class PhoneWatchTransport: WatchTransport {
    var onCommand: ((Data, ((Data) -> Void)?) -> Void)?
    var onStateChange: (() -> Void)?
    private let session: WCSession
    private let delegate = PhoneWatchDelegate()

    init?() {
        guard WCSession.isSupported() else { return nil }
        session = WCSession.default
        delegate.received = { [weak self] data, reply in
            Task { @MainActor in
                guard let self else { reply?.reply(WatchWire.encode(WatchReply(outcome: .failed, message: nil, context: nil)) ?? Data()); return }
                self.onCommand?(data, reply.map { box in { box.reply($0) } })
            }
        }
        delegate.changed = { [weak self] in
            Task { @MainActor in self?.onStateChange?() }
        }
    }

    func activate() {
        session.delegate = delegate
        session.activate()
    }

    var canSend: Bool { session.activationState == .activated && session.isPaired && session.isWatchAppInstalled }
    var isReachable: Bool { session.isReachable }
    var isComplicationEnabled: Bool { session.isComplicationEnabled && session.remainingComplicationUserInfoTransfers > 0 }

    func updateContext(_ data: Data) {
        try? session.updateApplicationContext([WatchWire.key: data])
    }

    func sendMessage(_ data: Data) {
        session.sendMessageData(data, replyHandler: nil, errorHandler: nil)
    }

    func transferComplication(_ data: Data) {
        session.transferCurrentComplicationUserInfo([WatchWire.key: data])
    }
}

/// A WatchConnectivity reply handler, carried to the main actor and called once.
nonisolated final class WatchReplyBox: @unchecked Sendable {
    private let handler: (Data) -> Void
    init(_ handler: @escaping (Data) -> Void) { self.handler = handler }
    func reply(_ data: Data) { handler(data) }
}

nonisolated final class PhoneWatchDelegate: NSObject, WCSessionDelegate, @unchecked Sendable {
    var received: (@Sendable (Data, WatchReplyBox?) -> Void)?
    var changed: (@Sendable () -> Void)?

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        changed?()
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Switched to another watch: activate again for the new one.
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) { changed?() }

    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { changed?() }
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        received?(messageData, WatchReplyBox(replyHandler))
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        received?(messageData, nil)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo[WatchWire.key] as? Data else { return }
        received?(data, nil)
    }
}
