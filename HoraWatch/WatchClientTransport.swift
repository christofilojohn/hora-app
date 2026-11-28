import Foundation
import WatchConnectivity

/// The watch side of WatchConnectivity. Contexts arrive as the application context (latest
/// wins), as messages while the phone is reachable, and as complication user info; all
/// carry one `WatchContext`. Commands go out as a message with a reply, or, when the phone
/// is out of reach or the message fails, as queued user info.
@MainActor
final class WatchClientTransport {
    var onContext: ((Data) -> Void)?
    var onReachability: ((Bool) -> Void)?
    var onTransferFinished: (() -> Void)?

    private let session = WCSession.default
    private let delegate = WatchClientDelegate()

    init() {
        delegate.context = { [weak self] data in
            Task { @MainActor in self?.onContext?(data) }
        }
        delegate.reachability = { [weak self] reachable in
            Task { @MainActor in self?.onReachability?(reachable) }
        }
        delegate.transferFinished = { [weak self] in
            Task { @MainActor in self?.onTransferFinished?() }
        }
    }

    func activate() {
        session.delegate = delegate
        session.activate()
    }

    var isReachable: Bool { session.activationState == .activated && session.isReachable }

    /// Whether WatchConnectivity still has data to deliver (background refresh waits on it).
    var hasContentPending: Bool { session.hasContentPending }

    func send(_ command: WatchCommand, reply: @escaping @MainActor (WatchReply?) -> Void, fallback: @escaping @MainActor () -> Void) {
        guard let data = WatchWire.encode(command) else { return }
        let done = WatchMainBox(reply)
        let failed = WatchMainBox<Void>({ _ in fallback() })
        session.sendMessageData(data, replyHandler: Self.replyHandler(done), errorHandler: Self.errorHandler(failed))
    }

    /// WatchConnectivity calls these on its own queue. They are built outside the main actor
    /// on purpose: a closure written inside `send` would be main-actor isolated, and Swift
    /// stops the app when such a closure runs on another queue.
    nonisolated private static func replyHandler(_ done: WatchMainBox<WatchReply?>) -> @Sendable (Data) -> Void {
        { answer in
            let decoded = WatchWire.decode(WatchReply.self, from: answer)
            Task { @MainActor in done.call(decoded) }
        }
    }

    nonisolated private static func errorHandler(_ failed: WatchMainBox<Void>) -> @Sendable (any Error) -> Void {
        { _ in Task { @MainActor in failed.call(()) } }
    }

    func queue(_ command: WatchCommand) {
        guard let data = WatchWire.encode(command) else { return }
        session.transferUserInfo([WatchWire.key: data])
    }
}

/// A main-actor callback carried through WatchConnectivity's background queues.
nonisolated final class WatchMainBox<T: Sendable>: @unchecked Sendable {
    private let body: @MainActor (T) -> Void
    init(_ body: @escaping @MainActor (T) -> Void) { self.body = body }
    @MainActor func call(_ value: T) { body(value) }
}

nonisolated final class WatchClientDelegate: NSObject, WCSessionDelegate, @unchecked Sendable {
    var context: (@Sendable (Data) -> Void)?
    var reachability: (@Sendable (Bool) -> Void)?
    var transferFinished: (@Sendable () -> Void)?

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        if let data = session.receivedApplicationContext[WatchWire.key] as? Data { context?(data) }
        reachability?(session.isReachable)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        reachability?(session.isReachable)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let data = applicationContext[WatchWire.key] as? Data { context?(data) }
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        context?(messageData)
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        context?(messageData)
        replyHandler(Data())
    }

    /// Complication transfers from the phone arrive as user info.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let data = userInfo[WatchWire.key] as? Data { context?(data) }
    }

    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: (any Error)?) {
        transferFinished?()
    }
}
