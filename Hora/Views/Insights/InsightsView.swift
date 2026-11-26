import Charts
import SwiftData
import SwiftUI

struct InsightsView: View {
    @Environment(AppModel.self) private var model
    @Environment(LearningService.self) private var learning
    @Query private var places: [Place]
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    /// nil = all sessions; otherwise a category id string ("" = uncategorised).
    @State private var filter: String? = InsightsView.initialFilter
    @State private var cut: BreakdownCard.Cut = InsightsView.initialCut
    @State private var showMonth = InsightsView.initialShowMonth

    var body: some View {
        NavigationStack {
            Group {
                if !learning.isLoaded {
                    ProgressView()
                } else if learning.sampleCount == 0 {
                    ContentUnavailableView {
                        Label("Insights grow here", systemImage: "chart.bar.xaxis")
                    } description: {
                        Text("Finish a few sessions to see your patterns.")
                    } actions: {
                        Button("Start 5 minutes") { model.startJustFive() }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    content
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Insights")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Month", systemImage: "calendar") { showMonth = true }
                        .accessibilityIdentifier("insights.month")
                }
            }
            .navigationDestination(isPresented: $showMonth) { MonthLogView() }
        }
    }

    private var content: some View {
        // One cached pass over the history; recomputed only when it changes (or the day does).
        let all = learning.aggregate()
        let aggregate = learning.aggregate(categoryKey: filter)
        let insights = aggregate.insights
        return ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                filterBar
                // One column on a phone; cards side by side when there's room.
                LazyVGrid(columns: AdaptiveGrid.columns(minimum: 360, spacing: 18), alignment: .leading, spacing: 18) {
                    overview(insights, aggregate: aggregate)
                    learned(insights)
                    BreakdownCard(aggregate: aggregate, all: all, categories: categories, showsCategory: filter == nil, cut: $cut)
                        .id("charts")
                    plannedVsActual(aggregate)
                    pauseReasons(aggregate)
                    if !Self.placeRows(places, aggregate: aggregate).isEmpty { perPlace(aggregate).id("bottom") }
                }
                VStack(spacing: 0) {
                    NavigationLink {
                        MonthLogView()
                    } label: {
                        HStack {
                            Label("Month view", systemImage: "calendar")
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding()
                        .contentShape(.rect)
                    }
                    Divider().padding(.leading, 52)
                    NavigationLink {
                        HistoryView()
                    } label: {
                        HStack {
                            Label("All sessions", systemImage: "list.bullet")
                            Spacer()
                            Text("\(insights.totalSessions)").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding()
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .background(.background, in: .rect(cornerRadius: 18))
            }
            .padding()
          }
          #if DEBUG
          .onAppear {
              // Screenshot helper: -insightsScroll jumps to the charts.
              if ProcessInfo.processInfo.arguments.contains("-insightsScroll") {
                  proxy.scrollTo(ProcessInfo.processInfo.arguments.contains("-insightsBottom") ? "bottom" : "charts", anchor: .top)
              }
          }
          #endif
        }
    }

    // MARK: Categories

    private static var initialCut: BreakdownCard.Cut {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-insightsBreakdown"), i + 1 < args.count, let c = BreakdownCard.Cut(rawValue: args[i + 1]) { return c }
        #endif
        return .weekday
    }

    private static var initialShowMonth: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-monthLog")
        #else
        return false
        #endif
    }

