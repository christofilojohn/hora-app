#if DEBUG
import EventKit
import EventKitUI
import Foundation
import UIKit

/// Debug-only: what EventKit actually exposes under the current calendar permission.
/// `-calendarProbe` logs it (prefix HORA-CAL); `-calendarProbeCreate <title>` adds a local
/// calendar (needs full access); `-calendarChooserProbe` presents EKCalendarChooser.
enum CalendarProbe {
    static func run(args: [String]) {
        let store = EKEventStore()
        if let i = args.firstIndex(of: "-calendarProbeCreate"), i + 1 < args.count {
            let cal = EKCalendar(for: .event, eventStore: store)
            cal.title = args[i + 1]
            cal.cgColor = UIColor.systemRed.cgColor
            cal.source = store.sources.first { $0.sourceType == .local } ?? store.defaultCalendarForNewEvents?.source
            do { try store.saveCalendar(cal, commit: true); NSLog("HORA-CAL created %@ %@", cal.title, cal.calendarIdentifier) }
            catch { NSLog("HORA-CAL create failed %@", error.localizedDescription) }
        }
        if let i = args.firstIndex(of: "-calendarProbeDelete"), i + 1 < args.count,
           let cal = store.calendars(for: .event).first(where: { $0.title == args[i + 1] }) {
            do { try store.removeCalendar(cal, commit: true); NSLog("HORA-CAL deleted %@", args[i + 1]) }
            catch { NSLog("HORA-CAL delete failed %@", error.localizedDescription) }
        }
        if args.contains("-calendarProbeAskWriteOnly") {
            Task { let ok = (try? await store.requestWriteOnlyAccessToEvents()) ?? false; NSLog("HORA-CAL writeOnly granted=%d", ok ? 1 : 0) }
        }
        if args.contains("-calendarProbe") {
            let status = EKEventStore.authorizationStatus(for: .event)
            NSLog("HORA-CAL status=%ld", status.rawValue)
            let cals = store.calendars(for: .event)
            NSLog("HORA-CAL calendars=%ld %@", cals.count, cals.map { "\($0.title)|\($0.calendarIdentifier)|w=\($0.allowsContentModifications)" }.joined(separator: ", "))
            if let d = store.defaultCalendarForNewEvents {
                NSLog("HORA-CAL default=%@|%@|w=%d", d.title, d.calendarIdentifier, d.allowsContentModifications ? 1 : 0)
                let again = store.calendar(withIdentifier: d.calendarIdentifier)
                NSLog("HORA-CAL lookupDefault=%@", again?.title ?? "nil")
            } else {
                NSLog("HORA-CAL default=nil")
            }
            if let i = args.firstIndex(of: "-calendarProbeID"), i + 1 < args.count {
                let c = store.calendar(withIdentifier: args[i + 1])
                NSLog("HORA-CAL lookupID=%@ w=%d", c?.title ?? "nil", (c?.allowsContentModifications ?? false) ? 1 : 0)
                if let c {
                    let e = EKEvent(eventStore: store)
                    e.title = "Probe event"
                    e.startDate = .now; e.endDate = .now.addingTimeInterval(600)
                    e.calendar = c
                    do { try store.save(e, span: .thisEvent, commit: true); NSLog("HORA-CAL savedInto=%@ eventCal=%@", c.title, e.calendar?.title ?? "nil") }
                    catch { NSLog("HORA-CAL save failed %@", error.localizedDescription) }
                }
            }
        }
        // Verification only (debug builds): which calendar today's Hora events landed in.
        if args.contains("-calendarProbeEvents") {
            let start = Calendar.current.startOfDay(for: .now)
            let events = store.events(matching: store.predicateForEvents(withStart: start, end: start.addingTimeInterval(86_400), calendars: nil))
            let byCal = Dictionary(grouping: events) { $0.calendar?.title ?? "?" }.mapValues(\.count)
            NSLog("HORA-CAL eventsToday=%@", byCal.map { "\($0.key):\($0.value)" }.sorted().joined(separator: ", "))
        }
        if args.contains("-calendarChooserProbe") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                let chooser = EKCalendarChooser(selectionStyle: .single, displayStyle: .writableCalendarsOnly, entityType: .event, eventStore: store)
                chooser.showsDoneButton = true
                chooser.showsCancelButton = true
                let delegate = ChooserLogger()
                objc_setAssociatedObject(chooser, "d", delegate, .OBJC_ASSOCIATION_RETAIN)
                chooser.delegate = delegate
                let nav = UINavigationController(rootViewController: chooser)
                let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
                while let p = top?.presentedViewController { top = p }
                top?.present(nav, animated: true)
            }
        }
    }

    final class ChooserLogger: NSObject, EKCalendarChooserDelegate {
        func calendarChooserSelectionDidChange(_ c: EKCalendarChooser) {
            NSLog("HORA-CAL chooser selected=%@", c.selectedCalendars.map { "\($0.title)|\($0.calendarIdentifier)" }.joined(separator: ","))
        }
        func calendarChooserDidFinish(_ c: EKCalendarChooser) { c.dismiss(animated: true) }
        func calendarChooserDidCancel(_ c: EKCalendarChooser) { c.dismiss(animated: true) }
    }
}
#endif
