import Foundation

// MARK: - Time source

/// Anything that can tell the engine what time it is. Injected so tests can drive time by hand.
nonisolated protocol TimeSource: Sendable {
    func now() -> Date
}

nonisolated struct SystemTimeSource: TimeSource {
    func now() -> Date { Date() }
}

// MARK: - Value types

/// Whether a timer rings as an alarm at zero: Default follows the Focus filter, then the
/// "Alarm when time's up" setting; On and Off are the timer's own choice.
nonisolated enum AlarmChoice: Int, Codable, CaseIterable, Sendable, Identifiable {
    case `default` = 0
    case on = 1
    case off = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .default: "Default"
        case .on: "On"
        case .off: "Off"
        }
    }

    /// Stored on a session only when explicit (nil = Default).
    var explicit: AlarmChoice? { self == .default ? nil : self }
}

/// Who decides whether a countdown rings. The one place the precedence lives:
/// a session's (or its timer's) explicit On/Off, then the active Focus filter, then the
/// "Alarm when time's up" setting.
nonisolated enum AlarmPolicy {
    static func rings(choice: AlarmChoice?, focusFilter: Bool?, setting: Bool) -> Bool {
        switch choice {
        case .on: true
        case .off: false
        case .default, nil: focusFilter ?? setting
        }
    }
}

nonisolated enum PauseReason: String, Codable, CaseIterable, Sendable, Identifiable {
    case takingBreak = "break"
    case distracted
    case interrupted
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .takingBreak: "Break"
        case .distracted: "Distracted"
        case .interrupted: "Interrupted"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .takingBreak: "cup.and.saucer"
        case .distracted: "sparkles"
        case .interrupted: "bell"
        case .other: "ellipsis"
        }
    }
}

/// A stretch of focused (running) time.
nonisolated struct RunSegment: Codable, Equatable, Sendable {
    var start: Date
    var end: Date?
}

/// A stretch of paused time, with an optional reason the user tapped.
nonisolated struct PauseRecord: Codable, Equatable, Sendable, Identifiable {
    var id: UUID = UUID()
    var start: Date
    var end: Date?
    var reason: PauseReason?
}

/// A lap-style subtask. Its focused time is measured on the session's focused-time axis,
/// so pauses inside a subtask never count towards it.
nonisolated struct SubtaskRecord: Codable, Equatable, Sendable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var startedAt: Date
    var focusedAtStart: TimeInterval
    var endedAt: Date?
    var focusedAtEnd: TimeInterval?
}

/// A stray thought parked during a session.
nonisolated struct ParkingNote: Codable, Equatable, Sendable, Identifiable {
    var id: UUID = UUID()
    var text: String
    var createdAt: Date
}

/// The complete, serialisable state of one focus session.
///
/// Every number shown to the user is derived from the timestamps stored here and a `now`
/// argument; nothing ticks. That is what lets a session survive backgrounding, app kill
/// and relaunch: persist this value, load it later, and the maths still holds.
nonisolated struct SessionState: Codable, Equatable, Sendable, Identifiable {
    var id: UUID = UUID()
    var label: String
    /// Planned focus duration in seconds. `nil` means open-ended (count-up).
    var plannedDuration: TimeInterval?
    var hueIndex: Int
    var symbol: String
    var startedAt: Date
    var runs: [RunSegment]
    var pauses: [PauseRecord] = []
    var subtasks: [SubtaskRecord]
    var notes: [ParkingNote] = []
    var finishedAt: Date?
    var placeID: UUID?
    /// Started from the "Just 5 minutes" button.
    var isQuickStart: Bool = false
    /// A break timer rather than focus. Optional so JSON written before breaks existed
    /// still decodes; read it through `isBreakSession`.
    var isBreak: Bool?
    /// The category (what this colour means), if any. Optional, so older JSON decodes.
    var categoryID: UUID?
    /// Private: the name stays inside the app (log, Insights, learning) and is replaced by
    /// neutral copy on every public surface. Optional, so older JSON decodes.
    var isPrivate: Bool?
    /// This session's own alarm choice (from its timer card, the New Timer sheet or the bell
    /// in Focus). Nil = Default (follow the Focus filter, then the setting). Optional, so
    /// older JSON decodes.
    var alarm: AlarmChoice?
    /// The length it was started with, which "Restart" goes back to (`plannedDuration`
    /// moves with "keep going"). Optional, so older JSON decodes.
    var initialDuration: TimeInterval?

    static func start(
        label: String,
        plannedDuration: TimeInterval?,
        hueIndex: Int = 0,
        symbol: String = "timer",
        isQuickStart: Bool = false,
        isBreak: Bool = false,
        categoryID: UUID? = nil,
        isPrivate: Bool = false,
        alarm: AlarmChoice = .default,
        at now: Date
    ) -> SessionState {
        SessionState(
            label: label,
            plannedDuration: plannedDuration.map { max(1, $0) },
            hueIndex: hueIndex,
            symbol: symbol,
            startedAt: now,
            runs: [RunSegment(start: now)],
            subtasks: [SubtaskRecord(name: "", startedAt: now, focusedAtStart: 0)],
            isQuickStart: isQuickStart,
            isBreak: isBreak ? true : nil,
            categoryID: categoryID,
            isPrivate: isPrivate ? true : nil,
            alarm: alarm.explicit,
            initialDuration: plannedDuration.map { max(1, $0) }
        )
    }
}

