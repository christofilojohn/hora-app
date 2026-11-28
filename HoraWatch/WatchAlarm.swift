import Foundation
import WatchKit

/// The watch's own alarm at zero: a `WKExtendedRuntimeSession` scheduled for the planned
/// end. When it starts, watchOS shows its alarm alert with a Stop button and repeats the
/// haptic (and sound, unless the watch is silenced) until it is stopped. Stopping it never
/// ends the timer, which carries on in overtime like on the iPhone.
@MainActor
final class WatchAlarm {
    private var session: WKExtendedRuntimeSession?
    private var scheduled: WatchAlarmTarget?
    private var ringing = false
    private let delegate = WatchAlarmDelegate()

    init() {
        delegate.started = { [weak self] id in Task { @MainActor in self?.didStart(id) } }
        delegate.ended = { [weak self] id in Task { @MainActor in self?.didEnd(id) } }
    }

    func sync(_ watchSession: WatchSession?, isActive: Bool, now: Date = .now) {
        let wanted = WatchAlarmPlan.target(for: watchSession)
        switch WatchAlarmPlan.step(scheduled: scheduled, ringing: ringing, wanted: wanted, isActive: isActive, now: now) {
        case .keep:
            break
        case .cancel:
            cancel()
        case .schedule(let target):
            cancel()
            let new = WKExtendedRuntimeSession()
            new.delegate = delegate
            new.start(at: target.fireDate)
            session = new
            scheduled = target
        }
    }

    private func cancel() {
        session?.invalidate()
        session = nil
        scheduled = nil
        ringing = false
    }

    private func didStart(_ id: ObjectIdentifier) {
        guard let session, ObjectIdentifier(session) == id else { return }
        ringing = true
        session.notifyUser(hapticType: .notification, repeatHandler: Self.repeatHandler())
    }

    private func didEnd(_ id: ObjectIdentifier) {
        guard let session, ObjectIdentifier(session) == id else { return }
        self.session = nil
        scheduled = nil
        ringing = false
    }

    /// watchOS calls this on its own queue, so it is built outside the main actor.
    nonisolated private static func repeatHandler() -> @Sendable (UnsafeMutablePointer<WKHapticType>) -> TimeInterval {
        { _ in 2 }
    }
}

nonisolated final class WatchAlarmDelegate: NSObject, WKExtendedRuntimeSessionDelegate, @unchecked Sendable {
    var started: (@Sendable (ObjectIdentifier) -> Void)?
    var ended: (@Sendable (ObjectIdentifier) -> Void)?

    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        started?(ObjectIdentifier(extendedRuntimeSession))
    }

    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: (any Error)?) {
        ended?(ObjectIdentifier(extendedRuntimeSession))
    }
}
