import Foundation
import UserNotifications

/// Schedules the single "time's up" local notification for the active countdown, at the
/// absolute date the countdown hits zero. Rescheduled on every change (pause removes it,
/// resume puts it back with the new end date). Skipped when an alarm already covers that
/// end (`alarmCovers`), so the end never alerts twice.
final class NotificationService: SessionObserver {
    static let endIdentifier = "hora.countdown.end"
    private let center = UNUserNotificationCenter.current()
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// The centre holds its delegate weakly, so keep it alive here.
    private let foregroundPresenter = ForegroundPresenter()

    /// Whether a suggestion that fires while Hora is open should show (not while a session
    /// runs, not for a label already done today). Set by the app model.
    var shouldPresentSuggestion: ((String) -> Bool)? {
        get { foregroundPresenter.shouldPresentSuggestion }
        set { foregroundPresenter.shouldPresentSuggestion = newValue }
    }

    /// A suggestion was answered: (pattern id, action identifier).
    var onSuggestionResponse: ((String, String) -> Void)? {
        get { foregroundPresenter.onSuggestionResponse }
        set { foregroundPresenter.onSuggestionResponse = newValue }
    }

    /// Whether an AlarmKit alarm rings at this session's end instead. Set by the app model.
    var alarmCovers: ((SessionState, Date) -> Bool)?

    init() {
        center.delegate = foregroundPresenter
        center.setNotificationCategories([SuggestionService.category])
    }

    func refreshStatus() async {
        authorization = await center.notificationSettings().authorizationStatus
    }

    func requestAuthorizationIfNeeded() async {
        await refreshStatus()
        guard authorization == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await refreshStatus()
    }

    /// "Timer ended": told at once when another device ended the timer this one was
    /// running and Hora isn't on screen. One per timer.
    func postTimerEnded(id: UUID, body: String) {
        let content = UNMutableNotificationContent()
        content.title = TimerEndNotice.title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: Self.endedPrefix + id.uuidString, content: content, trigger: nil))
    }

    func removeTimerEnded(id: UUID) {
        center.removeDeliveredNotifications(withIdentifiers: [Self.endedPrefix + id.uuidString])
    }

    static let endedPrefix = "hora.timer.ended."

    func sessionDidChange(_ state: SessionState?, now: Date) {
        center.removePendingNotificationRequests(withIdentifiers: [Self.endIdentifier])
        guard let state, let end = state.countdownEndDate(at: now), end.timeIntervalSince(now) >= 1 else { return }
        if alarmCovers?(state, now) == true { return }

        let content = UNMutableNotificationContent()
        if state.isBreakSession {
            content.title = "Break's up"
        } else if state.isQuickStart {
            content.title = "Five minutes done"
            content.body = "Keep going?"
        } else {
            content.title = "Time's up"
            content.body = state.publicLabel
        }
        content.sound = .default
        // Breaks through a Focus that allows time-sensitive notifications (the user decides
        // per Focus); needs only the time-sensitive entitlement, no approval.
        content.interruptionLevel = .timeSensitive

        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: end)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.endIdentifier, content: content, trigger: trigger))
    }
}

/// Without a delegate iOS silently drops notifications that fire while the app is open,
/// so the end of a countdown would pass with only a haptic. Show it as a banner with sound.
private final class ForegroundPresenter: NSObject, UNUserNotificationCenterDelegate {
    var shouldPresentSuggestion: ((String) -> Bool)?
    var onSuggestionResponse: ((String, String) -> Void)?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let content = notification.request.content
        if content.categoryIdentifier == SuggestionService.categoryID,
           let id = content.userInfo["pattern"] as? String,
           shouldPresentSuggestion?(id) == false {
            return []
        }
        return [.banner, .list, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let content = response.notification.request.content
        guard content.categoryIdentifier == SuggestionService.categoryID,
              let id = content.userInfo["pattern"] as? String else { return }
        onSuggestionResponse?(id, response.actionIdentifier)
    }
}
