import AppIntents
import SwiftUI
import WidgetKit

struct TodayEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

/// Reads the app's tiny snapshot. The app reloads timelines only when the snapshot changes;
/// otherwise the next refresh is at midnight, when "today" starts over.
struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: .now, snapshot: WidgetSnapshot(day: .now, todayFocusSeconds: 45 * 60, streakDays: 3, dailyTargetMinutes: 60, active: nil))
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : TodayEntry(date: .now, snapshot: WidgetSnapshotStore.load() ?? .empty))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.load() ?? .empty
        let now = Date.now
        var entries = [TodayEntry(date: now, snapshot: snapshot)]
        // A running countdown changes look at zero; add an entry for that moment.
        if let active = snapshot.active, let zero = active.state.overtimeBeginsAt, zero > now {
            var over = snapshot
            over.active?.state.clock = .overtime
            entries.append(TodayEntry(date: zero, snapshot: over))
        }
        let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
        completion(Timeline(entries: entries, policy: .after(midnight)))
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "eu.aquark.hora.Today", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("Today's focus, your target if you set one, and a quick start.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct TodayWidgetView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family

    private var today: Double { entry.snapshot.focusSeconds(on: entry.date) }
    private var target: Int { entry.snapshot.dailyTargetMinutes }
    private var streak: Int { entry.snapshot.streak(on: entry.date) }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemMedium: medium
        default: small
        }
    }

    // MARK: Home Screen

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Spacer(minLength: 0)
            if let active = entry.snapshot.active {
                ActiveLine(active: active, entryDate: entry.date)
            } else {
                todayFigure
                Spacer(minLength: 0)
                quickStart
            }
        }
        .containerBackground(for: .widget) { background }
    }

    private var medium: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                header
                Spacer(minLength: 0)
                todayFigure
                if streak > 0 {
                    Label("\(streak)-day streak", systemImage: "flame")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                if let active = entry.snapshot.active {
                    ActiveLine(active: active, entryDate: entry.date)
                } else {
                    // The user's own Quick start row (first three), then "Just 5".
                    ForEach(entry.snapshot.quickStarts.prefix(2)) { q in
                        Button(intent: StartQuickStartIntent(entry: q)) {
                            Label(q.title, systemImage: q.symbol)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(Palette.color(q.hueIndex))
                    }
                    Spacer(minLength: 0)
                    quickStart
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .containerBackground(for: .widget) { background }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Today")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Spacer(minLength: 0)
            if family == .systemSmall, streak > 0 {
                Label("\(streak)", systemImage: "flame")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .accessibilityLabel("\(streak)-day streak")
            }
        }
    }

    @ViewBuilder
    private var todayFigure: some View {
        if target > 0 {
            HStack(spacing: 10) {
                TargetRing(fraction: today / Double(target * 60))
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 0) {
                    Text(Format.human(today)).font(.headline)
                    Text("of \(Format.humanMinutes(Double(target)))").font(.caption2).foregroundStyle(.secondary)
                }
            }
        } else {
            Text(Format.human(today))
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text("focused").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var quickStart: some View {
        Button(intent: JustFiveIntent()) {
            Label("Just 5 min", systemImage: "leaf.fill")
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(Palette.color(7))
    }

    private var background: some View {
        LinearGradient(colors: [Palette.color(3).opacity(0.18), Color(.systemBackground)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: Lock Screen

    @ViewBuilder
    private var circular: some View {
        if let active = entry.snapshot.active {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: active.state.phase == .paused ? "pause.fill" : active.symbol).font(.caption)
                    ClockText(state: active.state).font(.caption2.monospacedDigit()).minimumScaleFactor(0.6)
                }
                .padding(4)
            }
            .containerBackground(for: .widget) { Color.clear }
        } else if target > 0 {
            Gauge(value: min(1, today / Double(target * 60))) {
                Image(systemName: "sun.horizon")
            } currentValueLabel: {
                Text("\(Int(today / 60))")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .containerBackground(for: .widget) { Color.clear }
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "leaf.fill").font(.caption)
                    Text("\(Int(today / 60))m").font(.caption.weight(.semibold))
                }
            }
            .containerBackground(for: .widget) { Color.clear }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let active = entry.snapshot.active {
                Text(active.state.label).font(.headline).lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: active.state.phase == .paused ? "pause.fill" : "timer")
                    ClockText(state: active.state)
                }
                .font(.caption.monospacedDigit())
            } else {
                Text("Hora").font(.headline)
                Text(target > 0 ? "\(Format.human(today)) of \(Format.humanMinutes(Double(target)))" : "\(Format.human(today)) today")
                    .font(.caption)
                if streak > 0 { Text("\(streak)-day streak").font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }

    private var inline: some View {
        Group {
            if let active = entry.snapshot.active, active.state.phase == .running {
                Text(active.state.label)
            } else {
                Text("Hora · \(Format.human(today)) today")
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }
}

private struct ActiveLine: View {
    let active: WidgetSnapshot.Active
    let entryDate: Date

    var body: some View {
        let color = Palette.color(active.hueIndex)
        VStack(alignment: .leading, spacing: 4) {
            Label(active.state.phase == .paused ? "Paused" : (active.state.isBreak ? "On a break" : "In focus"),
                  systemImage: active.state.phase == .paused ? "pause.fill" : active.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(active.state.phase == .paused ? .secondary : color)
            Text(active.state.label).font(.subheadline.weight(.semibold)).lineLimit(1)
            ClockText(state: active.state)
                .font(.system(.title2, design: .rounded, weight: .semibold).monospacedDigit())
                .foregroundStyle(active.state.clock == .overtime ? Palette.overtime : .primary)
            Button(intent: TogglePauseIntent()) {
                Label(active.state.phase == .paused ? "Resume" : "Pause", systemImage: active.state.phase == .paused ? "play.fill" : "pause.fill")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(color)
        }
    }
}

private struct ClockText: View {
    let state: FocusActivityState
    var body: some View {
        if state.phase == .paused {
            Text((state.clock == .overtime ? "+" : "") + Format.clock(state.frozenSeconds))
        } else if state.clock == .countdown, state.anchor > .now {
            Text(timerInterval: Date.now...state.anchor, countsDown: true)
        } else {
            Text(timerInterval: state.anchor...state.anchor.addingTimeInterval(24 * 3600), countsDown: false)
        }
    }
}

private struct TargetRing: View {
    let fraction: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.teal.opacity(0.2), lineWidth: 5)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, fraction)))
                .stroke(Color.teal, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
