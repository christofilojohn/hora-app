import SwiftUI

/// The iPhone's shrinking disc, for the watch: the wedge of time left in the session's
/// colour, and the orange overtime ring once past zero. Drawn from a `WatchFace` (one
/// instant), so a `TimelineView` decides how often it changes.
struct WatchDial: View {
    let face: WatchFace
    var dimmed = false

    private var color: Color { Palette.color(face.hueIndex) }

    var body: some View {
        ZStack {
            Circle().fill(color.opacity(dimmed ? 0.08 : 0.16))
            ticks
            PieWedge(fraction: face.wedge)
                .fill(face.isCountdown ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.85).gradient))
                .padding(8)
            if let ring = face.overtimeRing {
                Circle()
                    .trim(from: 0, to: ring)
                    .stroke(Palette.overtime.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
                Image(systemName: "hourglass.bottomhalf.filled")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Palette.overtime)
            } else {
                Circle().fill(.black).frame(width: 9, height: 9)
            }
        }
        .saturation(face.isPaused ? 0.35 : 1)
        .opacity(dimmed ? 0.6 : 1)
        .accessibilityHidden(true)
    }

    private var ticks: some View {
        ZStack {
            ForEach(0..<12, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(i % 3 == 0 ? 0.45 : 0.2))
                    .frame(width: 2, height: i % 3 == 0 ? 5 : 3)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .rotationEffect(.degrees(Double(i) * 30))
            }
        }
        .padding(1)
    }
}

/// The app's mark (icon A, "Past the mark"): a cream dial with the last sliver of its
/// wedge and the overtime arc running on from 12 o'clock.
struct HoraGlyph: View {
    static let coral = Color(red: 1.0, green: 0.514, blue: 0.376)
    static let amber = Color(red: 1.0, green: 0.722, blue: 0.302)
    static let cream = Color(red: 0.969, green: 0.957, blue: 0.973)

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let u = side / 0.76
            ZStack {
                Circle().fill(Self.cream).frame(width: 0.54 * u, height: 0.54 * u)
                PieWedge(fraction: 1.0 / 6.0)
                    .fill(Self.coral)
                    .rotationEffect(.degrees(-60))
                    .frame(width: 0.432 * u, height: 0.432 * u)
                Circle().fill(Self.coral).frame(width: 0.06 * u, height: 0.06 * u)
                Circle()
                    .trim(from: 0, to: 150.0 / 360)
                    .stroke(LinearGradient(colors: [Self.amber, Self.coral], startPoint: .topTrailing, endPoint: .bottomLeading),
                            style: StrokeStyle(lineWidth: 0.062 * u, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 0.67 * u, height: 0.67 * u)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// How often a session face needs redrawing: every second normally, every minute in Always
/// On (`.lowFrequency`), once when paused, plus the instant the countdown reaches zero.
nonisolated struct WatchFaceSchedule: TimelineSchedule {
    var running: Bool
    var reachesZeroAt: Date?

    func entries(from start: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(upcoming: start, step: running ? (mode == .lowFrequency ? 60 : 1) : nil, zero: reachesZeroAt)
    }

    struct Entries: Sequence, IteratorProtocol {
        var upcoming: Date?
        let step: TimeInterval?
        var zero: Date?

        mutating func next() -> Date? {
            guard let current = upcoming else { return nil }
            if let step {
                var following = current.addingTimeInterval(step)
                if let z = zero, z > current, z < following {
                    following = z
                    zero = nil
                }
                upcoming = following
            } else if let z = zero, z > current {
                upcoming = z
                zero = nil
            } else {
                upcoming = nil
            }
            return current
        }
    }
}
