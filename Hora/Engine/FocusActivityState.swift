import Foundation

/// The small, self-advancing description of a session that a Live Activity, a widget or
/// any other out-of-process surface needs. Shared with the widget extension.
///
/// Nothing in here ticks. A running clock is described by an `anchor` date that the system
/// renders with `Text(_:style: .timer)` / `Text(timerInterval:)`, so the display keeps moving
/// without the app running and without pushes:
/// - `.countdown`: `anchor` is when the countdown reaches zero. `Text(anchor, style: .timer)`
///   counts down to it and then counts *up* past it, which is exactly Hora' overtime.
/// - `.overtime` / `.countUp`: `anchor` is the virtual instant the counted-up value was zero.
/// A paused session shows `frozenSeconds` instead.
nonisolated struct FocusActivityState: Codable, Hashable, Sendable {
    enum Phase: String, Codable, Hashable, Sendable { case running, paused }
    enum Clock: String, Codable, Hashable, Sendable { case countdown, overtime, countUp }

    var label: String
    var subtask: String?
    var phase: Phase
    var clock: Clock
    var anchor: Date
    var frozenSeconds: Double
    var plannedSeconds: Double?
    var isBreak: Bool
    var isQuickStart: Bool
    /// The session is private: `label`/`subtask` already hold neutral copy; surfaces may
    /// add a lock glyph. Optional so older snapshots and activities decode.
    var isPrivate: Bool?
    /// The Live Activity's Pause/Resume button works while the device is locked (Settings →
    /// "Pause from Lock Screen"). Optional so older snapshots and activities decode; nil
    /// means it asks for an unlock first.
    var lockControl: Bool?
    /// Whether the Live Activity / Dynamic Island shows a Split button (never on a break).
    /// Content states from older builds may carry a `splitLocked` key; decoding ignores it.
    var showsSplit: Bool { !isBreak }

    var isRunning: Bool { phase == .running }

    /// Start of the interval a countdown progress bar should cover (`anchor - planned`):
    /// with pauses taken into account, because `anchor` already moved by the paused time.
    var progressStart: Date? {
        guard clock == .countdown, let plannedSeconds else { return nil }
        return anchor.addingTimeInterval(-plannedSeconds)
    }

    /// Fraction of the plan still left when frozen (paused), 0...1. (`frozenSeconds` is 0
    /// while running, so equal states stay equal as time passes.)
    var frozenFraction: Double {
        guard clock == .countdown, let plannedSeconds, plannedSeconds > 0 else { return clock == .overtime ? 0 : 1 }
        return min(1, max(0, frozenSeconds / plannedSeconds))
    }

    /// Fraction of the plan already done when frozen (paused), 0...1: what a progress bar
    /// that fills up shows. Overtime is full; an open-ended timer has no plan to fill.
    var frozenCompletion: Double {
        guard clock == .countdown, let plannedSeconds, plannedSeconds > 0 else { return clock == .overtime ? 1 : 0 }
        return 1 - frozenFraction
    }

    /// When a running countdown will cross into overtime. Used as the activity's stale date
    /// so the system re-renders it with the overtime look at the right moment.
    var overtimeBeginsAt: Date? {
        clock == .countdown && phase == .running ? anchor : nil
    }

    /// Derived from the session alone. Anchors are rounded to whole seconds and a paused
    /// session is measured at its last event, so calling this twice for an unchanged session
    /// gives an equal value: callers can skip redundant Live Activity / widget updates.
    static func make(from s: SessionState, now: Date) -> FocusActivityState {
        let ref = s.isRunning ? max(now, s.lastEventDate) : s.lastEventDate
        let focused = s.focused(at: ref)
        let clock: Clock
        let anchor: Date
        let frozen: Double
        if let remaining = s.remaining(at: ref) {
            if remaining > 0 {
                clock = .countdown
                anchor = ref.addingTimeInterval(remaining)
                frozen = remaining
            } else {
                clock = .overtime
                anchor = ref.addingTimeInterval(remaining) // remaining <= 0: when overtime began
                frozen = -remaining
            }
        } else {
            clock = .countUp
            anchor = ref.addingTimeInterval(-focused)
            frozen = focused
        }
        return FocusActivityState(
            label: s.publicLabel,
            subtask: s.publicSubtaskTitle,
            phase: s.isRunning ? .running : .paused,
            clock: clock,
            anchor: Date(timeIntervalSinceReferenceDate: anchor.timeIntervalSinceReferenceDate.rounded()),
            frozenSeconds: s.isRunning ? 0 : frozen.rounded(.down),
            plannedSeconds: s.plannedDuration,
            isBreak: s.isBreakSession,
            isQuickStart: s.isQuickStart,
            isPrivate: s.isPrivateSession ? true : nil
        )
    }
}
