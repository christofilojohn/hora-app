import Foundation
import UserNotifications

/// Soft daily focus target: off, or 2 h to 8 h in 30-minute steps.
nonisolated enum DailyTarget {
    static let minimum = 120
    static let maximum = 480
    static let step = 30
    static var options: [Int] { Array(stride(from: minimum, through: maximum, by: step)) }

    /// 0 (off) stays off; anything else is clamped into range and snapped to a step (so an
    /// old 30-minute target becomes 2 h).
    static func normalize(_ minutes: Int) -> Int {
        guard minutes > 0 else { return 0 }
        let clamped = min(max(minutes, minimum), maximum)
        return Int((Double(clamped) / Double(step)).rounded()) * step
    }
}

/// Schedules the "Set a timer for …?" suggestions as local notifications. The plan is
/// recomputed from the learner's recent history only when something that matters changed
/// (a session finished or started, the day rolled over, the setting changed), never by
/// rescanning everything, and the previous batch is replaced as a whole.
final class SuggestionService {
    static let categoryID = "hora.suggestion"
    static let startAction = "hora.suggestion.start"
    static let notTodayAction = "hora.suggestion.notToday"
    static let ledgerKey = "suggestionLedger"

    private let center = UNUserNotificationCenter.current()
    private let defaults: UserDefaults
    private(set) var ledger: SuggestionLedger {
        didSet { if let data = try? JSONEncoder().encode(ledger) { defaults.set(data, forKey: Self.ledgerKey) } }
    }
    /// The patterns behind the current plan (for resolving a notification's key).
    private(set) var patterns: [RoutinePattern] = []
    private var lastPlanSignature: String?
    /// Off in unit tests: nothing touches the notification centre.
    private let schedulesNotifications: Bool

    init(defaults: UserDefaults, schedulesNotifications: Bool = true) {
        self.defaults = defaults
        self.schedulesNotifications = schedulesNotifications
        ledger = defaults.data(forKey: Self.ledgerKey).flatMap { try? JSONDecoder().decode(SuggestionLedger.self, from: $0) } ?? SuggestionLedger()
    }

    static var category: UNNotificationCategory {
        UNNotificationCategory(
            identifier: categoryID,
            actions: [
                UNNotificationAction(identifier: startAction, title: "Start", options: [.foreground]),
                UNNotificationAction(identifier: notTodayAction, title: "Not today", options: []),
            ],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
    }

    /// Recomputes and replaces the scheduled suggestions. `revision` and the day make the
    /// signature: an unchanged history on the same day with the same session state is a
    /// no-op.
    func refresh(enabled: Bool, history: [SessionSample], revision: Int, now: Date, busyUntil: Date?, calendar: Calendar = .current) {
        guard enabled else {
            clear()
            patterns = []
            lastPlanSignature = nil
            return
        }
        let day = calendar.startOfDay(for: now)
        let signature = "\(revision)|\(day.timeIntervalSinceReferenceDate)|\(busyUntil?.timeIntervalSinceReferenceDate ?? 0)"
        guard signature != lastPlanSignature else { return }
        lastPlanSignature = signature

        patterns = RoutineDetector.detect(history: history, now: now, calendar: calendar)
        // Labels done today: only today's tail of the (sorted) history.
        var doneToday = Set<String>()
        for s in history.reversed() {
            guard s.start >= day else { break }
            doneToday.insert(s.labelKey)
        }
        let plan = SuggestionPlanner.plan(patterns: patterns, now: now, calendar: calendar, doneToday: doneToday,
                                          ledger: ledger, busyUntil: busyUntil)
        clear()
        ledger.scheduledIDs = plan.map { $0.identifier(calendar: calendar) }
        guard schedulesNotifications else { return }
        for p in plan {
            let copy = SuggestionPlanner.copy(for: p.pattern)
            let content = UNMutableNotificationContent()
            content.title = copy.title
            content.body = copy.body
            content.sound = .default
            content.categoryIdentifier = Self.categoryID
            content.threadIdentifier = Self.categoryID
            // Name-free: the key is a hash; the app looks the label up in its own history.
            content.userInfo = ["pattern": p.pattern.id]
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: p.fireDate)
            center.add(UNNotificationRequest(identifier: p.identifier(calendar: calendar), content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
        }
    }

    /// Forces the next `refresh` to recompute (e.g. after a dismissal changed the ledger).
    func invalidate() { lastPlanSignature = nil }

    func clear() {
        let ids = ledger.scheduledIDs
        guard !ids.isEmpty else { return }
        if schedulesNotifications {
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
        ledger.scheduledIDs = []
    }

    func pattern(id: String) -> RoutinePattern? {
        patterns.first { $0.id == id }
    }

    func dismissed(_ patternID: String, now: Date = .now) {
        ledger.dismissed(patternID, now: now)
        invalidate()
    }

    func accepted(_ patternID: String) {
        ledger.accepted(patternID)
    }
}