// MARK: - Derived values

nonisolated extension SessionState {
    var isFinished: Bool { finishedAt != nil }
    var isRunning: Bool { !isFinished && runs.last.map { $0.end == nil } == true }
    var isPaused: Bool { !isFinished && !isRunning }
    var isCountdown: Bool { plannedDuration != nil }
    var isBreakSession: Bool { isBreak == true }

    /// The latest timestamp recorded anywhere in the session. Mutations never go earlier
    /// than this, which keeps the maths sane if the device clock jumps backwards.
    var lastEventDate: Date {
        var latest = startedAt
        for r in runs { latest = max(latest, r.end ?? r.start) }
        for p in pauses { latest = max(latest, p.end ?? p.start) }
        if let f = finishedAt { latest = max(latest, f) }
        return latest
    }

    /// The instant used for "live" calculations: frozen at `finishedAt` once finished.
    private func effectiveNow(_ now: Date) -> Date {
        if let finishedAt { return finishedAt }
        return max(now, lastEventDate)
    }

    func focused(at now: Date) -> TimeInterval {
        let t = effectiveNow(now)
        return runs.reduce(0) { $0 + max(0, ($1.end ?? t).timeIntervalSince($1.start)) }
    }

    func paused(at now: Date) -> TimeInterval {
        let t = effectiveNow(now)
        return pauses.reduce(0) { $0 + max(0, ($1.end ?? t).timeIntervalSince($1.start)) }
    }

    /// Wall-clock time since the session started (focused + paused).
    func wallElapsed(at now: Date) -> TimeInterval {
        max(0, effectiveNow(now).timeIntervalSince(startedAt))
    }

    /// Remaining countdown time; negative once in overtime; `nil` for open-ended sessions.
    func remaining(at now: Date) -> TimeInterval? {
        plannedDuration.map { $0 - focused(at: now) }
    }

    func overtime(at now: Date) -> TimeInterval {
        guard let plannedDuration else { return 0 }
        return max(0, focused(at: now) - plannedDuration)
    }

    func isOvertime(at now: Date) -> Bool {
        guard let r = remaining(at: now) else { return false }
        return r <= 0
    }

    /// Fraction of the planned time still left, 0...1. Open-ended sessions return 1.
    func remainingFraction(at now: Date) -> Double {
        guard let plannedDuration, let r = remaining(at: now) else { return 1 }
        return min(1, max(0, r / plannedDuration))
    }

    /// When the countdown reaches zero if the user keeps going without pausing.
    /// `nil` when paused, finished, open-ended, or already in overtime.
    func countdownEndDate(at now: Date) -> Date? {
        guard isRunning, let r = remaining(at: now), r > 0 else { return nil }
        return effectiveNow(now).addingTimeInterval(r)
    }

    var currentSubtask: SubtaskRecord? { subtasks.last }

    func focused(of subtask: SubtaskRecord, at now: Date) -> TimeInterval {
        max(0, (subtask.focusedAtEnd ?? focused(at: now)) - subtask.focusedAtStart)
    }

    /// Subtasks are only interesting once the user has split at least once or named one.
    var hasMeaningfulSubtasks: Bool {
        subtasks.count > 1 || subtasks.contains { !$0.name.isEmpty }
    }

    var displayLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (isBreakSession ? "Break" : "Focus") : trimmed
    }

    var isPrivateSession: Bool { isPrivate == true }

    /// What surfaces outside the app may show (Lock Screen, Dynamic Island, widgets,
    /// notifications, Siri, the calendar): the name, or neutral copy for a private session.
    var publicLabel: String {
        guard isPrivateSession else { return displayLabel }
        return isBreakSession ? "Break" : SessionState.privateTitle
    }

    static let privateTitle = "Focus session"

    /// The symbol public surfaces show: a lock for a private session (a card's own symbol,
    /// e.g. a graduation cap, could give the subject away).
    var publicSymbol: String { isPrivateSession ? "lock.fill" : symbol }

    /// Subtask in progress as it may appear outside the app (generic for private sessions).
    var publicSubtaskTitle: String? {
        guard let title = currentSubtaskTitle else { return nil }
        return isPrivateSession ? "Part \(subtasks.count)" : title
    }

    /// Name of the subtask in progress, or nil when the user hasn't split or named one.
    var currentSubtaskTitle: String? {
        guard hasMeaningfulSubtasks, let current = subtasks.last else { return nil }
        return current.name.isEmpty ? "Part \(subtasks.count)" : current.name
    }

    func pauseCount(for reason: PauseReason?) -> Int {
        pauses.filter { $0.reason == reason }.count
    }
}

