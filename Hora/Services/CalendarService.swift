import EventKit
import EventKitUI
import SwiftUI

/// Writes finished sessions to the calendar.
///
/// Two paths:
/// - "Save to Calendar" opens the system event editor, pre-filled (and pre-set to the chosen
///   calendar when Hora may see calendars). It runs out of process and needs no permission.
/// - Auto-save writes straight into the chosen calendar, or the default one.
///
/// Choosing a calendar needs full access. Measured on the iOS 26.5 simulator with write-only
/// access: `calendars(for:)` returns one virtual calendar ("VIRTUAL_APP_CALENDAR_UUID"),
/// `calendar(withIdentifier:)` returns nil for real calendars, and EKCalendarChooser shows
/// the real list but hands back only the virtual calendar. So full access is asked for only
/// when someone taps "Calendar" to choose one. Hora reads calendar names, never events.
final class CalendarService {
    let store = EKEventStore()

    var status: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }

    var statusText: String {
        switch status {
        case .writeOnly: "Add events only"
        case .fullAccess: "Full access"
        case .denied: "Not allowed"
        case .restricted: "Restricted"
        case .notDetermined: "Not asked yet"
        @unknown default: "Unknown"
        }
    }

    var canWrite: Bool { status == .writeOnly || status == .fullAccess }
    var canListCalendars: Bool { status == .fullAccess }

    /// Asks to see the calendar list (an upgrade from write-only works the same way).
    func requestFullAccess() async -> Bool {
        if canListCalendars { return true }
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        store.refreshSourcesIfNecessary()
        return granted
    }

    struct Option: Identifiable, Hashable {
        var id: String { stored.identifier }
        var stored: StoredCalendar
        var source: String
    }

    /// Writable event calendars, grouped by account. Empty without full access.
    func writableCalendars() -> [Option] {
        guard canListCalendars else { return [] }
        return store.calendars(for: .event)
            .filter(\.allowsContentModifications)
            .map { Option(stored: Self.stored($0), source: $0.source?.sourceType == .local ? "On My \(DeviceNoun.name)" : ($0.source?.title ?? "")) }
            .sorted { ($0.source, $0.stored.title) < ($1.source, $1.stored.title) }
    }

    /// Whether a stored calendar still exists and accepts new events right now.
    func isUsable(_ identifier: String) -> Bool {
        guard canListCalendars, let c = store.calendar(withIdentifier: identifier) else { return false }
        return c.allowsContentModifications
    }

    static func stored(_ c: EKCalendar) -> StoredCalendar {
        let ui = UIColor(cgColor: c.cgColor ?? UIColor.systemBlue.cgColor)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        let hex = String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
        return StoredCalendar(identifier: c.calendarIdentifier, title: c.title, colorHex: hex)
    }

    func requestWriteAccess() async -> Bool {
        if canWrite { return true }
        guard status == .notDetermined else { return false }
        return (try? await store.requestWriteOnlyAccessToEvents()) ?? false
    }

    func makeEvent(for session: SessionState, category: String? = nil, calendar target: StoredCalendar? = nil) -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.title = SessionReport.title(for: session)
        event.startDate = session.startedAt
        event.endDate = session.finishedAt ?? session.lastEventDate
        event.notes = SessionReport.notes(for: session, category: category)
        event.availability = .busy
        if let target, isUsable(target.identifier), let c = store.calendar(withIdentifier: target.identifier) {
            event.calendar = c
        }
        return event
    }

    enum SaveError: LocalizedError {
        case notAllowed, noCalendar
        var errorDescription: String? {
            switch self {
            case .notAllowed: "Hora isn't allowed to add calendar events. You can change this in Settings."
            case .noCalendar: "There's no default calendar to save to."
            }
        }
    }

    /// Saves into `target` if it's usable, else the default calendar (never drops the log).
    /// Returns the event identifier and the title of the calendar it actually went to.
    func save(_ session: SessionState, category: String? = nil, into target: StoredCalendar?) async throws -> (identifier: String?, calendarTitle: String) {
        guard await requestWriteAccess() else { throw SaveError.notAllowed }
        let event = makeEvent(for: session, category: category, calendar: target)
        if event.calendar == nil {
            guard let calendar = store.defaultCalendarForNewEvents else { throw SaveError.noCalendar }
            event.calendar = calendar
        }
        try store.save(event, span: .thisEvent, commit: true)
        return (event.eventIdentifier, event.calendar?.title ?? "Calendar")
    }
}

/// Presents the system "New Event" editor, pre-filled, on top of whatever is showing.
/// Presented through UIKit rather than a SwiftUI sheet: the editor is a navigation
/// controller backed by a remote view, and it is most reliable when presented directly.
final class EventEditorPresenter: NSObject, EKEventEditViewDelegate {
    private var onFinish: ((Bool, String?, String?) -> Void)?

    func present(event: EKEvent, store: EKEventStore, onFinish: @escaping (_ saved: Bool, _ identifier: String?, _ calendarTitle: String?) -> Void) {
        guard let top = Self.topViewController() else { onFinish(false, nil, nil); return }
        self.onFinish = onFinish
        let vc = EKEventEditViewController()
        vc.eventStore = store
        vc.event = event
        vc.editViewDelegate = self
        top.present(vc, animated: true)
    }

    func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
        let identifier = controller.event?.eventIdentifier
        let calendarTitle = controller.event?.calendar?.title
        controller.dismiss(animated: true)
        onFinish?(action == .saved, identifier, calendarTitle)
        onFinish = nil
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
