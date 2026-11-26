import Foundation

/// Everything the Insights screen and the widgets show, computed in one pass over the
/// session samples (a projection of stored scalars, never the timelines). Pure.
nonisolated struct InsightsAggregate: Sendable, Equatable {
    struct PlaceTotal: Sendable, Equatable {
        var minutes: Double
        var sessions: Int
    }

    struct PlannedPoint: Sendable, Equatable {
        var planned: Double
        var actual: Double
    }

    /// A broad part of the day, for the "time of day" breakdown.
    enum DayPart: Int, CaseIterable, Sendable {
        case morning, afternoon, evening, night

        var title: String {
            switch self {
            case .morning: "Morning"
            case .afternoon: "Afternoon"
            case .evening: "Evening"
            case .night: "Night"
            }
        }

        /// Morning 5–12, afternoon 12–17, evening 17–22, night 22–5.
        static func of(hour: Int) -> DayPart {
            switch hour {
            case 5..<12: .morning
            case 12..<17: .afternoon
            case 17..<22: .evening
            default: .night
            }
        }
    }

    struct PartTotal: Sendable, Equatable {
        var minutes: Double = 0
        var sessions = 0
        var reached = 0
        var completionRate: Double? { sessions == 0 ? nil : Double(reached) / Double(sessions) }
        var averageMinutes: Double { sessions == 0 ? 0 : minutes / Double(sessions) }
    }

    struct WeekTotal: Sendable, Equatable {
        /// Start of the week (the calendar's first weekday).
        var start: Date
        var minutes: Double
    }

    var insights: FocusInsights
    /// Focused minutes by local starting hour, 0...23.
    var minutesByHour: [Double]
    /// Focused minutes by weekday, index 0 = Sunday (Calendar weekday 1).
    var minutesByWeekday: [Double]
    var pauses: PauseTally
    var byPlace: [UUID: PlaceTotal]
    /// Focused minutes per category key; sessions without a category under "".
    var minutesByCategory: [String: Double]
    var lastSevenDaysSeconds: Double
    var todaySeconds: Double
    /// Planned-vs-actual points for the most recent sessions with a plan (capped so the
    /// chart stays fast with years of history).
    var plannedVsActual: [PlannedPoint]
    /// Average focused minutes on each weekday (index 0 = Sunday), over every such weekday
    /// since the first session, days without focus included.
    var weekdayAverageMinutes: [Double] = Array(repeating: 0, count: 7)
    var sessionsByWeekday: [Int] = Array(repeating: 0, count: 7)
    /// Indexed by `DayPart.rawValue`.
    var dayParts: [PartTotal] = Array(repeating: PartTotal(), count: 4)
    /// The last `weekCount` weeks, oldest first, this week last.
    var weeks: [WeekTotal] = []
    /// This week so far vs. last week up to the same point in the week.
    var thisWeekSoFarMinutes = 0.0
    var lastWeekToDateMinutes = 0.0
    /// The calendar day this was computed for; anything "today"-relative is stale after it.
    var day: Date

    static let plannedPointLimit = 400
    static let weekCount = 12

    /// How many times each weekday (index 0 = Sunday) occurs from `first` to `last`, both
    /// start-of-day dates, inclusive.
    static func weekdayOccurrences(from first: Date, to last: Date, calendar: Calendar) -> [Int] {
        let span = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        guard span > 0 else { return Array(repeating: 0, count: 7) }
        var counts = Array(repeating: span / 7, count: 7)
        let firstWeekday = calendar.component(.weekday, from: first) - 1
        for i in 0..<(span % 7) { counts[(firstWeekday + i) % 7] += 1 }
        return counts
    }

    /// Week-over-week change of this week so far, as a fraction (0.25 = +25%); nil without
    /// anything to compare with.
    var weekOverWeekChange: Double? {
        guard lastWeekToDateMinutes >= 1 else { return nil }
        return thisWeekSoFarMinutes / lastWeekToDateMinutes - 1
    }

    static func compute(from history: [SessionSample], now: Date, calendar: Calendar = .current) -> InsightsAggregate {
        var totalFocused = 0.0, totalPaused = 0.0
        var windowCount = [Int](repeating: 0, count: 12)
        var windowFocused = [Double](repeating: 0, count: 12)
        var windowReached = [Int](repeating: 0, count: 12)
        var completed: [Double] = []
        var bucketCount: [Double: Int] = [:], bucketReached: [Double: Int] = [:]
        var planFocused = 0.0, planPlanned = 0.0, planCount = 0
        var byHour = [Double](repeating: 0, count: 24)
        var byWeekday = [Double](repeating: 0, count: 7)
        var pauses = PauseTally()
        var byPlace: [UUID: PlaceTotal] = [:]
        var byCategory: [String: Double] = [:]
        var points: [PlannedPoint] = []
        var days = Set<Date>()

        let today = calendar.startOfDay(for: now)
        let weekAgo = now.addingTimeInterval(-7 * 86_400)
        var week = 0.0, todayTotal = 0.0
        var sessionsByWeekday = [Int](repeating: 0, count: 7)
        var parts = [PartTotal](repeating: PartTotal(), count: 4)
        let thisWeekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        var weekMinutes = [Double](repeating: 0, count: weekCount)
        var thisWeek = 0.0, lastWeekToDate = 0.0
        var weeksAgo = 0
        var firstDay: Date?

        // Samples are usually sorted by start, so consecutive ones share a day; only call
        // into Calendar when a sample falls outside the current day.
        var dayStart = Date.distantFuture, dayEnd = Date.distantPast

        for s in history {
            totalFocused += s.focusedMinutes
            totalPaused += s.wallMinutes - s.focusedMinutes
            let reached = s.reachedPlan

            let w = min(11, max(0, s.hour / 2))
            windowCount[w] += 1
            windowFocused[w] += s.focusedMinutes
            if reached { windowReached[w] += 1; completed.append(s.focusedMinutes) }

            if let p = s.plannedMinutes {
                let b = FocusInsights.bucket(p)
                bucketCount[b, default: 0] += 1
                if reached { bucketReached[b, default: 0] += 1 }
                if p > 0 { planFocused += s.focusedMinutes; planPlanned += p; planCount += 1 }
                points.append(PlannedPoint(planned: p, actual: s.focusedMinutes))
            }

            byHour[min(23, max(0, s.hour))] += s.focusedMinutes
            byWeekday[min(6, max(0, s.weekday - 1))] += s.focusedMinutes
            sessionsByWeekday[min(6, max(0, s.weekday - 1))] += 1
            let part = DayPart.of(hour: s.hour).rawValue
            parts[part].minutes += s.focusedMinutes
            parts[part].sessions += 1
            if reached { parts[part].reached += 1 }
            pauses.add(s.pauses)
            byCategory[s.categoryKey ?? "", default: 0] += s.focusedMinutes
            if let place = s.placeID {
                byPlace[place, default: PlaceTotal(minutes: 0, sessions: 0)].minutes += s.focusedMinutes
                byPlace[place]?.sessions += 1
            }

            if !(s.start >= dayStart && s.start < dayEnd) {
                dayStart = calendar.startOfDay(for: s.start)
                dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
                days.insert(dayStart)
                if firstDay.map({ dayStart < $0 }) ?? true { firstDay = dayStart }
                let back = calendar.dateComponents([.day], from: dayStart, to: thisWeekStart).day ?? 0
                weeksAgo = back <= 0 ? 0 : (back + 6) / 7
            }
            if weeksAgo < weekCount { weekMinutes[weekCount - 1 - weeksAgo] += s.focusedMinutes }
            if weeksAgo == 0 && s.start <= now { thisWeek += s.focusedMinutes }
            if weeksAgo == 1 && s.start.addingTimeInterval(7 * 86_400) <= now { lastWeekToDate += s.focusedMinutes }
            if s.start >= weekAgo { week += s.focusedMinutes * 60 }
            if s.start >= today && s.start <= now.addingTimeInterval(86_400) { todayTotal += s.focusedMinutes * 60 }
        }

        var windows: [FocusWindow] = []
        for i in 0..<12 where windowCount[i] >= 3 {
            let n = Double(windowCount[i])
            windows.append(FocusWindow(startHour: i * 2, endHour: i * 2 + 2, averageFocusedMinutes: windowFocused[i] / n,
                                       completionRate: Double(windowReached[i]) / n, sessions: windowCount[i]))
        }
        windows.sort { ($0.averageFocusedMinutes * (0.5 + $0.completionRate)) > ($1.averageFocusedMinutes * (0.5 + $1.completionRate)) }

        var sweet: Double?
        for len in bucketCount.keys.sorted() {
            let n = bucketCount[len] ?? 0
            guard n >= 3 else { continue }
            if Double(bucketReached[len] ?? 0) / Double(n) >= 0.7 { sweet = len }
        }

        var weekdayAverage = [Double](repeating: 0, count: 7)
        if let firstDay {
            let occurrences = weekdayOccurrences(from: firstDay, to: max(firstDay, today), calendar: calendar)
            for i in 0..<7 where occurrences[i] > 0 { weekdayAverage[i] = byWeekday[i] / Double(occurrences[i]) }
        }
        let weeks = (0..<weekCount).map { i in
            WeekTotal(start: calendar.date(byAdding: .weekOfYear, value: i - (weekCount - 1), to: thisWeekStart) ?? thisWeekStart,
                      minutes: weekMinutes[i])
        }

        let (current, longest) = FocusInsights.streaks(days: days, now: now, calendar: calendar)
        let insights = FocusInsights(
            totalSessions: history.count,
            totalFocusedMinutes: totalFocused,
            totalPausedMinutes: max(0, totalPaused),
            bestWindows: Array(windows.prefix(2)),
            typicalCompletedMinutes: Stats.median(completed),
            sweetSpotPlannedMinutes: sweet,
            plannedToActualRatio: planCount == 0 ? nil : planFocused / planPlanned,
            currentStreakDays: current,
            longestStreakDays: longest
        )
        return InsightsAggregate(
            insights: insights,
            minutesByHour: byHour,
            minutesByWeekday: byWeekday,
            pauses: pauses,
            byPlace: byPlace,
            minutesByCategory: byCategory,
            lastSevenDaysSeconds: week,
            todaySeconds: todayTotal,
            plannedVsActual: Array(points.suffix(plannedPointLimit)),
            weekdayAverageMinutes: weekdayAverage,
            sessionsByWeekday: sessionsByWeekday,
            dayParts: parts,
            weeks: weeks,
            thisWeekSoFarMinutes: thisWeek,
            lastWeekToDateMinutes: lastWeekToDate,
            day: today
        )
    }
}
