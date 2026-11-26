import Foundation
import Observation

// Optional system alarm (AlarmKit) when a countdown reaches zero. Off by default.
//
// One alarm at most, for the active session's planned end, as a fixed-date alert (no
// AlarmKit countdown, so no second Live Activity next to Hora's own). The planner below is
// pure; `AlarmService` keeps the system in step with it through `AlarmScheduling`, which
// is AlarmKit in the app and a fake in tests.

/// Whether Hora may schedule alarms.
nonisolated enum AlarmAccess: Equatable, Sendable {
    /// No AlarmKit here (e.g. an iPhone app running on a Mac).
    case unsupported
    case notDetermined
    case denied
    case authorized
}

/// The one alarm Hora wants in the system right now.
nonisolated struct AlarmPlan: Equatable, Sendable {
    /// The session's id: one alarm per session, found again after a relaunch.
    var id: UUID
    /// The countdown's end, to the second.
    var fireDate: Date
    /// Public copy only (a private session's name never reaches the alert).
    var title: String
    var hueIndex: Int

    /// Same alarm, allowing for sub-second drift in the end date.
    func matches(_ other: AlarmPlan) -> Bool {
        id == other.id && title == other.title && hueIndex == other.hueIndex
            && abs(fireDate.timeIntervalSince(other.fireDate)) < 1
    }
}

nonisolated enum AlarmPlanner {
    /// Whether this session rings: its own choice, else `enabled` (the Focus filter or the
    /// setting, already resolved by `AlarmPolicy`).
    static func isOn(for state: SessionState, enabled: Bool) -> Bool {
        AlarmPolicy.rings(choice: state.alarm, focusFilter: nil, setting: enabled)
    }

    /// The alarm a session should have: one at its planned end while it runs towards it.
    /// None when it's off for this session (`isOn`) or not allowed, and for open-ended,
    /// paused, finished or already-overtime sessions (the alarm never ends a session;
    /// overtime just goes on).
    static func plan(for state: SessionState?, enabled: Bool, access: AlarmAccess, now: Date) -> AlarmPlan? {
        guard access == .authorized, let state, !state.isFinished, isOn(for: state, enabled: enabled),
              let end = state.countdownEndDate(at: now), end.timeIntervalSince(now) >= 1 else { return nil }
        let fire = Date(timeIntervalSinceReferenceDate: end.timeIntervalSinceReferenceDate.rounded())
        return AlarmPlan(id: state.id, fireDate: fire, title: title(for: state), hueIndex: state.hueIndex)
    }

    /// The plan to hold the system to, given the alarm already there. Same as `plan(for:)`,
    /// except that an alarm which has reached its time is left alone while its session
    /// runs on: it is ringing (or the user stopped it), and cancelling it at zero would
    /// silence it the moment it fires. Pausing or finishing the session still clears it.
    static func target(for state: SessionState?, enabled: Bool, access: AlarmAccess, now: Date, applied: AlarmPlan?) -> AlarmPlan? {
        if let plan = plan(for: state, enabled: enabled, access: access, now: now) { return plan }
        guard access == .authorized, let state, let applied, applied.id == state.id,
              !state.isFinished, isOn(for: state, enabled: enabled), state.isRunning, let left = state.remaining(at: now), left < 1 else { return nil }
        return applied
    }

    /// The alert's title, same copy as the plain notification and the Live Activity.
    static func title(for state: SessionState) -> String {
        if state.isBreakSession { return "Break's up" }
        if state.isQuickStart { return "Five minutes done" }
        return state.publicLabel
    }
}

/// An alarm the system holds for Hora.
nonisolated struct ScheduledAlarm: Equatable, Sendable {
    var id: UUID
    var fireDate: Date?
}

/// The system boundary: AlarmKit, or a fake in tests.
protocol AlarmScheduling: AnyObject {
    var access: AlarmAccess { get }
    func requestAccess() async -> AlarmAccess
    /// Every alarm Hora has in the system.
    func scheduled() -> [ScheduledAlarm]
    func schedule(_ plan: AlarmPlan) async throws
    func cancel(_ id: UUID)
}

/// Keeps the system's alarms equal to `AlarmPlanner`'s plan for the active session.
/// Changes are applied one at a time, in order; the first pass also clears alarms left
/// over from earlier runs (a relaunch adopts its own alarm if it's still right).
@Observable
final class AlarmService: SessionObserver {
    /// The default for sessions without a choice of their own: the setting (Settings →
    /// Sessions) as overridden by an active Focus filter.
    var enabled: Bool
    private(set) var access: AlarmAccess

    /// Called when scheduling failed, or worked again after a failure, so the plain
    /// notification can step in or out.
    @ObservationIgnored var onCoverageChanged: (() -> Void)?

    @ObservationIgnored private let scheduler: any AlarmScheduling
    @ObservationIgnored private var target: AlarmPlan?
    @ObservationIgnored private var applied: AlarmPlan?
    @ObservationIgnored private var failed: AlarmPlan?
    @ObservationIgnored private var reconciled = false
    @ObservationIgnored private var worker: Task<Void, Never>?

    init(scheduler: any AlarmScheduling, enabled: Bool) {
        self.scheduler = scheduler
        self.enabled = enabled
        access = scheduler.access
    }

    var isSupported: Bool { access != .unsupported }

    /// Whether this session's end is covered by an alarm, so the plain "Time's up"
    /// notification would only repeat it.
    func covers(_ state: SessionState, now: Date) -> Bool {
        guard let plan = AlarmPlanner.plan(for: state, enabled: enabled, access: access, now: now) else { return false }
        return failed?.matches(plan) != true
    }

    func refreshAccess() {
        access = scheduler.access
    }

    func requestAccess() async -> AlarmAccess {
        access = await scheduler.requestAccess()
        return access
    }

    func sessionDidChange(_ state: SessionState?, now: Date) {
        target = AlarmPlanner.target(for: state, enabled: enabled, access: access, now: now, applied: applied)
        guard worker == nil else { return }
        worker = Task { [weak self] in await self?.drain() }
    }

    /// Waits until the system matches the latest plan (tests, App Intents).
    func settle() async {
        while let w = worker { await w.value }
    }

    private func drain() async {
        if !reconciled {
            reconciled = true
            for alarm in scheduler.scheduled() {
                if let t = target, alarm.id == t.id, let d = alarm.fireDate, abs(d.timeIntervalSince(t.fireDate)) < 1 {
                    applied = t
                } else {
                    scheduler.cancel(alarm.id)
                }
            }
        }
        while true {
            let want = target
            if let applied, let want, applied.matches(want) { break }
            if applied == nil && want == nil { break }
            if let a = applied {
                scheduler.cancel(a.id)
                applied = nil
                continue
            }
            guard let want, failed?.matches(want) != true else { break }
            do {
                try await scheduler.schedule(want)
                applied = want
                if failed != nil {
                    failed = nil
                    onCoverageChanged?()
                }
            } catch {
                failed = want
                onCoverageChanged?()
            }
        }
        worker = nil
    }
}
