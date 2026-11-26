import Foundation

// Starting a timer while another one is active. Every entry point (cards, quick starts,
// Just 5, Recents, New Timer, routine suggestions, Siri/Shortcuts, widgets, controls) goes
// through `AppModel.requestStart`/`start(_:replacing:)`; this file is the pure part that
// decides what to do, so the rules are unit-tested in one place.

/// A timer someone wants to start: what it is, not where it was tapped.
nonisolated struct StartRequest: Equatable, Sendable {
    var label: String
    var minutes: Double?
    var hueIndex: Int
    var symbol: String
    var quickStart = false
    var isBreak = false
    var categoryID: UUID?
    var isPrivate = false
    var alarm: AlarmChoice = .default
    /// The card it came from (its "last used" date is updated).
    var presetID: UUID?
    /// Fill in the active Focus filter's category and privacy. Off where the person already
    /// saw and chose them (New Timer).
    var focusDefaults = true

    /// "Just 5 minutes".
    static var justFive: StartRequest {
        StartRequest(label: "", minutes: 5, hueIndex: 7, symbol: "leaf", quickStart: true)
    }

    /// The name as Hora shows it ("Focus" for an unnamed timer, "Break" for a break).
    var displayLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (isBreak ? "Break" : "Focus") : trimmed
    }

    /// What surfaces outside the app may say (Siri): neutral for a private timer.
    var publicLabel: String {
        guard isPrivate else { return displayLabel }
        return isBreak ? "Break" : SessionState.privateTitle
    }
}

/// How to leave the active session for the new one.
nonisolated enum ReplaceMode: Equatable, Sendable {
    /// Saved exactly as Finish would (log, learning, calendar auto-save), without the summary.
    case finish
    /// Thrown away: not logged, not learned from.
    case discard
}

/// The one compact question shown in the app.
nonisolated struct ReplacePrompt: Equatable, Sendable {
    /// The running timer's real name (in-app, so a private one shows it too) and its time.
    var title: String
    /// The default button: "Finish and start", "Finish and restart" (same timer),
    /// "End break and start" (a break is running).
    var finishTitle: String
    /// Offered only while the running session is short (see `discardableFocus`).
    var discardTitle: String?
}

nonisolated enum ReplaceDecision: Equatable, Sendable {
    /// Nothing is running: just start.
    case start
    /// The running session is a few seconds old (a mis-tap): drop it and start, no question.
    case replaceSilently
    case ask(ReplacePrompt)
}

nonisolated enum StartReplacement {
    /// Younger than this (wall clock) and nothing written into it: an accidental start.
    static let accidentalSeconds: TimeInterval = 5
    /// "Discard" is offered only under this much focus. Past it, throwing a session away by
    /// one tap loses real work; Finish keeps it, and it can still be deleted from Recents.
    static let discardableFocus: TimeInterval = 60

    static func decide(current: SessionState?, request: StartRequest, now: Date) -> ReplaceDecision {
        guard let current, !current.isFinished else { return .start }
        if isAccidental(current, now: now) { return .replaceSilently }
        let same = isSameTimer(current, request)
        let restart = same ? "restart" : "start"
        let finish = current.isBreakSession ? "End break and \(restart)" : "Finish and \(restart)"
        let discard = current.focused(at: now) < discardableFocus ? "Discard and \(restart)" : nil
        return .ask(ReplacePrompt(title: "\(current.displayLabel) · \(clock(current.focused(at: now)))",
                                  finishTitle: finish, discardTitle: discard))
    }

    /// What a non-interactive start (Siri, Shortcuts, widgets, controls, a suggestion's
    /// Start button) does: nobody can be asked, so the running session is saved as Finish
    /// would, unless it's an accidental start, which is dropped.
    static func unattendedMode(current: SessionState?, now: Date) -> ReplaceMode? {
        guard let current, !current.isFinished else { return nil }
        return isAccidental(current, now: now) ? .discard : .finish
    }

    static func isAccidental(_ s: SessionState, now: Date) -> Bool {
        s.wallElapsed(at: now) < accidentalSeconds && s.notes.isEmpty && !s.hasMeaningfulSubtasks
    }

    /// The same timer again (same name, length and kind): the dialog says "restart".
    static func isSameTimer(_ s: SessionState, _ r: StartRequest) -> Bool {
        s.isBreakSession == r.isBreak && s.isQuickStart == r.quickStart
            && s.plannedDuration == r.minutes.map { max(1, $0 * 60) }
            && LabelNormalizer.normalize(s.label) == LabelNormalizer.normalize(r.label)
    }

    /// "4:05", "1:02:03".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// The spoken/dialog result when an unattended start finished a running session
    /// ("Finished “Write thesis”, started “Reading”."); nil when nothing was finished.
    /// Public copy only: Siri may speak it on a locked phone.
    static func replacedResult(finished: SessionState?, mode: ReplaceMode?, started: StartRequest) -> String? {
        guard let finished, mode == .finish else { return nil }
        let new = started.quickStart && started.label.trimmingCharacters(in: .whitespaces).isEmpty ? "Just 5 minutes" : "“\(started.publicLabel)”"
        if finished.isBreakSession { return "Ended your break, started \(new)." }
        return "Finished “\(finished.publicLabel)”, started \(new)."
    }
}
