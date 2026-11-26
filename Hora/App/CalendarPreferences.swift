import Foundation

/// A calendar the user picked, remembered by identifier plus its last-known title and
/// colour (so the row can still say what it was if the calendar disappears).
nonisolated struct StoredCalendar: Codable, Equatable, Hashable, Sendable {
    var identifier: String
    var title: String
    /// sRGB hex, e.g. "#FF3B30".
    var colorHex: String
}

/// Which calendar sessions go to. Device-local (calendar identifiers differ per device), so
/// it lives in UserDefaults as one JSON value, never in the synced store. Per-category
/// choices are a side table keyed by category id.
nonisolated struct CalendarPreferences: Codable, Equatable, Sendable {
    var defaultCalendar: StoredCalendar?
    var perCategory: [UUID: StoredCalendar] = [:]

    /// Where an event should go, and why.
    struct Resolution: Equatable, Sendable {
        enum Source: Equatable, Sendable { case category, setting, systemDefault }
        /// The calendar to use; nil = the system default calendar.
        var calendar: StoredCalendar?
        var source: Source
        /// A chosen calendar that couldn't be used (deleted, read-only, no permission).
        var unavailable: StoredCalendar?
    }

    /// Category override → the default setting → the system default. A stored calendar is
    /// used only if `isUsable` says it still exists and is writable right now; otherwise
    /// the next level is tried and the miss is reported.
    func resolve(categoryID: UUID?, isUsable: (String) -> Bool) -> Resolution {
        var missing: StoredCalendar?
        if let id = categoryID, let c = perCategory[id] {
            if isUsable(c.identifier) { return Resolution(calendar: c, source: .category, unavailable: nil) }
            missing = c
        }
        if let c = defaultCalendar {
            if isUsable(c.identifier) { return Resolution(calendar: c, source: .setting, unavailable: missing) }
            missing = missing ?? c
        }
        return Resolution(calendar: nil, source: .systemDefault, unavailable: missing)
    }

    mutating func removeCategory(_ id: UUID) { perCategory[id] = nil }
}

/// Which calendar each saved session went to, for the summary ("Saved to Work"). Device-local
/// and bounded; kept out of the synced store (no schema change).
nonisolated struct CalendarSaveLog: Codable, Equatable, Sendable {
    static let limit = 500
    private(set) var titles: [UUID: String] = [:]
    private(set) var order: [UUID] = []

    mutating func record(_ title: String, for session: UUID) {
        if titles[session] == nil { order.append(session) }
        titles[session] = title
        while order.count > Self.limit {
            titles[order.removeFirst()] = nil
        }
    }

    func title(for session: UUID) -> String? { titles[session] }
}
