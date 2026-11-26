import Foundation

/// One month of the log as a calendar grid. Pure: built from a few stored scalars of the
/// month's sessions (fetched by `startedAt` range, never the timelines).
nonisolated struct MonthLog: Sendable, Equatable {
    /// What the grid needs from one stored session.
    struct Entry: Sendable, Equatable {
        var start: Date
        var focusedSeconds: Double
        var isBreak: Bool
        /// Category colour if it has one, else the session's own colour.
        var hue: Int
    }

    struct Day: Sendable, Equatable, Identifiable {
        var date: Date
        var focusedMinutes: Double
        var sessions: Int
        /// Distinct colours by focus time, most first (at most `maxDots`).
        var hues: [Int]
        var id: Date { date }
    }

    static let maxDots = 3

    /// First day of the month.
    var month: Date
    /// Every day of the month, in order.
    var days: [Day]
    /// Empty cells before day 1, so day 1 sits under its weekday (calendar.firstWeekday first).
    var leadingBlanks: Int
    var totalMinutes: Double
    var activeDays: Int
    /// The busiest day's minutes (for intensity scaling); at least 1.
    var peakMinutes: Double

    /// Breaks are listed (sessions count) but don't add focus minutes or colours.
    static func build(month date: Date, entries: [Entry], calendar: Calendar = .current) -> MonthLog {
        let interval = calendar.dateInterval(of: .month, for: date)
        let start = interval?.start ?? calendar.startOfDay(for: date)
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        var minutes = [Double](repeating: 0, count: count)
        var sessions = [Int](repeating: 0, count: count)
        var hueMinutes = [[Int: Double]](repeating: [:], count: count)
        for e in entries {
            let i = (calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: e.start)).day ?? -1)
            guard i >= 0, i < count else { continue }
            sessions[i] += 1
            guard !e.isBreak else { continue }
            let m = e.focusedSeconds / 60
            minutes[i] += m
            hueMinutes[i][e.hue, default: 0] += max(m, 0.01)
        }
        let days = (0..<count).map { i in
            Day(date: calendar.date(byAdding: .day, value: i, to: start) ?? start,
                focusedMinutes: minutes[i], sessions: sessions[i],
                hues: hueMinutes[i].sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(maxDots).map(\.key))
        }
        let weekday = calendar.component(.weekday, from: start)
        let blanks = (weekday - calendar.firstWeekday + 7) % 7
        return MonthLog(month: start, days: days, leadingBlanks: blanks,
                        totalMinutes: minutes.reduce(0, +), activeDays: minutes.filter { $0 > 0 }.count,
                        peakMinutes: max(1, minutes.max() ?? 0))
    }

    /// 0...1 intensity for a day: square-root scaled so short days still show.
    func intensity(_ day: Day) -> Double {
        guard day.focusedMinutes > 0 else { return 0 }
        return min(1, max(0.12, (day.focusedMinutes / peakMinutes).squareRoot()))
    }
}
