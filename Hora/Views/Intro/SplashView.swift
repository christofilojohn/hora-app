import SwiftUI

/// Picks up exactly where the static launch screen leaves off (same colour, same mark,
/// same size and position) and lets the disc shrink away, then hands over to the app.
struct SplashView: View {
    let finished: () -> Void

    @State private var fraction = BrandMark.launchFraction
    @State private var scale: CGFloat = 1
    @State private var opacity: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color("LaunchBackground")
            BrandMark(fraction: fraction, badge: false)
                .frame(width: BrandMark.launchSize, height: BrandMark.launchSize)
                .scaleEffect(scale)
                .opacity(opacity)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            if reduceMotion {
                try? await Task.sleep(for: .milliseconds(250))
                finished()
                return
            }
            withAnimation(.easeInOut(duration: 0.75)) { fraction = 0.0 }
            try? await Task.sleep(for: .milliseconds(620))
            withAnimation(.easeIn(duration: 0.25)) {
                scale = 0.82
                opacity = 0
            }
            try? await Task.sleep(for: .milliseconds(200))
            finished()
        }
    }
}

/// The app icon's mark, "Past the mark": a dial whose shrinking wedge is nearly used up, and
/// the overtime arc that keeps going around it from 12 o'clock. The wedge shrinks as
/// `fraction` falls and the arc runs on. Geometry matches `tools/make_icon.py` (and so the
/// LaunchMark image) exactly.
struct BrandMark: View {
    /// Planned time left, 0...1. At `launchFraction` it looks exactly like the icon.
    var fraction: Double
    /// On the app's own (light or dark) backgrounds the mark sits on the icon's indigo disc;
    /// the splash draws it bare on the launch colour, like the launch image.
    var badge = true

    static let indigoTop = Color(red: 0.204, green: 0.173, blue: 0.549)
    static let indigoBottom = Color(red: 0.424, green: 0.400, blue: 0.851)

    /// Must match the launch image (LaunchMark in the asset catalog).
    static let launchSize: CGFloat = 160
    /// The icon's wedge spans 60° of the dial.
    static let launchFraction = 1.0 / 6.0
    static let coral = Color(red: 1.0, green: 0.514, blue: 0.376)
    static let amber = Color(red: 1.0, green: 0.722, blue: 0.302)
    static let dial = Color(red: 0.969, green: 0.957, blue: 0.973)

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            // The icon's 1.0 unit in points (the 160-pt box spans 2 × 0.38 units).
            let u = side / 0.76
            let discR = 0.27 * u, ringR = 0.335 * u, ringW = 0.062 * u
            let f = min(1, max(0, fraction))
            // Icon: 150° of overtime arc. As the wedge runs out the arc runs on to 240°.
            let used = max(0, BrandMark.launchFraction - f) / BrandMark.launchFraction
            let arcSweep = 150 + 90 * used
            let warm = LinearGradient(colors: [BrandMark.amber, BrandMark.coral], startPoint: .topTrailing, endPoint: .bottomLeading)
            ZStack {
                if badge {
                    Circle().fill(LinearGradient(colors: [BrandMark.indigoTop, BrandMark.indigoBottom], startPoint: .top, endPoint: .bottom))
                }
                Circle().fill(BrandMark.dial).frame(width: discR * 2, height: discR * 2)
                DialWedge(sweep: 360 * f, radius: discR * 0.80)
                    .fill(BrandMark.coral)
                    .stroke(BrandMark.coral, style: StrokeStyle(lineWidth: 0.012 * u * (f > 0.01 ? 1 : 0), lineJoin: .round))
                Circle().fill(BrandMark.coral).frame(width: 0.06 * u, height: 0.06 * u)
                Circle()
                    .trim(from: 0, to: arcSweep / 360)
                    .stroke(warm, style: StrokeStyle(lineWidth: ringW, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: ringR * 2, height: ringR * 2)
            }
            .frame(width: side, height: side)
        }
    }
}

/// A pie wedge of `sweep` degrees that ends at 12 o'clock (what's left of the plan).
nonisolated struct DialWedge: Shape {
    var sweep: Double
    var radius: CGFloat

    var animatableData: Double {
        get { sweep }
        set { sweep = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        guard sweep > 0.5 else { return p }
        p.move(to: c)
        p.addArc(center: c, radius: radius, startAngle: .degrees(-90 - sweep), endAngle: .degrees(-90), clockwise: false)
        p.closeSubpath()
        return p
    }
}
