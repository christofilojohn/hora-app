import SwiftUI

/// A wedge from 12 o'clock, clockwise, covering `fraction` of the circle.
nonisolated struct PieWedge: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let f = min(1, max(0, fraction))
        var p = Path()
        guard f > 0 else { return p }
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        if f >= 0.9999 {
            p.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            return p
        }
        p.move(to: c)
        p.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * f), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// The time-blindness aid: a coloured disc that visibly shrinks as time runs out
/// (like a kitchen "time timer"), turning into a growing overtime ring past zero.
/// Count-up sessions fill the disc once per hour.
struct FocusDial: View {
    let state: SessionState

    private var color: Color { Palette.color(state.hueIndex) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            dial(now: context.date)
        }
    }

    private func dial(now: Date) -> some View {
        let overtime = state.isOvertime(at: now)
        let focused = state.focused(at: now)
        return ZStack {
            Circle()
                .fill(color.opacity(0.12))

            ticks

            if state.isCountdown {
                PieWedge(fraction: state.remainingFraction(at: now))
                    .fill(color.gradient)
                    .padding(14)
            } else {
                let hourFraction = focused.truncatingRemainder(dividingBy: 3600) / 3600
                PieWedge(fraction: hourFraction)
                    .fill(color.opacity(0.85).gradient)
                    .padding(14)
            }

            if overtime, let planned = state.plannedDuration {
                let over = state.overtime(at: now)
                // One full lap of the ring = one more planned length of overtime.
                Circle()
                    .trim(from: 0, to: max(0.004, (over / planned).truncatingRemainder(dividingBy: 1)))
                    .stroke(Palette.overtime.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(5)
                Image(systemName: "hourglass.bottomhalf.filled")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(Palette.overtime)
                    .symbolEffect(.pulse, options: .repeating, isActive: state.isRunning)
            }

            Circle()
                .fill(.background)
                .frame(width: 18, height: 18)
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                .opacity(overtime ? 0 : 1)
        }
        .saturation(state.isRunning ? 1 : 0.35)
        .animation(.linear(duration: 0.5), value: now)
        .animation(.easeInOut(duration: 0.4), value: state.isRunning)
        .accessibilityElement()
        .accessibilityLabel(accessibilityText(now))
    }

    private var ticks: some View {
        ZStack {
            ForEach(0..<60, id: \.self) { i in
                Capsule()
                    .fill(Color.primary.opacity(i % 5 == 0 ? 0.35 : 0.12))
                    .frame(width: i % 5 == 0 ? 3 : 1.5, height: i % 5 == 0 ? 10 : 5)
                    .offset(y: -1)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .rotationEffect(.degrees(Double(i) * 6))
            }
        }
        .padding(2)
    }

    private func accessibilityText(_ now: Date) -> String {
        if let r = state.remaining(at: now) {
            return r > 0 ? "\(Format.spoken(r)) remaining" : "\(Format.spoken(-r)) overtime"
        }
        return "\(Format.spoken(state.focused(at: now))) focused"
    }
}
