import SwiftData
import SwiftUI

/// The log as a calendar: one month at a time, focus per day as intensity, category colours
/// as dots. Tap a day for its sessions, tap a session for its summary. Only the visible
/// month is fetched (by the indexed `startedAt`).
struct MonthLogView: View {
    @State private var month: Date = MonthLogView.initialMonth
    @State private var selectedDay: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var forward = true

    var body: some View {
        MonthContent(month: month, selectedDay: $selectedDay) { step in
            forward = step > 0
            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy) {
                month = Calendar.current.date(byAdding: .month, value: step, to: month) ?? month
                selectedDay = nil
            }
        } today: {
            withAnimation(.snappy) {
                month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
                selectedDay = Calendar.current.startOfDay(for: .now)
            }
        }
        .id(month)
        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                                        removal: .opacity))
        .background(Color(.systemGroupedBackground))
        .navigationTitle(month.formatted(.dateTime.month(.wide).year()))
        .navigationBarTitleDisplayMode(.inline)
    }

    private static var initialMonth: Date {
        Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    }
}

private struct MonthContent: View {
    @Environment(AppModel.self) private var model
    @Query private var records: [FocusSessionRecord]
    let month: Date
    @Binding var selectedDay: Date?
    let page: (Int) -> Void
    let today: () -> Void
    @State private var width: CGFloat = 390

    init(month: Date, selectedDay: Binding<Date?>, page: @escaping (Int) -> Void, today: @escaping () -> Void) {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .month, for: month)?.start ?? month
        let end = cal.date(byAdding: .month, value: 1, to: start) ?? start
        _records = Query(FocusSessionRecord.started(from: start, to: end))
        self.month = start
        _selectedDay = selectedDay
        self.page = page
        self.today = today
    }

    private var log: MonthLog {
        MonthLog.build(month: month, entries: records.map {
            MonthLog.Entry(start: $0.startedAt, focusedSeconds: $0.focusedSeconds, isBreak: $0.isBreak, hue: $0.categoryHue ?? $0.hueIndex)
        })
    }

    var body: some View {
        let log = self.log
        let wide = width >= 820
        ScrollView {
            Group {
                if wide {
                    HStack(alignment: .top, spacing: 24) {
                        grid(log).frame(maxWidth: 560)
                        dayList.frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(spacing: 20) {
                        grid(log)
                        dayList
                    }
                }
            }
            .padding()
            .readableWidth(wide ? 1100 : 620)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear {
            #if DEBUG
            // Screenshot helper: -monthDay <n> selects that day of the visible month.
            let args = ProcessInfo.processInfo.arguments
            if selectedDay == nil, let i = args.firstIndex(of: "-monthDay"), i + 1 < args.count, let n = Int(args[i + 1]),
               let d = Calendar.current.date(byAdding: .day, value: n - 1, to: month) {
                selectedDay = d
            }
            #endif
        }
    }

    private func grid(_ log: MonthLog) -> some View {
        let cal = Calendar.current
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        let todayStart = cal.startOfDay(for: .now)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.humanMinutes(log.totalMinutes.rounded()))
                        .font(.title2.weight(.semibold))
                    Text(log.activeDays == 1 ? "1 day with focus" : "\(log.activeDays) days with focus")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                // Paging lives in the card, not the toolbar: a landscape toolbar on a narrow
                // side column stacks its buttons next to the back button.
                HStack(spacing: 6) {
                    Button("Previous month", systemImage: "chevron.left") { page(-1) }
                    Button("Today", action: today)
                    Button("Next month", systemImage: "chevron.right") { page(1) }
                        .disabled(month >= (Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now))
                }
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(order, id: \.self) { i in
                    Text(symbols[i]).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                ForEach(0..<log.leadingBlanks, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(log.days) { day in
                    DayCell(day: day, intensity: log.intensity(day), isToday: day.date == todayStart,
                            isSelected: day.date == selectedDay, isFuture: day.date > todayStart) {
                        withAnimation(.snappy) { selectedDay = day.date == selectedDay ? nil : day.date }
                    }
                }
            }
        }
        .padding()
        .background(.background, in: .rect(cornerRadius: 20))
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            if abs(v.translation.width) > abs(v.translation.height) * 1.5 {
                page(v.translation.width < 0 ? 1 : -1)
            }
        })
    }

    @ViewBuilder
    private var dayList: some View {
        if let day = selectedDay {
            let items = records.filter { Calendar.current.isDate($0.startedAt, inSameDayAs: day) }
            VStack(alignment: .leading, spacing: 10) {
                Text(day.formatted(date: .complete, time: .omitted)).font(.headline)
                if items.isEmpty {
                    Text("Nothing logged").font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(.background, in: .rect(cornerRadius: 18))
                } else {
                    VStack(spacing: 0) {
                        ForEach(items) { r in
                            Button {
                                model.summary = SummaryRoute(id: r.id, justFinished: false)
                            } label: {
                                SessionLine(record: r)
                            }
                            .buttonStyle(.plain)
                            if r.id != items.last?.id { Divider().padding(.leading, 58) }
                        }
                    }
                    .background(.background, in: .rect(cornerRadius: 18))
                }
            }
            .transition(.opacity)
        }
    }
}

private struct DayCell: View {
    let day: MonthLog.Day
    let intensity: Double
    let isToday: Bool
    let isSelected: Bool
    let isFuture: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(day.date.formatted(.dateTime.day()))
                    .font(.subheadline.weight(isToday ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(isFuture ? AnyShapeStyle(.tertiary) : (intensity > 0.6 ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)))
                HStack(spacing: 3) {
                    ForEach(day.hues, id: \.self) { h in
                        Circle().fill(Palette.color(h)).frame(width: 5, height: 5)
                            .overlay(Circle().strokeBorder(.white.opacity(intensity > 0.6 ? 0.8 : 0), lineWidth: 0.5))
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.indigo.opacity(intensity * 0.85))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? Color.primary : (isToday ? Color.indigo : .clear), lineWidth: isSelected ? 2 : 1.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .accessibilityLabel("\(day.date.formatted(date: .long, time: .omitted)), \(day.focusedMinutes > 0 ? Format.humanMinutes(day.focusedMinutes.rounded()) : "no focus")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One session in a list: symbol, name (with a lock if private), times, focus.
struct SessionLine: View {
    let record: FocusSessionRecord

    var body: some View {
        HStack(spacing: 12) {
            SymbolBadge(symbol: record.symbol, color: Palette.color(record.hueIndex), size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(record.label).foregroundStyle(.primary).lineLimit(1)
                    if record.isPrivate { PrivateGlyph() }
                }
                Text("\(Format.time(record.startedAt)) → \(Format.time(record.finishedAt))\(record.isBreak ? " · break" : "")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Format.human(record.focusedSeconds)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}
