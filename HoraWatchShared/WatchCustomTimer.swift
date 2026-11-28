import Foundation

/// The lengths the watch's Custom timer offers: every minute up to an hour, then every
/// five minutes up to three hours.
nonisolated enum WatchCustomTimer {
    static let defaultsKey = "customTimerMinutes"
    static let defaultMinutes = 20
    static let choices: [Int] = Array(1...60) + Array(stride(from: 65, through: 180, by: 5))

    /// "20 min", "1 h", "1 h 30 min".
    static func label(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// The nearest offered length (for a stored or spoken value).
    static func nearest(_ minutes: Int) -> Int {
        choices.min { abs($0 - minutes) < abs($1 - minutes) } ?? defaultMinutes
    }
}
