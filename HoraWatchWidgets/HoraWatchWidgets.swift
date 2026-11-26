import SwiftUI
import WidgetKit

@main
struct HoraWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        HoraComplication()
    }
}

/// Complications and the Smart Stack: the running timer with a date-based countdown (the
/// system advances it), or an idle "Hora" that opens the app. The watch app writes the
/// phone's latest snapshot to its App Group and reloads timelines when the session changes.
struct HoraComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HoraComplication", provider: ComplicationProvider()) { entry in
            ComplicationView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Hora")
        .description("The running timer.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct ComplicationEntry: TimelineEntry {
    let date: Date
    let session: WatchSession?

    var face: WatchFace? { session.map { WatchFace.make($0, now: date) } }
}

struct ComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> ComplicationEntry {
        ComplicationEntry(date: .now, session: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (ComplicationEntry) -> Void) {
        completion(ComplicationEntry(date: .now, session: WatchContextFile.load()?.session))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ComplicationEntry>) -> Void) {
        let now = Date.now
        let session = WatchContextFile.load()?.session
        var entries = [ComplicationEntry(date: now, session: session)]
        // A running countdown changes look once by itself: at zero it becomes overtime.
        if let session, let zero = WatchFace.make(session, now: now).reachesZeroAt {
            entries.append(ComplicationEntry(date: zero, session: session))
        }
        // Everything else changes only when the phone says so (the app reloads us).
        completion(Timeline(entries: entries, policy: .never))
    }
}

struct ComplicationView: View {
    let entry: ComplicationEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let face = entry.face {
            running(face)
        } else {
            idle
        }
    }

    // MARK: Running

    @ViewBuilder
    private func running(_ face: WatchFace) -> some View {
        let color = Palette.color(face.hueIndex)
        switch family {
        case .accessoryCircular:
            ring(face, color: color) {
                Image(systemName: face.isPaused ? "pause.fill" : (face.phase == .overtime ? "hourglass" : face.symbol))
                    .font(.system(size: 16, weight: .semibold))
            }
        case .accessoryCorner:
            Image(systemName: face.isPaused ? "pause.fill" : face.symbol)
                .font(.system(size: 20, weight: .semibold))
                .widgetLabel { clock(face) }
        case .accessoryInline:
            HStack(spacing: 4) {
                Image(systemName: face.isPaused ? "pause.fill" : face.symbol)
                clock(face)
            }
        default:
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: face.symbol).imageScale(.small)
                    Text(face.label).lineLimit(1)
                }
                .font(.headline)
                .foregroundStyle(color)
                .widgetAccentable()
                clock(face)
                    .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(face.phase == .overtime ? Palette.overtime : .primary)
                Text(face.stateTitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The ring of time left: system-advanced while a countdown runs.
    @ViewBuilder
    private func ring<Center: View>(_ face: WatchFace, color: Color, @ViewBuilder center: () -> Center) -> some View {
        switch face.clock {
        case .countdown(let starts, let ends):
            ProgressView(timerInterval: min(starts, ends)...ends, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                center()
            }
            .progressViewStyle(.circular)
            .tint(color)
        case .overtime, .frozen(_, true):
            Gauge(value: face.overtimeRing ?? 1) { EmptyView() } currentValueLabel: { center() }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(Palette.overtime)
        default:
            Gauge(value: face.wedge) { EmptyView() } currentValueLabel: { center() }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(color)
        }
    }

    @ViewBuilder
    private func clock(_ face: WatchFace) -> some View {
        switch face.clock {
        case .countdown(let starts, let ends):
            Text(timerInterval: min(starts, ends)...ends, countsDown: true)
        case .countUp(let from):
            Text(timerInterval: from...Date.distantFuture, countsDown: false)
        case .overtime(let since):
            Text("+\(since, style: .timer)")
        case .frozen:
            Text(face.clockText(at: entry.date))
        }
    }

    // MARK: Idle

    @ViewBuilder
    private var idle: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                HoraGlyph().padding(4)
            }
        case .accessoryCorner:
            HoraGlyph()
                .widgetLabel("Hora")
        case .accessoryInline:
            Text("Hora")
        default:
            HStack(spacing: 8) {
                HoraGlyph().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Hora").font(.headline)
                    Text("No timer running").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