    private static var initialFilter: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-insightsCategory"), i + 1 < args.count {
            let name = args[i + 1]
            return Category.starters.first { $0.name == name }?.id.uuidString
        }
        #endif
        return nil
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip("All", color: .primary, key: nil)
                ForEach(categories) { c in
                    filterChip(c.name, color: Palette.color(c.hueIndex), key: c.id.uuidString)
                }
            }
        }
    }

    private func filterChip(_ title: String, color: Color, key: String?) -> some View {
        let selected = filter == key
        return Button {
            withAnimation(.snappy) { filter = key }
        } label: {
            HStack(spacing: 6) {
                if key != nil { Circle().fill(color).frame(width: 10, height: 10) }
                Text(title).font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(selected ? Color(.systemBackground) : .primary)
            .background(Capsule().fill(selected ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Color(.secondarySystemGroupedBackground))))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Overview

    private func overview(_ i: FocusInsights, aggregate: InsightsAggregate) -> some View {
        let week = aggregate.lastSevenDaysSeconds
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            StatTile(title: "Last 7 days", value: Format.human(week), symbol: "calendar", color: .indigo)
            StatTile(title: "All time", value: Format.humanMinutes(i.totalFocusedMinutes), symbol: "sum", color: .teal)
            StatTile(title: "Streak", value: i.currentStreakDays == 1 ? "1 day" : "\(i.currentStreakDays) days", symbol: "flame", color: .orange)
            StatTile(title: "Sessions", value: "\(i.totalSessions)", symbol: "checkmark.circle", color: .green)
        }
    }

    @ViewBuilder
    private func learned(_ i: FocusInsights) -> some View {
        let lines = learnedLines(i)
        if !lines.isEmpty {
            ChartCard(title: "What Hora has learned") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(lines, id: \.text) { line in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: line.symbol)
                                .foregroundStyle(line.color)
                                .frame(width: 24)
                            Text(line.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private struct Line { let symbol: String; let color: Color; let text: String }

    private func learnedLines(_ i: FocusInsights) -> [Line] {
        var out: [Line] = []
        if let w = i.bestWindows.first {
            var t = "You tend to focus best between \(Format.hour(w.startHour)) and \(Format.hour(w.endHour))"
            if let second = i.bestWindows.dropFirst().first {
                t += ", then \(Format.hour(second.startHour))–\(Format.hour(second.endHour))"
            }
            out.append(Line(symbol: "sun.max", color: .orange, text: t + "."))
        }
        if let typical = i.typicalCompletedMinutes {
            out.append(Line(symbol: "checkmark.seal", color: .green, text: "Sessions you see through usually last about \(Format.humanMinutes(typical.rounded()))."))
        }
        if let sweet = i.sweetSpotPlannedMinutes {
            out.append(Line(symbol: "target", color: .blue, text: "You reliably complete plans of up to \(Int(sweet)) minutes."))
        }
        if let r = i.plannedToActualRatio, abs(r - 1) >= 0.1 {
            let pct = Int((abs(r - 1) * 100).rounded())
            out.append(Line(symbol: "ruler", color: .purple, text: r > 1
                ? "Things take about \(pct)% longer than planned. Worth padding your estimates."
                : "You usually wrap up about \(pct)% before the plan."))
        }
        return out
    }

    // MARK: Charts

    @ViewBuilder
    private func plannedVsActual(_ a: InsightsAggregate) -> some View {
        let points = a.plannedVsActual
        if points.count >= 2 {
            let maxV = max(10, points.map { max($0.planned, $0.actual) }.max() ?? 10) * 1.05
            ChartCard(title: "Planned vs actual", subtitle: points.count >= InsightsAggregate.plannedPointLimit ? "Latest \(points.count)" : nil) {
                Chart {
                    LineMark(x: .value("Planned", 0), y: .value("Actual", 0))
                        .foregroundStyle(.secondary)
                    LineMark(x: .value("Planned", maxV), y: .value("Actual", maxV))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                        PointMark(x: .value("Planned", p.planned), y: .value("Actual", p.actual))
                            .foregroundStyle(p.actual > p.planned * 1.1 ? Color.orange : Color.teal)
                            .symbolSize(40)
                            .opacity(0.75)
                    }
                }
                .chartXScale(domain: 0...maxV)
                .chartYScale(domain: 0...maxV)
                .chartXAxisLabel("Planned (min)")
                .chartYAxisLabel("Focused (min)")
                .frame(height: 220)
            }
        }
    }

    @ViewBuilder
    private func pauseReasons(_ a: InsightsAggregate) -> some View {
        let counts: [(reason: String, count: Int)] = (PauseReason.allCases.map(Optional.some) + [nil]).map { r in
            (r?.title ?? "No reason", a.pauses.count(for: r))
        }.filter { $0.count > 0 }
        if !counts.isEmpty {
            ChartCard(title: "Why you paused") {
                Chart(counts, id: \.reason) { c in
                    SectorMark(angle: .value("Count", c.count), innerRadius: .ratio(0.6), angularInset: 2)
                        .foregroundStyle(by: .value("Reason", c.reason))
                        .cornerRadius(4)
                }
                .chartForegroundStyleScale(domain: ["Break", "Distracted", "Interrupted", "Other", "No reason"],
                                           range: [Color.teal, .orange, .pink, .purple, .gray])
                .frame(height: 200)
            }
        }
    }

    /// One bar per named place (under its name); unnamed places share one bar, so two of
    /// them never collide on the same label.
    static func placeRows(_ places: [Place], aggregate a: InsightsAggregate) -> [(name: String, minutes: Double, avg: Double)] {
        var named: [String: InsightsAggregate.PlaceTotal] = [:]
        var unnamed = InsightsAggregate.PlaceTotal(minutes: 0, sessions: 0)
        for p in places {
            guard let t = a.byPlace[p.id], t.sessions > 0 else { continue }
            let name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty {
                unnamed.minutes += t.minutes
                unnamed.sessions += t.sessions
            } else {
                named[name, default: InsightsAggregate.PlaceTotal(minutes: 0, sessions: 0)].minutes += t.minutes
                named[name]?.sessions += t.sessions
            }
        }
        var rows = named.map { (name: $0.key, minutes: $0.value.minutes, avg: $0.value.minutes / Double($0.value.sessions)) }
        if unnamed.sessions > 0 {
            rows.append((name: named.isEmpty ? "Unnamed place" : "Other places", minutes: unnamed.minutes, avg: unnamed.minutes / Double(unnamed.sessions)))
        }
        return rows.sorted { $0.minutes > $1.minutes }
    }

    private func perPlace(_ a: InsightsAggregate) -> some View {
        let data = Self.placeRows(places, aggregate: a)
        return ChartCard(title: "By place") {
            Chart(data, id: \.name) { d in
                BarMark(x: .value("Hours", d.minutes / 60), y: .value("Place", d.name))
                    .foregroundStyle(Color.mint.gradient)
                    .cornerRadius(4)
                    .annotation(position: .trailing) {
                        Text("(\(Int(d.avg.rounded())) min)").font(.caption2).foregroundStyle(.secondary)
                    }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let h = value.as(Double.self) { Text("\(h.formatted(.number.precision(.fractionLength(0...1)))) h") }
                    }
                }
            }
            .frame(height: CGFloat(max(1, data.count)) * 44 + 30)
        }
    }
}

