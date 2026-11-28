import Foundation
import Observation
import WatchKit
import WidgetKit

/// The watch app's state: the last snapshot from the iPhone, commands waiting for it, and
/// what the screens ask for. The iPhone is the single source of truth; nothing here keeps
/// time on its own (every clock is drawn from the snapshot's dates).
@Observable
final class WatchStore {
    private(set) var context: WatchContext?
    private(set) var outbox = WatchOutbox()
    /// A command sent as a message, waiting for the phone's reply.
    private(set) var inFlight = false
    private(set) var isReachable = false
    /// A start the user tapped while a session runs: the confirm shows for it.
    var pendingReplace: WatchStart?

    @ObservationIgnored private var transport: WatchClientTransport?
    @ObservationIgnored private var hapticFor: Date?
    /// The link has come up in this launch, and the phone's latest context was applied.
    @ObservationIgnored private var linkIsUp = false
    @ObservationIgnored private let alarm = WatchAlarm()
    /// Hora is on screen and active (the only time watchOS lets it set its alarm).
    @ObservationIgnored var sceneActive = false {
        didSet { if sceneActive != oldValue { syncAlarm() } }
    }

    var session: WatchSession? { context?.session }
    var starts: [WatchStart] { context?.starts ?? [WatchStart.justFive] }
    /// "Waiting for iPhone": a command is queued until the phone is reachable again.
    var isWaiting: Bool { outbox.isWaiting }

    init(context: WatchContext? = WatchContextFile.load()) {
        self.context = context
    }

    func connect(_ transport: WatchClientTransport) {
        self.transport = transport
        transport.onContext = { [weak self] data in self?.receive(contextData: data) }
        transport.onReachability = { [weak self] reachable in
            self?.isReachable = reachable
            // Reported once the link is up, after the context the phone last sent.
            self?.linkIsUp = true
        }
        transport.onTransferFinished = { [weak self] in self?.refreshOutbox() }
        transport.activate()
    }

    // MARK: Incoming

    func receive(contextData data: Data) {
        guard let incoming = WatchWire.decode(WatchContext.self, from: data) else { return }
        apply(incoming)
    }

    func apply(_ incoming: WatchContext) {
        outbox.reconcile(with: incoming, now: .now)
        guard WatchContextMerge.accept(incoming, over: context) else { return }
        let sessionChanged = incoming.session != context?.session
        context = incoming
        WatchContextFile.save(incoming)
        if sessionChanged { WidgetCenter.shared.reloadAllTimelines() }
        syncAlarm()
    }

    private func syncAlarm() {
        alarm.sync(session, isActive: sceneActive)
    }

    private func refreshOutbox() {
        outbox.expire(now: .now)
    }

    // MARK: Commands

    func pauseOrResume() {
        guard let s = session else { return }
        send(WatchCommand(action: s.state.isRunning ? .pause : .resume, sessionID: s.id, issuedAt: .now))
    }

    func split() {
        guard let s = session else { return }
        send(WatchCommand(action: .split, sessionID: s.id, issuedAt: .now))
    }

    func finish() {
        guard let s = session else { return }
        send(WatchCommand(action: .finish, sessionID: s.id, issuedAt: .now))
    }

    /// Starts at once, or asks first while a session runs (the phone then finishes it).
    func tap(_ start: WatchStart) {
        if session != nil {
            pendingReplace = start
        } else {
            send(WatchCommand(action: .start, start: start, issuedAt: .now))
        }
    }

    func confirmReplace() {
        guard let start = pendingReplace else { return }
        pendingReplace = nil
        send(WatchCommand(action: .start, start: start, issuedAt: .now))
    }

    private func send(_ command: WatchCommand) {
        WKInterfaceDevice.current().play(.click)
        guard let transport else { return }
        if transport.isReachable {
            inFlight = true
            transport.send(command) { [weak self] reply in
                guard let self else { return }
                self.inFlight = false
                if let context = reply?.context { self.apply(context) }
            } fallback: { [weak self] in
                // The message didn't make it: queue it for when the phone is back.
                guard let self else { return }
                self.inFlight = false
                self.queue(command)
            }
        } else {
            queue(command)
        }
    }

    private func queue(_ command: WatchCommand) {
        outbox.enqueue(command)
        transport?.queue(command)
    }

    // MARK: Shortcuts

    /// Gives a just-launched app (a shortcut or the Action button started it in the
    /// background) a moment to hear from the iPhone, so the command goes as a message and
    /// is judged against the current timer, not last time's.
    func waitForPhone(upTo seconds: Double = 2.5) async {
        let deadline = Date.now.addingTimeInterval(seconds)
        while Date.now < deadline, !(linkIsUp && transport?.isReachable == true) {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Waits until a command sent as a message was answered (or was queued instead).
    func waitForReply(upTo seconds: Double = 5) async {
        let deadline = Date.now.addingTimeInterval(seconds)
        while Date.now < deadline, inFlight {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: Haptic at zero

    /// Called by the running screen at the instant the countdown reaches zero, while Hora
    /// is frontmost and active. Once per zero crossing.
    func reachedZero(_ date: Date) {
        guard hapticFor != date else { return }
        hapticFor = date
        WKInterfaceDevice.current().play(.notification)
    }

    #if DEBUG
    /// Debug: a queued command, to show the "Waiting for iPhone" state.
    func debugQueue(_ command: WatchCommand) { outbox.enqueue(command) }
    func debugReplace(_ start: WatchStart) { pendingReplace = start }
    #endif
}
