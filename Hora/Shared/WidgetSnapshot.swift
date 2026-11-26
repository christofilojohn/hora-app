import Foundation

/// The few numbers widgets show, written by the app into the App Group. Deliberately tiny:
/// widgets never open the session store.
nonisolated struct WidgetSnapshot: Codable, Equatable, Sendable {
    struct Active: Codable, Equatable, Sendable {
        var hueIndex: Int
        var symbol: String
        var state: FocusActivityState
    }

    /// Start of the day `todayFocusSeconds` belongs to. A widget rendering on a later day
    /// shows zero instead.
    var day: Date
    var todayFocusSeconds: Double
    var streakDays: Int
    /// 0 = no daily target.
    var dailyTargetMinutes: Int
    var active: Active?
    /// The user's Quick start row, for widget buttons and the configurable control.
    var quickStarts: [QuickStartEntry] = []

    static let empty = WidgetSnapshot(day: .distantPast, todayFocusSeconds: 0, streakDays: 0, dailyTargetMinutes: 0, active: nil)

    func focusSeconds(on date: Date, calendar: Calendar = .current) -> Double {
        calendar.isDate(day, inSameDayAs: date) ? todayFocusSeconds : 0
    }

    /// The streak as of `date`: still alive if the last session day was today or yesterday.
    func streak(on date: Date, calendar: Calendar = .current) -> Int {
        guard streakDays > 0 else { return 0 }
        let today = calendar.startOfDay(for: date)
        let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: today).day ?? 0
        if gap <= 0 { return streakDays }
        // The snapshot's streak counted up to its own day; a later day keeps it only if
        // that day had focus (todayFocusSeconds) and we're at most one day past it.
        return gap == 1 && todayFocusSeconds > 0 ? streakDays : 0
    }
}

nonisolated enum WidgetSnapshotStore {
    static let fileName = "widget-snapshot.json"

    static var url: URL? { SharedContainer.directory()?.appendingPathComponent(fileName) }

    static func load(from url: URL? = url) -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.hora.decode(WidgetSnapshot.self, from: data)
    }

    /// Writes only if different from what's on disk. Returns whether it changed.
    @discardableResult
    static func save(_ snapshot: WidgetSnapshot, to url: URL? = url) -> Bool {
        guard let url else { return false }
        if load(from: url) == snapshot { return false }
        guard let data = try? JSONEncoder.hora.encode(snapshot) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}
