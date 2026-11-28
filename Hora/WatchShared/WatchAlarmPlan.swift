import Foundation

/// The zero crossing the watch rings for: one session, one instant.
nonisolated struct WatchAlarmTarget: Equatable, Sendable {
    var sessionID: UUID
    var fireDate: Date

    /// Same alarm, allowing for sub-second drift in the end date.
    func matches(_ other: WatchAlarmTarget?) -> Bool {
        guard let other else { return false }
        return sessionID == other.sessionID && abs(fireDate.timeIntervalSince(other.fireDate)) < 1
    }
}

/// When the watch's own alarm (a scheduled `WKExtendedRuntimeSession`) should exist. Pure.
///
/// watchOS only lets an app schedule that session while it is on screen, so an alarm is
/// set when Hora is opened on the watch during a timer, and re-set there after a pause.
/// Away from the screen a stale one can only be cancelled, never moved.
nonisolated enum WatchAlarmPlan {
    enum Step: Equatable, Sendable {
        case keep
        case cancel
        /// Replaces whatever is scheduled.
        case schedule(WatchAlarmTarget)
    }

    /// What the session wants: its planned end while it runs and is set to ring. Stays the
    /// same instant once in overtime (the anchor of an overtime clock is that end), so a
    /// ringing alarm keeps matching until the session is paused, finished or extended.
    static func target(for session: WatchSession?) -> WatchAlarmTarget? {
        guard let session, session.rings == true, session.state.isRunning else { return nil }
        switch session.state.clock {
        case .countdown, .overtime:
            return WatchAlarmTarget(sessionID: session.id, fireDate: session.state.anchor)
        case .countUp:
            return nil
        }
    }

    static func step(scheduled: WatchAlarmTarget?, ringing: Bool, wanted: WatchAlarmTarget?,
                     isActive: Bool, now: Date) -> Step {
        // Hora came to the screen while ringing: that is the answer to the alarm.
        if ringing && isActive { return .cancel }
        let future = wanted.flatMap { $0.fireDate.timeIntervalSince(now) > 1 ? $0 : nil }
        if let scheduled {
            if scheduled.matches(wanted) { return .keep }
            if let future, isActive { return .schedule(future) }
            return .cancel
        }
        if let future, isActive { return .schedule(future) }
        return .keep
    }
}