struct ChartCard<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            content
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 20))
    }
}

/// All sessions, newest first, a page at a time (a fetch limit that grows on demand)
/// rather than loading years of history at once.
struct HistoryView: View {
    @State private var limit = 150

    var body: some View {
        HistoryList(limit: limit) { limit += 150 }
            .navigationTitle("Sessions")
    }
}

private struct HistoryList: View {
    @Environment(AppModel.self) private var model
    @Query private var records: [FocusSessionRecord]
    let limit: Int
    let loadMore: () -> Void

    init(limit: Int, loadMore: @escaping () -> Void) {
        var d = FetchDescriptor<FocusSessionRecord>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = limit
        _records = Query(d)
        self.limit = limit
        self.loadMore = loadMore
    }

    var body: some View {
        let days = Dictionary(grouping: records) { Calendar.current.startOfDay(for: $0.startedAt) }
            .sorted { $0.key > $1.key }
        List {
            ForEach(days, id: \.key) { day, items in
                Section(day.formatted(date: .complete, time: .omitted)) {
                    ForEach(items) { r in
                        Button {
                            model.summary = SummaryRoute(id: r.id, justFinished: false)
                        } label: {
                            HStack(spacing: 12) {
                                SymbolBadge(symbol: r.symbol, color: Palette.color(r.hueIndex), size: 32)
                                VStack(alignment: .leading) {
                                    HStack(spacing: 5) {
                                        Text(r.label).foregroundStyle(.primary)
                                        if r.isPrivate { PrivateGlyph() }
                                    }
                                    Text("\(Format.time(r.startedAt)) → \(Format.time(r.finishedAt))\(r.isBreak ? " · break" : "")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(Format.human(r.focusedSeconds)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                if r.savedToCalendar {
                                    Image(systemName: "calendar").foregroundStyle(.tertiary).accessibilityLabel("Saved to calendar")
                                }
                            }
                        }
                    }
                }
            }
            if records.count >= limit {
                Button("Show older sessions", action: loadMore)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}
