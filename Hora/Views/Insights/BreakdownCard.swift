import Charts
import SwiftUI

/// One card, four cuts of the same history: by weekday, by time of day, by category, and
/// week by week. Everything comes from the cached `InsightsAggregate` (one pass over stored
/// scalars), so switching is instant.
struct BreakdownCard: View {
    enum Cut: String, CaseIterable, Identifiable {
        case weekday, time, category, trend
        var id: String { rawValue }
        var title: String {
            switch self {
            case .weekday: "Weekday"
            case .time: "Time"
            case .category: "Category"
            case .trend: "Weeks"
            }
        }
    }

    let aggregate: InsightsAggregate
    /// Unfiltered aggregate (the category cut always shows every category).
    let all: InsightsAggregate
    let categories: [Category]
    /// The category cut only makes sense without a category filter.
    let showsCategory: Bool
    @Binding var cut: Cut

    private var cuts: [Cut] { Cut.allCases.filter { $0 != .category || showsCategory } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Breakdown").font(.headline)
                Spacer()
            }
            Picker("Breakdown", selection: $cut) {
                ForEach(cuts) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("insights.breakdown")

            Group {
                switch cut {
                case .weekday: weekday
                case .time: timeOfDay
                case .category: category
                case .trend: trend
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 20))
        .animation(.snappy, value: cut)
        .onChange(of: showsCategory) { _, shows in
            if !shows && cut == .category { cut = .weekday }
        }
    }

    // MARK: Weekday

    private var weekday: some View {
        let cal = Calendar.current
        let symbols = cal.shortWeekdaySymbols
        let order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 }
        let data = order.map { i in (day: symbols[i], index: i, avg: aggregate.weekdayAverageMinutes[i], sessions: aggregate.sessionsByWeekday[i]) }
        let best = data.max { $0.avg < $1.avg }
        return VStack(alignment: .leading, spacing: 10) {
            if let best, best.avg > 0 {
                headline(Format.humanMinutes(best.avg.rounded()), "on an average \(cal.weekdaySymbols[best.index])")
            }
            Chart(data, id: \.day) { d in
                BarMark(x: .value("Day", d.day), y: .value("Average minutes", d.avg))
                    .foregroundStyle(d.day == best?.day ? Color.indigo.gradient : Color.indigo.opacity(0.45).gradient)
                    .cornerRadius(5)
            }
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let m = v.as(Double.self) { Text(axisMinutes(m)) } } } }
            .frame(height: 170)
            .accessibilityLabel("Average focus by weekday")
        }
    }

    // MARK: Time of day

    private var timeOfDay: some View {
        let parts = InsightsAggregate.DayPart.allCases.map { (part: $0, total: aggregate.dayParts[$0.rawValue]) }
        let best = parts.max { $0.total.minutes < $1.total.minutes }
        let hours = aggregate.minutesByHour.enumerated().map { (hour: $0.offset, minutes: $0.element) }
        return VStack(alignment: .leading, spacing: 12) {
            if let best, best.total.minutes > 0 {
                headline(best.part.title, "is when most of your focus happens")
            }
            Chart(hours, id: \.hour) { d in
                BarMark(x: .value("Hour", d.hour), y: .value("Minutes", d.minutes))
                    .foregroundStyle(InsightsAggregate.DayPart.of(hour: d.hour) == best?.part ? Color.orange.gradient : Color.orange.opacity(0.4).gradient)
                    .cornerRadius(3)
            }
            .chartXScale(domain: 0...23)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 23]) { v in
                    AxisGridLine()
                    AxisValueLabel { if let h = v.as(Int.self) { Text(Format.hour(h)) } }
                }
            }
            .chartYAxis(.hidden)
            .frame(height: 130)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(parts, id: \.part) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.part.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(Format.humanMinutes(p.total.minutes)).font(.subheadline.weight(.semibold).monospacedDigit())
                        Text(p.total.sessions == 0 ? "—" : "\(p.total.sessions) · avg \(Format.humanMinutes(p.total.averageMinutes.rounded()))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color(.secondarySystemGroupedBackground).opacity(0.6), in: .rect(cornerRadius: 12))
                }
            }
        }
    }

    // MARK: Category

    @ViewBuilder
    private var category: some View {
        let named = categories.compactMap { c -> (name: String, minutes: Double, color: Color)? in
            guard let m = all.minutesByCategory[c.id.uuidString], m > 0 else { return nil }
            return (c.name, m, Palette.color(c.hueIndex))
        }
        let known = Set(categories.map(\.id.uuidString))
        let other = all.minutesByCategory.filter { !known.contains($0.key) }.values.reduce(0, +)
        let data = (named + (other > 0 ? [("No category", other, Color.gray)] : [])).sorted { $0.minutes > $1.minutes }
        let total = max(1, data.reduce(0) { $0 + $1.minutes })
        HStack(spacing: 16) {
            Chart(data, id: \.name) { d in
                SectorMark(angle: .value("Minutes", d.minutes), innerRadius: .ratio(0.62), angularInset: 2)
                    .foregroundStyle(d.color.gradient)
                    .cornerRadius(4)
            }
            .frame(width: 130, height: 130)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(data, id: \.name) { d in
                    HStack(spacing: 8) {
                        Circle().fill(d.color).frame(width: 10, height: 10)
                        Text(d.name).font(.subheadline).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(Int((d.minutes / total * 100).rounded()))%")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize()
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Trend

    private var trend: some View {
        let weeks = aggregate.weeks
        let fmt = Date.FormatStyle().month(.abbreviated).day()
        return VStack(alignment: .leading, spacing: 10) {
            if let change = aggregate.weekOverWeekChange {
                let pct = Int((abs(change) * 100).rounded())
                headline(Format.humanMinutes(aggregate.thisWeekSoFarMinutes.rounded()),
                         pct < 5 ? "this week, about the same as last week by now"
                         : "this week, \(pct)% \(change > 0 ? "more" : "less") than last week by now")
            } else {
                headline(Format.humanMinutes(aggregate.thisWeekSoFarMinutes.rounded()), "this week so far")
            }
            Chart(Array(weeks.enumerated()), id: \.offset) { i, w in
                BarMark(x: .value("Week", w.start, unit: .weekOfYear), y: .value("Minutes", w.minutes))
                    .foregroundStyle(i == weeks.count - 1 ? Color.teal.gradient : Color.teal.opacity(0.45).gradient)
                    .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: weeks.enumerated().filter { $0.offset % 3 == 1 }.map(\.element.start)) { v in
                    AxisValueLabel { if let d = v.as(Date.self) { Text(d.formatted(fmt)) } }
                }
            }
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let m = v.as(Double.self) { Text(axisMinutes(m)) } } } }
            .frame(height: 170)
            .accessibilityLabel("Focus per week, last 12 weeks")
        }
    }

    // MARK: Pieces

    private func headline(_ value: String, _ rest: String) -> some View {
        Text("\(Text(value).font(.title3.weight(.semibold))) \(Text(rest).font(.subheadline).foregroundStyle(.secondary))")
            .fixedSize(horizontal: false, vertical: true)
    }

    private func axisMinutes(_ m: Double) -> String {
        m >= 120 ? "\(Int((m / 60).rounded())) h" : "\(Int(m)) m"
    }
}
