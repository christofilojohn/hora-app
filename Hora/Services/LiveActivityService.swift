import ActivityKit
import Foundation
import Observation

/// Mirrors the active session into a Live Activity (Lock Screen + Dynamic Island).
///
/// Starts one when a session starts, updates it only when what it shows changes (pause,
/// resume, split, rename, overtime), ends it when the session finishes. The clock inside
/// advances on its own (see `FocusActivityState`), so there are no per-second updates and
/// no pushes. Updates are chained so they apply in order, and `settle()` lets an App Intent
/// wait for the last one before the system suspends the app again.
@Observable
final class LiveActivityService: SessionObserver {
    /// Whether the user allows Live Activities for Hora (iOS Settings).
    private(set) var areEnabled: Bool
    private(set) var lastError: String?

    @ObservationIgnored private var activity: Activity<FocusActivityAttributes>?
    @ObservationIgnored private var lastSent: FocusActivityState?
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var enablementTask: Task<Void, Never>?
    @ObservationIgnored private var dismissedSessionID: UUID?
    /// Whether the activity's Pause/Resume button works without unlocking (a setting). Call
    /// `sessionDidChange` (a broadcast) after changing it to refresh a running activity.
    @ObservationIgnored var allowsLockControl = true

    init() {
        areEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        enablementTask = Task { [weak self] in
            for await enabled in ActivityAuthorizationInfo().activityEnablementUpdates {
                self?.areEnabled = enabled
            }
        }
    }

    /// Ends activities left behind by a previous run (crash, kill, a session finished while
    /// the app wasn't around) and adopts the one that belongs to `activeSessionID`.
    func cleanUpStale(activeSessionID: UUID?) {
        let keep = activeSessionID?.uuidString
        for a in Activity<FocusActivityAttributes>.activities {
            if a.attributes.sessionID == keep, activity == nil, a.activityState == .active || a.activityState == .stale {
                activity = a
                lastSent = nil
            } else if a.attributes.sessionID != keep || a.id != activity?.id {
                enqueueEnd(id: a.id)
            }
        }
    }

    func sessionDidChange(_ state: SessionState?, now: Date) {
        guard let state, !state.isFinished else {
            endCurrent()
            return
        }
        var content = FocusActivityState.make(from: state, now: now)
        content.lockControl = allowsLockControl ? true : nil
        // The person swiped this session's activity away: respect that until the next session.
        if let activity, activity.attributes.sessionID == state.id.uuidString, activity.activityState == .dismissed {
            dismissedSessionID = state.id
        }
        if dismissedSessionID == state.id { return }
        if let activity, activity.attributes.sessionID == state.id.uuidString,
           activity.activityState == .active || activity.activityState == .stale,
           activity.attributes.symbol == state.publicSymbol {
            guard content != lastSent else { return }
            lastSent = content
            let id = activity.id
            let update = ActivityContent(state: content, staleDate: content.overtimeBeginsAt)
            enqueue { await Self.update(id: id, update) }
            return
        }
        endCurrent()
        start(state, content: content)
    }

    /// Waits for every queued request/update/end to finish.
    func settle() async {
        await queue?.value
    }

    private func start(_ state: SessionState, content: FocusActivityState) {
        areEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        guard areEnabled else { return }
        // Attributes are fixed for an activity's life: making a session private (or not)
        // replaces the activity, so the symbol follows.
        let attributes = FocusActivityAttributes(sessionID: state.id.uuidString, hueIndex: state.hueIndex, symbol: state.publicSymbol)
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: content, staleDate: content.overtimeBeginsAt),
                pushType: nil
            )
            lastSent = content
            lastError = nil
        } catch {
            // Disabled in Settings, too many activities, or the app isn't allowed to start one
            // right now. The timer works the same without it.
            activity = nil
            lastSent = nil
            lastError = error.localizedDescription
        }
    }

    private func endCurrent() {
        guard let a = activity else { return }
        activity = nil
        lastSent = nil
        enqueueEnd(id: a.id)
    }

    private func enqueueEnd(id: String) {
        enqueue { await Self.end(id: id) }
    }

    // Activity handles aren't Sendable: look them up by id where they're used instead of
    // carrying one across isolation domains.
    private nonisolated static func update(id: String, _ content: ActivityContent<FocusActivityState>) async {
        await Activity<FocusActivityAttributes>.activities.first { $0.id == id }?.update(content)
    }

    private nonisolated static func end(id: String) async {
        await Activity<FocusActivityAttributes>.activities.first { $0.id == id }?.end(nil, dismissalPolicy: .immediate)
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task { @MainActor in
            await previous?.value
            await work()
        }
    }
}
