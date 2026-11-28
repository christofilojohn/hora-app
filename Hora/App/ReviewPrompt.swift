import Foundation

/// When to ask for an App Store rating: after the third finished focus session on this
/// device, at a calm moment (the summary was just closed), once per app version and not
/// more often than every four months. The system decides whether the prompt really shows
/// (at most three times a year, and never when ratings prompts are off in the App Store's
/// settings). Kept in defaults; nothing about it leaves the device.
nonisolated struct ReviewPrompt: Codable, Equatable, Sendable {
    static let sessionsNeeded = 3
    static let minimumFocus: TimeInterval = 60
    static let interval: TimeInterval = 120 * 24 * 3600

    private(set) var finished = 0
    private(set) var askedVersion: String?
    private(set) var askedAt: Date?

    /// Counts a finished focus session (not a break, not a few seconds started by mistake).
    mutating func sessionFinished(focused: TimeInterval, isBreak: Bool) {
        guard !isBreak, focused >= Self.minimumFocus else { return }
        finished += 1
    }

    func shouldAsk(version: String, now: Date) -> Bool {
        guard finished >= Self.sessionsNeeded, askedVersion != version else { return false }
        if let askedAt, now.timeIntervalSince(askedAt) < Self.interval { return false }
        return true
    }

    mutating func markAsked(version: String, now: Date) {
        askedVersion = version
        askedAt = now
    }
}