// MARK: - Mutations

nonisolated extension SessionState {
    mutating func pause(at now: Date) {
        guard isRunning else { return }
        let t = max(now, lastEventDate)
        runs[runs.count - 1].end = t
        pauses.append(PauseRecord(start: t))
    }

    mutating func resume(at now: Date) {
        guard isPaused else { return }
        let t = max(now, lastEventDate)
        if let i = pauses.indices.last, pauses[i].end == nil {
            pauses[i].end = t
        }
        runs.append(RunSegment(start: t))
    }

    mutating func togglePause(at now: Date) {
        isRunning ? pause(at: now) : resume(at: now)
    }

    /// Tags a pause with a reason. Defaults to the most recent pause.
    mutating func setPauseReason(_ reason: PauseReason?, pauseID: UUID? = nil) {
        let index = pauseID.flatMap { id in pauses.firstIndex { $0.id == id } } ?? pauses.indices.last
        guard let index else { return }
        pauses[index].reason = reason
    }

    /// Closes the current subtask and starts the next one (like a stopwatch lap).
    mutating func split(at now: Date, nextName: String = "") {
        guard !isFinished else { return }
        let t = max(now, lastEventDate)
        let f = focused(at: t)
        if let i = subtasks.indices.last {
            subtasks[i].endedAt = t
            subtasks[i].focusedAtEnd = f
        }
        subtasks.append(SubtaskRecord(name: nextName, startedAt: t, focusedAtStart: f))
    }

    mutating func renameSubtask(_ id: UUID, to name: String) {
        guard let i = subtasks.firstIndex(where: { $0.id == id }) else { return }
        subtasks[i].name = name
    }

    mutating func addNote(_ text: String, at now: Date) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        notes.append(ParkingNote(text: trimmed, createdAt: now))
    }

    mutating func removeNote(_ id: UUID) {
        notes.removeAll { $0.id == id }
    }

    /// Extends a countdown so that `minutes` more focus are left from now (used by
    /// "Just 5 minutes → keep going"). Passing `nil` turns it into an open-ended session.
    mutating func keepGoing(addingMinutes minutes: Double?, at now: Date) {
        guard !isFinished else { return }
        guard let minutes else {
            plannedDuration = nil
            return
        }
        plannedDuration = focused(at: now) + minutes * 60
    }

    /// Starts the same timer again from now, at the length it was started with. The time
    /// so far is dropped (it is not logged), and with it the pauses and subtasks; parked
    /// notes stay. `startedAt` moves, so the calendar event written at the end starts here.
    mutating func restart(at now: Date) {
        guard !isFinished else { return }
        startedAt = now
        runs = [RunSegment(start: now)]
        pauses = []
        subtasks = [SubtaskRecord(name: subtasks.first?.name ?? "", startedAt: now, focusedAtStart: 0)]
        if let initialDuration { plannedDuration = initialDuration }
    }

    mutating func finish(at now: Date) {
        guard !isFinished else { return }
        let t = max(now, lastEventDate)
        if isRunning {
            runs[runs.count - 1].end = t
        } else if let i = pauses.indices.last, pauses[i].end == nil {
            pauses[i].end = t
        }
        let f = focused(at: t)
        if let i = subtasks.indices.last, subtasks[i].endedAt == nil {
            subtasks[i].endedAt = t
            subtasks[i].focusedAtEnd = f
        }
        finishedAt = t
    }
}
