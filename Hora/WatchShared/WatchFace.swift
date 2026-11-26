import Foundation

/// What the watch draws for a session at one instant: pure, derived from the phone's
/// snapshot and `now`, so the watch app, its complications and the tests agree. The clock
/// itself is described by dates (`Clock`), so `Text(timerInterval:)` keeps it moving with
/// the app in the background or in Always On.
nonisolated struct WatchFace: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case running, paused, overtime }

    enum Clock: Equatable, Sendable {
        /// Counting down to `ends`; `starts` is where a progress ring begins.
        case countdown(starts: Date, ends: Date)
        /// Counting up from `from` (open-ended timers).
        case countUp(from: Date)
        /// Overtime since `since`, shown as "+3:05".
        case overtime(since: Date)
        /// Paused: a fixed value ("+" in front when it is overtime).
        case frozen(seconds: Double, overtime: Bool)
    }

    var phase: Phase
    var clock: Clock
    var label: String
    var subtask: String?
    var hueIndex: Int
    var symbol: String
    var isBreak: Bool
    var isPrivate: Bool
    var isCountdown: Bool
    /// The disc's wedge, 0...1: plan left for a countdown, the current hour for a count-up.
    var wedge: Double
    /// The overtime ring, 0...1 (one lap = one more planned length); nil when not overtime.
    var overtimeRing: Double?
    /// When this face next changes on its own (a running countdown reaching zero): the
    /// timeline entry and haptic date.
    var reachesZeroAt: Date?

    /// "Running", "Paused", "Overtime" (a break says "Break" while it runs).
    var stateTitle: String {
        switch phase {
        case .running: isBreak ? "Break" : "Running"
        case .paused: "Paused"
        case .overtime: "Overtime"
        }
    }

    var isPaused: Bool { phase == .paused }

    static func make(_ session: WatchSession, now: Date) -> WatchFace {
        let s = session.state
        let planned = s.plannedSeconds.flatMap { $0 > 0 ? $0 : nil }
        var phase: Phase = s.isRunning ? .running : .paused
        let clock: Clock
        var wedge = 1.0
        var ring: Double?
        var zero: Date?

        func overtimeRing(_ over: Double) -> Double? {
            guard let planned else { return nil }
            return max(0.004, (over / planned).truncatingRemainder(dividingBy: 1))
        }

        switch (s.clock, s.isRunning) {
        case (.countdown, true):
            let remaining = s.anchor.timeIntervalSince(now)
            if remaining > 0 {
                clock = .countdown(starts: s.progressStart ?? s.anchor, ends: s.anchor)
                wedge = planned.map { min(1, max(0, remaining / $0)) } ?? 1
                zero = s.anchor
            } else {
                phase = .overtime
                clock = .overtime(since: s.anchor)
                wedge = 0
                ring = overtimeRing(-remaining)
            }
        case (.overtime, true):
            phase = .overtime
            clock = .overtime(since: s.anchor)
            wedge = 0
            ring = overtimeRing(max(0, now.timeIntervalSince(s.anchor)))
        case (.countUp, true):
            clock = .countUp(from: s.anchor)
            wedge = max(0, now.timeIntervalSince(s.anchor)).truncatingRemainder(dividingBy: 3600) / 3600
        case (.countdown, false):
            clock = .frozen(seconds: s.frozenSeconds, overtime: false)
            wedge = s.frozenFraction
        case (.overtime, false):
            clock = .frozen(seconds: s.frozenSeconds, overtime: true)
            wedge = 0
            ring = overtimeRing(s.frozenSeconds)
        case (.countUp, false):
            clock = .frozen(seconds: s.frozenSeconds, overtime: false)
            wedge = s.frozenSeconds.truncatingRemainder(dividingBy: 3600) / 3600
        }

        return WatchFace(phase: phase, clock: clock, label: s.label, subtask: s.subtask, hueIndex: session.hueIndex,
                         symbol: session.symbol, isBreak: s.isBreak, isPrivate: s.isPrivate == true,
                         isCountdown: s.clock != .countUp, wedge: wedge, overtimeRing: ring, reachesZeroAt: zero)
    }

    /// A fixed rendering of the clock at `now` ("12:04", "+3:05"), for accessibility and
    /// places that can't use a live timer text.
    func clockText(at now: Date) -> String {
        switch clock {
        case .countdown(_, let ends): Self.format(max(0, ends.timeIntervalSince(now)))
        case .countUp(let from): Self.format(max(0, now.timeIntervalSince(from)))
        case .overtime(let since): "+" + Self.format(max(0, now.timeIntervalSince(since)))
        case .frozen(let seconds, let overtime): (overtime ? "+" : "") + Self.format(seconds)
        }
    }

    /// "4:05", "25:00", "1:02:03".
    static func format(_ seconds: TimeInterval) -> String {
        let total = Int(abs(seconds).rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// The confirm the watch shows before a start replaces the running session (the phone then
/// finishes it, as Siri and widgets do).
nonisolated enum WatchReplaceCopy {
    static func title(running: WatchSession) -> String {
        running.state.isBreak ? "End break and start?" : "Finish \(running.state.label) and start?"
    }

    static func button(running: WatchSession) -> String {
        running.state.isBreak ? "End break and start" : "Finish and start"
    }
}

/// Commands the watch sent while the iPhone was out of reach (queued with
/// `transferUserInfo`). While any is outstanding the watch says "Waiting for iPhone"; the
/// countdown stays correct because it comes from the last snapshot's dates.
nonisolated struct WatchOutbox: Codable, Equatable, Sendable {
    /// After this long a queued command is given up on (the phone drops it as stale too).
    static let giveUpAfter: TimeInterval = 10 * 60

    private(set) var pending: [WatchCommand] = []

    var isWaiting: Bool { !pending.isEmpty }

    mutating func enqueue(_ command: WatchCommand) {
        pending.append(command)
    }

    mutating func remove(id: UUID) {
        pending.removeAll { $0.id == id }
    }

    /// Clears what the phone says it handled, and what is too old to matter.
    mutating func reconcile(with context: WatchContext, now: Date) {
        let handled = Set(context.handled)
        pending.removeAll { handled.contains($0.id) || now.timeIntervalSince($0.issuedAt) > Self.giveUpAfter }
    }

    mutating func expire(now: Date) {
        pending.removeAll { now.timeIntervalSince($0.issuedAt) > Self.giveUpAfter }
    }
}

/// Which context to keep when one arrives: never go back to an older one.
nonisolated enum WatchContextMerge {
    static func accept(_ incoming: WatchContext, over current: WatchContext?) -> Bool {
        guard let current else { return true }
        return incoming.revision >= current.revision
    }
}
